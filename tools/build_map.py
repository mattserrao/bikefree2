#!/usr/bin/env python3
"""Build the data for one map area: the ground's heights and colour, and the roads to draw.

    python3 tools/build_map.py --map cny-howlett          # maps/cny-howlett/map.json says what to build
    godot --headless --path . --script res://tools/import_map.gd -- cny-howlett   # then into Terrain3D

Reads maps/<id>/map.json ({graph, preset, marginM, spacingM, ...}) and writes maps/<id>/build/:
  height.f32   the ground's heights in metres, float32, row by row from the north-west corner, levelled to
               each road's ride height under the road and blended back to the ground FALLOFF_M beyond it
  control.u32  Terrain3D's control map (ground texture ids and blend from ESA WorldCover, holes under roads)
  color.png    the colour map: NAIP aerial imagery over the same grid (USDA / USGS, public domain), lifted
               under the ground textures' detail and shaded under forest (naip.jpg: as downloaded)
  trees.f32    one tree per row: x, y, z, height, yaw, species (tools/dress_map.py)
  area.json    the grid (origin, spacing, size) and the roads in the area, in the map's frame

Sources: AWS Terrain Tiles (terrarium, USGS 3DEP in the US) at z14, the zoom bikefree's graph heights were
sampled at, so the ground and the ride profile agree; NAIP from USGS The National Map's image service.
Downloads are cached in tools/.cache (ignored by git). The road network (maps/source/<map>.graph.json) is
bikefree's OSM ride graph (tools/build_pgh.py at bikefree c5acdda; © OpenStreetMap contributors, ODbL).

The map frame: x metres east and z metres south of the graph's origin (Godot: +x east, −z north, y up),
an equirectangular projection with KX = 111320·cos(lat0) and KY = 110540 m per degree.
"""
import argparse, io, json, math, os, sys, time, urllib.request
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dress_map

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', '.cache')
DEM_Z = 14
DEM_URL = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png'
NAIP_URL = ('https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPImagery/ImageServer/exportImage'
            '?bbox={w},{s},{e},{n}&bboxSR=3857&imageSR=3857&size={W},{H}&format=jpg&compressionQuality=90'
            '&interpolation=RSP_BilinearInterpolation&f=image')
NAIP_GROUND_M = 1.0   ## the imagery is fetched at about this ground resolution, then sampled onto the grid
NAIP_MAX = 800      # px per request: the service is slow (~25 s for 512²) and its gateway times out (504) on big ones
KY = 110540.0
SHOULDER_M = 0.75   ## levelled beyond the road's edge on each side
FALLOFF_M = 8.0     ## …then blended back to the natural ground over this
SINK_M = 0.25       ## the ground sits this far under the road surface, so Terrain3D's coarser LODs stay under it
HOLE_INSET_M = 1.0  ## and is cut away (a Terrain3D hole) under the road more than this, plus one grid step
                    ## (a hole takes out the quads round its vertex), inside its edge
UA = {'User-Agent': 'bikefree2-map-builder (github.com/mattserrao/bikefree2)'}


def get(url, path, timeout=120):
    """Download to a cache path once (retrying a flaky connection, then giving up loudly)."""
    return dress_map.get(url, path, timeout)


# ------------------------------------------------------------------ the graph and the route
def undelta(a, k):
    return (np.cumsum(np.asarray(a, dtype=np.float64)) * k).tolist()


def load_graph(path):
    g = json.load(open(path))
    assert g.get('format') == 'bikefree-graph-1', 'not a bikefree graph'
    kl, ke = g.get('unit', {}).get('latlon', 1e-6), g.get('unit', {}).get('ele', 0.1)
    edges = {}
    for e in g['edges']:
        edges[e['id']] = dict(id=e['id'], frm=e['from'], to=e['to'], name=e.get('name', ''), kind=e['kind'],
                              lat=undelta(e['lat'], kl), lon=undelta(e['lon'], kl), ele=undelta(e['ele'], ke),
                              bridges=e.get('bridges', []))
    return g, edges


def preset_points(g, edges, preset_id):
    """The preset's first lap as (lat, lon, ele), traversals end to end (a junction's sample once)."""
    preset = next(p for p in g['presets'] if p['id'] == preset_id)
    pts = []
    for key in preset['path']:
        e, fwd = edges[key[:-1]], key[-1] == '+'
        seq = list(zip(e['lat'], e['lon'], e['ele']))
        if not fwd: seq.reverse()
        pts += seq if not pts else seq[1:]
    return preset, pts


