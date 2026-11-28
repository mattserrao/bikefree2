#!/usr/bin/env python3
"""Build the data for one map area: the ground's heights and colour, and the roads to draw.

    python3 tools/build_map.py --map cny-howlett          # maps/cny-howlett/map.json says what to build
    godot --headless --path . --script res://tools/import_map.gd -- cny-howlett   # then into Terrain3D

Reads maps/<id>/map.json ({graph, preset, marginM, spacingM, ...}) and writes maps/<id>/build/:
  height.f32   the ground's heights in metres, float32, row by row from the north-west corner, levelled to
               each road's ride height under the road and blended back to the ground FALLOFF_M beyond it
  holes.u8     1 where the ground is cut away under a road (Terrain3D control-map holes), else 0
  color.jpg    NAIP aerial imagery over the same grid (USDA / USGS, public domain)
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

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', '.cache')
DEM_Z = 14
DEM_URL = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png'
NAIP_URL = ('https://imagery.nationalmap.gov/arcgis/rest/services/USGSNAIPImagery/ImageServer/exportImage'
            '?bbox={w},{s},{e},{n}&bboxSR=4326&imageSR=4326&size={W},{H}&format=jpg&compressionQuality=90'
            '&interpolation=RSP_BilinearInterpolation&f=image')
NAIP_MAX = 4000
KY = 110540.0
SHOULDER_M = 0.75   ## levelled beyond the road's edge on each side
FALLOFF_M = 8.0     ## …then blended back to the natural ground over this
SINK_M = 0.25       ## the ground sits this far under the road surface, so Terrain3D's coarser LODs stay under it
HOLE_INSET_M = 1.0  ## and is cut away (a Terrain3D hole) under the road more than this, plus one grid step
                    ## (a hole takes out the quads round its vertex), inside its edge
UA = {'User-Agent': 'bikefree2-map-builder (github.com/mattserrao/bikefree2)'}


def get(url, path):
    if os.path.exists(path) and os.path.getsize(path) > 100:
        return path
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
                data = r.read()
            tmp = path + '.tmp'
            open(tmp, 'wb').write(data)
            os.replace(tmp, path)
            return path
        except Exception as err:   # (a flaky connection: try again, then give up loudly)
            if attempt == 3: raise SystemExit(f'Download failed: {url}\n  {err}')
            time.sleep(2 * (attempt + 1))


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
def naip(w, s, e, n, W, H, cache_key):
    """NAIP over a lat/lon box as a W × H RGB array (tiled under the service's 4000 px limit)."""
    out = np.zeros((H, W, 3), dtype=np.uint8)
    nx, ny = math.ceil(W / NAIP_MAX), math.ceil(H / NAIP_MAX)
    for j in range(ny):
        for i in range(nx):
            px0, px1 = i * W // nx, (i + 1) * W // nx
            py0, py1 = j * H // ny, (j + 1) * H // ny
            tw, te = w + (e - w) * px0 / W, w + (e - w) * px1 / W
            tn, ts = n - (n - s) * py0 / H, n - (n - s) * py1 / H
            url = NAIP_URL.format(w=tw, s=ts, e=te, n=tn, W=px1 - px0, H=py1 - py0)
            p = get(url, os.path.join(CACHE, f'naip-{cache_key}-{i}-{j}.jpg'))
            img = Image.open(p).convert('RGB')
            if img.size != (px1 - px0, py1 - py0): img = img.resize((px1 - px0, py1 - py0), Image.BILINEAR)
            out[py0:py1, px0:px1] = np.asarray(img)
    return out


# ------------------------------------------------------------------ the ground under the roads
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
    holes = (best < -(HOLE_INSET_M + sp)).astype(np.uint8)
    return out, holes, int(near.sum())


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
    # NAIP: the box's corners are pixel centres of the grid, so the image spans half a pixel more each side
    n_, w_ = frame.latlon(x0 - sp / 2, z0 - sp / 2)
    s_, e_ = frame.latlon(x1 + sp / 2, z1 + sp / 2)
    t = time.time()
    rgb = naip(w_, s_, e_, n_, W, H, f'{args.map}-{W}x{H}')
    Image.fromarray(rgb).save(os.path.join(bdir, 'color.jpg'), quality=92)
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
    flat, holes, n = level_roads(hm, roads, x0, z0, sp)
    flat.astype('<f4').tofile(os.path.join(bdir, 'height.f32'))
    holes.tofile(os.path.join(bdir, 'holes.u8'))
    moved = np.abs(flat - hm)[np.abs(flat - hm) > 0]
    print(f'  ground levelled under the roads: {n} cells, median {np.median(moved):.2f} m, 99 % within {np.percentile(moved, 99):.2f} m ({time.time() - t:.1f} s); {int(holes.sum())} cells cut away under roads')
    json.dump(area, open(os.path.join(bdir, 'area.json'), 'w'))
    print(f'  {len(roads)} roads, {km:.1f} km → maps/{args.map}/build/')


if __name__ == '__main__':
    main()