# ------------------------------------------------------------------ the frame
class Frame:
    def __init__(self, lat0, lon0):
        self.lat0, self.lon0 = lat0, lon0
        self.kx = 111320.0 * math.cos(math.radians(lat0))

    def xz(self, lat, lon):
        return (lon - self.lon0) * self.kx, -(lat - self.lat0) * KY

    def latlon(self, x, z):
        return self.lat0 - z / KY, self.lon0 + x / self.kx


# ------------------------------------------------------------------ elevation
def global_px(lat, lon, z):
    n = 256 * 2 ** z
    x = (lon + 180) / 360 * n
    s = math.sin(math.radians(lat))
    y = (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * n
    return x, y


def dem_grid(lats, lons):
    """Bilinear heights (m) at a grid of lat (rows) × lon (columns), pixel centres at +0.5 (as bikefree samples)."""
    n = 256 * 2 ** DEM_Z
    gx = (lons + 180) / 360 * n - 0.5
    s = np.sin(np.radians(lats))
    gy = (0.5 - np.log((1 + s) / (1 - s)) / (4 * math.pi)) * n - 0.5
    x0, y0 = int(math.floor(gx.min())), int(math.floor(gy.min()))
    x1, y1 = int(math.floor(gx.max())) + 1, int(math.floor(gy.max())) + 1
    tx0, ty0, tx1, ty1 = x0 // 256, y0 // 256, x1 // 256, y1 // 256
    mosaic = np.zeros(((ty1 - ty0 + 1) * 256, (tx1 - tx0 + 1) * 256))
    for ty in range(ty0, ty1 + 1):
        for tx in range(tx0, tx1 + 1):
            p = get(DEM_URL.format(z=DEM_Z, x=tx, y=ty), os.path.join(CACHE, f'dem-{DEM_Z}-{tx}-{ty}.png'))
            a = np.asarray(Image.open(p).convert('RGB'), dtype=np.float64)
            mosaic[(ty - ty0) * 256:(ty - ty0 + 1) * 256, (tx - tx0) * 256:(tx - tx0 + 1) * 256] = a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768
    fx, fy = gx - tx0 * 256, gy - ty0 * 256
    X, Y = np.meshgrid(fx, fy)
    ix, iy = np.floor(X).astype(int), np.floor(Y).astype(int)
    ax, ay = X - ix, Y - iy
    h00, h10 = mosaic[iy, ix], mosaic[iy, ix + 1]
    h01, h11 = mosaic[iy + 1, ix], mosaic[iy + 1, ix + 1]
    return (h00 * (1 - ax) + h10 * ax) * (1 - ay) + (h01 * (1 - ax) + h11 * ax) * ay


# ------------------------------------------------------------------ imagery
def merc(lat, lon):
    R = 6378137.0
    return R * np.radians(lon), R * np.log(np.tan(np.pi / 4 + np.radians(lat) / 2))


def naip(lats, lons, cache_key, max_px=NAIP_MAX):
    """NAIP sampled at each grid cell (rows = lats, columns = lons), RGB.

    Requested in Web Mercator (the service's own frame, square metres-like pixels: asking for degrees makes
    the server stretch the box to the image's aspect and the picture lands in the wrong place), tiled under
    its 4000 px limit at about NAIP_GROUND_M, then sampled bilinearly onto the map's grid."""
    pad = 0.0002
    X0, Y0 = merc(lats.min() - pad, lons.min() - pad)
    X1, Y1 = merc(lats.max() + pad, lons.max() + pad)
    res = NAIP_GROUND_M / math.cos(math.radians(float(lats.mean())))
    W, H = int(math.ceil((X1 - X0) / res)), int(math.ceil((Y1 - Y0) / res))
    mosaic = np.zeros((H, W, 3), dtype=np.uint8)
    nx, ny = math.ceil(W / max_px), math.ceil(H / max_px)
    from concurrent.futures import ThreadPoolExecutor
    jobs = []
    for j in range(ny):
        for i in range(nx):
            px0, px1 = i * W // nx, (i + 1) * W // nx
            py0, py1 = j * H // ny, (j + 1) * H // ny
            url = NAIP_URL.format(w=X0 + px0 * res, e=X0 + px1 * res, n=Y1 - py0 * res, s=Y1 - py1 * res, W=px1 - px0, H=py1 - py0)
            name = f'naipm-{cache_key}-{i}-{j}.jpg' if max_px == 4000 else f'naipm-{cache_key}-{nx}x{ny}-{i}-{j}.jpg'   # (4000: the first maps' cache)
            jobs.append((url, os.path.join(CACHE, name), px0, px1, py0, py1))
    with ThreadPoolExecutor(4) as pool:   # a few at a time: each export takes the server a while
        paths = list(pool.map(lambda jb: get(jb[0], jb[1], timeout=300), jobs))
    for p, (_, _, px0, px1, py0, py1) in zip(paths, jobs):
        img = Image.open(p).convert('RGB')
        if img.size != (px1 - px0, py1 - py0): img = img.resize((px1 - px0, py1 - py0), Image.BILINEAR)
        mosaic[py0:py1, px0:px1] = np.asarray(img)
    gx, _ = merc(np.full_like(lons, lats.mean()), lons)
    _, gy = merc(lats, np.full_like(lats, lons.mean()))
    fx = (gx - X0) / res - 0.5
    fy = (Y1 - gy) / res - 0.5
    X, Y = np.meshgrid(fx, fy)
    ix, iy = np.clip(np.floor(X).astype(int), 0, W - 2), np.clip(np.floor(Y).astype(int), 0, H - 2)
    ax, ay = (X - ix)[..., None], (Y - iy)[..., None]
    m = mosaic.astype(np.float32)
    out = (m[iy, ix] * (1 - ax) + m[iy, ix + 1] * ax) * (1 - ay) + (m[iy + 1, ix] * (1 - ax) + m[iy + 1, ix + 1] * ax) * ay
    return np.clip(out + 0.5, 0, 255).astype(np.uint8)


# ------------------------------------------------------------------ the ground under the roads
GRASS_CLEAR_M = 1.2     # no grass blades nearer a road's edge (shoulder included) than this
JUNCTION_FILL_M = 8.0   # the ground stays whole this far past a junction's widest road edge


def level_roads(hm, roads, x0, z0, sp):
    """Level the ground to each road's ride height (bridges excepted), blended back over FALLOFF_M."""
    H, W = hm.shape
    best = np.full(hm.shape, np.inf, dtype=np.float32)   # distance to the nearest road's edge (≤ 0 under it)
    road_h = np.zeros(hm.shape, dtype=np.float32)
    for r in roads:
        hw = r['width'] / 2 + SHOULDER_M
        pts = np.asarray(r['pts'], dtype=np.float64)
        skip = np.zeros(len(pts), dtype=bool)
        for a, b in r['bridges']: skip[max(0, a - 1):b + 2] = True
        for k in range(len(pts) - 1):
            if skip[k] and skip[k + 1]: continue
            (ax, ay, az), (bx, by, bz) = pts[k], pts[k + 1]
            n = max(1, int(math.hypot(bx - ax, bz - az) / sp))
            for i in range(n + (k == len(pts) - 2)):
                f = i / n
                x, y, z = ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f
                ci, cj = (x - x0) / sp, (z - z0) / sp
                rad = (hw + FALLOFF_M) / sp
                i0, i1 = max(0, int(ci - rad)), min(W, int(ci + rad) + 2)
                j0, j1 = max(0, int(cj - rad)), min(H, int(cj + rad) + 2)
                if i0 >= i1 or j0 >= j1: continue
                gi, gj = np.meshgrid(np.arange(i0, i1), np.arange(j0, j1))
                d = np.hypot((gi - ci) * sp, (gj - cj) * sp) - hw
                win = best[j0:j1, i0:i1]
                closer = d < win
                win[closer] = d[closer]
                road_h[j0:j1, i0:i1][closer] = y
    near = best < FALLOFF_M
    t = np.clip(best[near] / FALLOFF_M, 0, 1)
    t = t * t * (3 - 2 * t)
    out = hm.copy()
    out[near] = (road_h[near] - SINK_M) * (1 - t) + hm[near] * t
    holes = best < -(HOLE_INSET_M + sp)
    # no holes round junctions: the trimmed road ends and the junction disc leave wedges the ground fills
    ends = {}
    for r in roads:
        for p in (r['pts'][0], r['pts'][-1]):
            k = (round(p[0] * 2), round(p[2] * 2))
            ends.setdefault(k, [p, 0, 0.0])
            ends[k][1] += 1
            ends[k][2] = max(ends[k][2], r['width'] / 2 + SHOULDER_M)
    for (p, n, hw) in ends.values():
        if n < 2: continue
        rad = hw + JUNCTION_FILL_M
        ci, cj = (p[0] - x0) / sp, (p[2] - z0) / sp
        i0, i1 = max(0, int(ci - rad / sp)), min(W, int(ci + rad / sp) + 2)
        j0, j1 = max(0, int(cj - rad / sp)), min(H, int(cj + rad / sp) + 2)
        if i0 >= i1 or j0 >= j1: continue
        gi, gj = np.meshgrid(np.arange(i0, i1), np.arange(j0, j1))
        holes[j0:j1, i0:i1] &= np.hypot((gi - ci) * sp, (gj - cj) * sp) > rad
    return out, holes.astype(np.uint8), best, int(near.sum())


# ------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--map', required=True, help='maps/<id>/map.json')
    args = ap.parse_args()
    mdir = os.path.join(ROOT, 'maps', args.map)
    cfg = json.load(open(os.path.join(mdir, 'map.json')))
    g, edges = load_graph(os.path.join(ROOT, cfg['graph']))
    frame = Frame(g['origin']['lat'], g['origin']['lon'])
    preset, pts = preset_points(g, edges, cfg['preset'])
    sp, margin = float(cfg.get('spacingM', 2.0)), float(cfg.get('marginM', 1000.0))
    xs, zs = zip(*(frame.xz(la, lo) for la, lo, _ in pts))
    # the grid: the route's box plus the margin, on whole metres of the spacing
    x0, x1 = math.floor((min(xs) - margin) / sp) * sp, math.ceil((max(xs) + margin) / sp) * sp
    z0, z1 = math.floor((min(zs) - margin) / sp) * sp, math.ceil((max(zs) + margin) / sp) * sp
    W, H = int((x1 - x0) / sp) + 1, int((z1 - z0) / sp) + 1
    print(f'{cfg["name"]}: {preset["name"]} ({len(pts)} samples), grid {W} × {H} at {sp} m = {(x1 - x0) / 1000:.1f} × {(z1 - z0) / 1000:.1f} km')
    lats = np.array([frame.latlon(0, z0 + j * sp)[0] for j in range(H)])
    lons = np.array([frame.latlon(x0 + i * sp, 0)[1] for i in range(W)])
    t = time.time()
    hm = dem_grid(lats, lons).astype(np.float32)
    print(f'  heights {hm.min():.1f}–{hm.max():.1f} m ({time.time() - t:.1f} s)')
    bdir = os.path.join(mdir, 'build')
    os.makedirs(bdir, exist_ok=True)
    open(os.path.join(bdir, '.gdignore'), 'w').close()   # a cache: Godot shouldn't import it
    t = time.time()
    rgb = naip(lats, lons, args.map, int(cfg.get('naipMaxPx', NAIP_MAX)))
    Image.fromarray(rgb).save(os.path.join(bdir, 'naip.jpg'), quality=92)
    print(f'  imagery {W} × {H} ({time.time() - t:.1f} s)')
    # the roads: every edge with a sample inside the grid, in the map frame (y = the graph's ride height)
    roads, km = [], 0.0
    for e in edges.values():
        line = [(*frame.xz(la, lo), el) for la, lo, el in zip(e['lat'], e['lon'], e['ele'])]
        if not any(x0 <= x <= x1 and z0 <= z <= z1 for x, z, _ in line): continue
        roads.append(dict(id=e['id'], name=e['name'], kind=e['kind'], width=g['widths'].get(e['kind'], 6),
                          bridges=e['bridges'], pts=[[round(x, 2), round(el, 2), round(z, 2)] for x, z, el in line]))
        km += (len(line) - 1) * 0.01
    area = dict(map=args.map, name=cfg['name'], preset=preset['id'], route=preset['name'],
                origin=dict(lat=frame.lat0, lon=frame.lon0), kx=frame.kx, ky=KY,
                grid=dict(x0=x0, z0=z0, spacing=sp, width=W, height=H), heights=[float(hm.min()), float(hm.max())],
                attribution=g.get('attribution', '') + '; imagery: USDA NAIP via USGS The National Map',
                roads=roads)
    t = time.time()
    flat, holes, road_dist, n = level_roads(hm, roads, x0, z0, sp)
    flat.astype('<f4').tofile(os.path.join(bdir, 'height.f32'))
    moved = np.abs(flat - hm)[np.abs(flat - hm) > 0]
    print(f'  ground levelled under the roads: {n} cells, median {np.median(moved):.2f} m, 99 % within {np.percentile(moved, 99):.2f} m ({time.time() - t:.1f} s); {int(holes.sum())} cells cut away under roads')
    # step 4: land cover, the ground's textures and colour, buildings, trees
    t = time.time()
    classes = dress_map.landcover(lats, lons)
    names = {10: 'trees', 20: 'shrub', 30: 'grass', 40: 'crops', 50: 'built-up', 60: 'bare', 80: 'water', 90: 'wetland'}
    share = ', '.join(f'{names.get(int(c), c)} {100 * n_ / classes.size:.0f} %' for c, n_ in zip(*np.unique(classes, return_counts=True)) if n_ / classes.size >= 0.005)
    print(f'  land cover (ESA WorldCover 10 m): {share} ({time.time() - t:.1f} s)')
    t = time.time()
    flat, water, wet = dress_map.water_bodies(classes, flat, road_dist, x0, z0, sp)
    flat.astype('<f4').tofile(os.path.join(bdir, 'height.f32'))
    print(f'  water: {len(water)} bodies, {int(wet.sum() * sp * sp / 1e4)} ha, {sum(len(b["quads"]) for b in water)} quads ({time.time() - t:.1f} s)')
    weights = dress_map.ground_weights(classes, rgb, road_dist, 6.0, sp)
    Image.fromarray((dress_map.colour_map(rgb, weights, road_dist) * 255 + 0.5).astype(np.uint8)).save(os.path.join(bdir, 'color.png'))
    t = time.time()
    ov = dress_map.overture_buildings(frame, x0, z0, x1, z1, args.map) if cfg.get('overture', True) else []
    blds, bmask = dress_map.buildings(frame, x0, z0, x1, z1, flat, sp, args.map, overture=ov)
    print(f'  buildings (OpenStreetMap, then Overture where it has none): {len(blds)} ({sum(str(b["id"]).startswith("ov-") for b in blds)} Overture), {sum(b["roof"] == "gable" for b in blds)} gable, {sum(b["roof"] in ("hip", "pyramid") for b in blds)} hipped roofs ({time.time() - t:.1f} s)')
    # no grass blades (the control map's navigation bit) on the roads and their shoulders, in water, in buildings
    no_grass = (road_dist < GRASS_CLEAR_M) | wet | bmask
    dress_map.control_map(weights, holes, no_grass).astype('<u4').tofile(os.path.join(bdir, 'control.u32'))
    t = time.time()
    trees = dress_map.place_trees(classes, rgb, flat, road_dist, bmask, x0, z0, sp)
    trees.astype('<f4').tofile(os.path.join(bdir, 'trees.f32'))
    counts = np.bincount(trees[:, 5].astype(int), minlength=len(dress_map.SPECIES))
    print(f'  trees: {len(trees)} (' + ', '.join(f'{n_} {dress_map.SPECIES[k]}' for k, n_ in enumerate(counts)) + f') ({time.time() - t:.1f} s)')
    bridges = json.load(open(os.path.join(ROOT, cfg['bridges'])))['bridges'] if cfg.get('bridges') else None
    beams = dress_map.bridge_beams(roads, flat, x0, z0, sp, frame, bridges)
    print(f'  bridges: {sum(len(r["bridges"]) for r in roads)} bridged stretches, {len(bridges or [])} named, {len(beams)} beams')
    area.update(beams=[[round(float(v), 3) for v in b] for b in beams], traffic=bool(cfg.get('traffic', True)), crowds=bool(cfg.get('crowds', False)))
    area.update(water=water, buildings=blds, species=dress_map.SPECIES, ground=dress_map.GROUND,
                attribution=area['attribution'] + '; land cover: ESA WorldCover 2021 (CC BY 4.0)' + ('; buildings also: Overture Maps Foundation (ODbL)' if ov else ''))
    json.dump(area, open(os.path.join(bdir, 'area.json'), 'w'))
    print(f'  {len(roads)} roads, {km:.1f} km → maps/{args.map}/build/')


if __name__ == '__main__':
    main()
