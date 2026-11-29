"""Dressing a map area (build step 4), used by tools/build_map.py:

  land cover    ESA WorldCover 10 m (2021 v200, CC BY 4.0), read from its 3° tile, nearest-sampled onto the
                map's grid
  ground        the Terrain3D control map (which ground texture where, blended across class borders, holes
                under the roads) and the colour map (NAIP, lifted to sit under the textures' detail; shaded
                and browned under forest, where the trees now stand)
  trees         where trees stand: WorldCover's tree cover, plus tree canopy picked out of NAIP in yards,
                hedgerows and field edges; kept off roads and buildings
  buildings     OpenStreetMap building footprints (OSM API, cached), with a height, a base on the ground and a
                roof: gabled houses on their oriented box, flat roofs elsewhere
"""
import json, math, os, random, time, urllib.request, xml.etree.ElementTree as ET
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', '.cache')
WORLDCOVER = 'https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/ESA_WorldCover_10m_2021_v200_{tile}_Map.tif'
OSM_API = 'https://api.openstreetmap.org/api/0.6/map?bbox={w},{s},{e},{n}'
UA = {'User-Agent': 'bikefree2-map-builder (github.com/mattserrao/bikefree2)'}

# ground textures (Terrain3D ids, maps/common/ground_<name>_*.png, in this order)
GROUND = ['grass', 'forest', 'soil', 'gravel', 'paved']
# WorldCover class → weights on the ground textures
CLASS_GROUND = {
    10: {'forest': 1.0}, 20: {'grass': 0.6, 'forest': 0.4}, 30: {'grass': 1.0}, 40: {'grass': 0.5, 'soil': 0.5},
    50: {'grass': 0.8, 'gravel': 0.2}, 60: {'gravel': 1.0}, 70: {'gravel': 1.0}, 80: {'soil': 1.0},
    90: {'grass': 0.6, 'soil': 0.4}, 95: {'forest': 1.0}, 100: {'grass': 1.0},
}
FOREST_FLOOR = np.array([0.24, 0.21, 0.15], np.float32)
VERGE = np.array([0.33, 0.38, 0.22], np.float32)          # mown grass along a road's edge
VERGE_M = 5.0   # NAIP is the canopy's top: under it the ground is brown, shaded
DETAIL_MEAN = 0.8          # the ground textures' mean (tools/make_materials.py): the colour map is lifted by 1/0.8

TREE_CELL_M = 6.5          # forest: one tree per cell of this size at most (~42 m²)
YARD_CELL_M = 9.0          # canopy picked out of NAIP outside forest
CONIFER_SHARE = 0.18
ROAD_CLEAR_M = 3.5      # a trunk no nearer a road's edge than this (crowns still reach over)
SPECIES = ['maple', 'oak', 'spruce']


def get(url, path, timeout=180):
    if os.path.exists(path) and os.path.getsize(path) > 100:
        return path
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=timeout) as r:
                data = r.read()
            open(path + '.tmp', 'wb').write(data)
            os.replace(path + '.tmp', path)
            return path
        except Exception as err:
            if getattr(err, 'code', 0) in (400, 509): raise
            if attempt == 3: raise SystemExit(f'Download failed: {url}\n  {err}')
            time.sleep(2 * (attempt + 1))


# ------------------------------------------------------------------ land cover
def landcover(lats, lons):
    """WorldCover classes at each grid cell (rows = lats, columns = lons)."""
    import rasterio
    out = np.zeros((len(lats), len(lons)), np.uint8)
    lat_t = sorted({int(math.floor(v / 3) * 3) for v in (lats.min(), lats.max())})
    lon_t = sorted({int(math.floor(v / 3) * 3) for v in (lons.min(), lons.max())})
    for la in range(lat_t[0], lat_t[-1] + 1, 3):
        for lo in range(lon_t[0], lon_t[-1] + 1, 3):
            tile = f'{"N" if la >= 0 else "S"}{abs(la):02d}{"E" if lo >= 0 else "W"}{abs(lo):03d}'
            path = get(WORLDCOVER.format(tile=tile), os.path.join(CACHE, f'worldcover-{tile}.tif'), timeout=900)
            with rasterio.open(path) as ds:
                inv = ~ds.transform
                cols = np.floor((inv * (lons, np.full_like(lons, lats.mean())))[0]).astype(int)
                rows = np.floor((inv * (np.full_like(lats, lons.mean()), lats))[1]).astype(int)
                r0, r1, c0, c1 = rows.min(), rows.max() + 1, cols.min(), cols.max() + 1
                win = ds.read(1, window=((r0, r1), (c0, c1)), boundless=True, fill_value=0)
                sel_r = (lats >= la) & (lats < la + 3)
                sel_c = (lons >= lo) & (lons < lo + 3)
                block = win[np.ix_(rows[sel_r] - r0, cols[sel_c] - c0)]
                out[np.ix_(sel_r, sel_c)] = block
    return out


def blur(a, radius):
    """Box blur, three passes (≈ Gaussian), radius in cells."""
    r = max(1, int(radius))
    for _pass in range(3):
        for axis in (0, 1):
            c = np.cumsum(np.pad(a, [(r + 1, r) if ax == axis else (0, 0) for ax in range(2)], mode='edge'), axis=axis)
            hi = np.take(c, np.arange(2 * r + 1, c.shape[axis]), axis=axis)
            lo = np.take(c, np.arange(0, c.shape[axis] - 2 * r - 1), axis=axis)
            a = (hi - lo) / (2 * r + 1)
    return a


def paved(rgb):
    """Pavement in the imagery (parking lots, driveways, plazas): grey, neither dark nor glaring, not green."""
    c = rgb.astype(np.float32) / 255.0
    mx, mn = c.max(2), c.min(2)
    lum = c.mean(2)
    return ((mx - mn) < 0.09) & (lum > 0.25) & (lum < 0.85) & ((2 * c[..., 1] - c[..., 0] - c[..., 2]) < 0.02)


def verge(road_dist):
    """1 at a road's edge, fading to 0 VERGE_M out (0 under the road)."""
    return np.clip(1 - road_dist / VERGE_M, 0, 1) * (road_dist > 0)


def ground_weights(classes, rgb, road_dist, blend_m, sp):
    w = np.zeros((len(GROUND),) + classes.shape, np.float32)
    for cls, mix in CLASS_GROUND.items():
        m = classes == cls
        for name, v in mix.items():
            w[GROUND.index(name)][m] += v
    w[0][classes == 0] = 1.0   # no data: grass
    pv = paved(rgb).astype(np.float32)
    w *= (1 - pv)
    w[GROUND.index('paved')] += pv
    v = verge(road_dist)
    w *= (1 - v)
    w[GROUND.index('grass')] += v
    return np.stack([blur(x, blend_m / sp) for x in w])


def control_map(weights, holes, no_grass=None):
    """Terrain3D's control map as uint32: base id << 27, overlay id << 22, blend << 14, hole << 2, and
    navigation << 1, which bikefree2 uses for 'no grass blades here' (it has no navigation mesh)."""
    order = np.argsort(-weights, axis=0)
    base, over = order[0], order[1]
    wb = np.take_along_axis(weights, base[None], 0)[0]
    wo = np.take_along_axis(weights, over[None], 0)[0]
    blend = np.clip(np.round(255 * wo / np.maximum(1e-6, wb + wo)), 0, 255).astype(np.uint32)
    ctl = (base.astype(np.uint32) << 27) | (over.astype(np.uint32) << 22) | (blend << 14)
    ctl |= (holes.astype(np.uint32) & 1) << 2
    if no_grass is not None:
        ctl |= (no_grass.astype(np.uint32) & 1) << 1
    return ctl


def colour_map(rgb, weights, road_dist):
    """NAIP lifted by 1/DETAIL_MEAN; under forest, shaded toward the forest floor; along the roads, verge
    (the imagery's own road rarely sits exactly under the drawn one, and its kerbs read as grey)."""
    c = rgb.astype(np.float32) / 255.0 / DETAIL_MEAN
    # NAIP's shadows and some lawns come out violet: take the violet (red and blue both over green) out
    violet = np.clip(np.minimum(c[..., 0], c[..., 2]) - c[..., 1], 0, None)
    c[..., 0] -= violet
    c[..., 2] -= violet * 1.2
    c[..., 1] += violet * 0.3
    pv = weights[GROUND.index('paved')][..., None]
    c = c * (1 - pv) + c * DETAIL_MEAN * 0.85 * pv     # pavement reads bright from the air: not lifted, a touch darker
    f = weights[GROUND.index('forest')][..., None]
    under = c * 0.55 + FOREST_FLOOR * 0.45
    c = c * (1 - f) + under * f
    v = blur(verge(road_dist), 1)[..., None] * 0.75
    c = c * (1 - v) + (VERGE / DETAIL_MEAN) * v
    return np.clip(c, 0, 1)


# ------------------------------------------------------------------ trees
def canopy(rgb, classes):
    """Tree canopy outside WorldCover's tree cover, from NAIP (leaf-on): dark, green, and textured."""
    c = rgb.astype(np.float32) / 255.0
    lum = c[..., 0] * 0.3 + c[..., 1] * 0.59 + c[..., 2] * 0.11
    exg = 2 * c[..., 1] - c[..., 0] - c[..., 2]
    local = blur(lum, 2)
    rough = np.sqrt(np.maximum(0, blur(lum * lum, 2) - local * local))
    return (exg > 0.03) & (local < 0.27) & (rough > 0.022) & (classes != 10) & (classes != 80)


def place_trees(classes, rgb, hm, road_dist, bldg_mask, x0, z0, sp, seed=1):
    """[x, y, z, height, yaw, species] per tree."""
    rnd = np.random.default_rng(seed)
    H, W = classes.shape
    forest = blur((classes == 10).astype(np.float32), 1)
    yard = canopy(rgb, classes).astype(np.float32)
    c = rgb.astype(np.float32) / 255.0
    paved = (2 * c[..., 1] - c[..., 0] - c[..., 2]) < 0.0   # grey or brown in the imagery: pavement, roofs, bare soil
    keep_out = (road_dist < ROAD_CLEAR_M) | bldg_mask | paved
    trees = []
    for mask, cell, hmin, hmax, kind in ((forest, TREE_CELL_M, 14, 25, 'forest'), (yard, YARD_CELL_M, 9, 18, 'yard')):
        n = int(cell / sp)
        for j in range(0, H - n, n):
            for i in range(0, W - n, n):
                cov = float(mask[j:j + n, i:i + n].mean())
                if cov <= 0.15 or rnd.random() > cov:
                    continue
                jj, ii = j + rnd.integers(0, n), i + rnd.integers(0, n)
                if keep_out[jj, ii] or (kind == 'yard' and mask[jj, ii] < 0.5):
                    continue
                h = rnd.uniform(hmin, hmax)
                sp_i = 2 if rnd.random() < CONIFER_SHARE else int(rnd.integers(0, 2))
                trees.append((x0 + ii * sp + rnd.uniform(-0.8, 0.8), float(hm[jj, ii]) - 0.15, z0 + jj * sp + rnd.uniform(-0.8, 0.8),
                              h, rnd.uniform(0, math.tau), sp_i))
    return np.asarray(trees, np.float32).reshape(-1, 6)


# ------------------------------------------------------------------ buildings
def osm_tiles(frame, x0, z0, x1, z1, key, dlon=0.01, dlat=0.008):
    n_, w_ = frame.latlon(x0, z0)
    s_, e_ = frame.latlon(x1, z1)
    files = []

    def box(s, w, n, e, depth=0):
        path = os.path.join(CACHE, f'osm-{key}', f't_{s:.4f}_{w:.4f}_{depth}.osm')
        try:
            files.append(get(OSM_API.format(s=s, w=w, n=n, e=e), path))
        except Exception as err:
            if getattr(err, 'code', 0) in (400, 509) and depth < 4:   # too many nodes: split in four
                ms, mw = (s + n) / 2, (w + e) / 2
                for a, b, c, d in ((s, w, ms, mw), (s, mw, ms, e), (ms, w, n, mw), (ms, mw, n, e)):
                    box(a, b, c, d, depth + 1)
            else:
                raise
    la = math.floor(s_ / dlat) * dlat
    while la < n_:
        lo = math.floor(w_ / dlon) * dlon
        while lo < e_:
            box(round(la, 4), round(lo, 4), round(la + dlat, 4), round(lo + dlon, 4))
            lo += dlon
        la += dlat
    return files


ROOF_SHAPES = {'gabled': 'gable', 'hipped': 'hip', 'half-hipped': 'hip', 'pyramidal': 'pyramid', 'flat': 'flat',
               'skillion': 'flat', 'gambrel': 'gable', 'mansard': 'hip', 'saltbox': 'gable', 'side_hipped': 'hip'}
HIP_SHARE = 0.2


def obb(pts):
    """The minimum-area oriented box of a polygon: (cx, cz, length, width, angle of the long side), fill ratio."""
    p = np.asarray(pts)
    best = None
    for k in range(len(p)):
        d = p[(k + 1) % len(p)] - p[k]
        if np.hypot(*d) < 0.3:
            continue
        a = math.atan2(d[1], d[0])
        R = np.array([[math.cos(a), math.sin(a)], [-math.sin(a), math.cos(a)]])
        q = p @ R.T
        lo, hi = q.min(0), q.max(0)
        area = (hi - lo).prod()
        if best is None or area < best[0]:
            c = ((lo + hi) / 2) @ R
            L, Wd = hi - lo
            ang = a if L >= Wd else a + math.pi / 2
            best = (area, float(c[0]), float(c[1]), float(max(L, Wd)), float(min(L, Wd)), ang)
    poly_area = 0.5 * abs(np.dot(p[:, 0], np.roll(p[:, 1], 1)) - np.dot(p[:, 1], np.roll(p[:, 0], 1)))
    return best[1:], poly_area / max(1e-6, best[0]), poly_area


def buildings(frame, x0, z0, x1, z1, hm, sp, key, seed=2):
    """Building footprints and shapes, and a mask of the grid cells they cover."""
    rnd = random.Random(seed)
    nodes, ways = {}, {}
    for f in osm_tiles(frame, x0, z0, x1, z1, key):
        root = ET.parse(f).getroot()
        for nd in root.iter('node'):
            nodes[nd.get('id')] = (float(nd.get('lat')), float(nd.get('lon')))
        for wy in root.iter('way'):
            t = {x.get('k'): x.get('v') for x in wy.iter('tag')}
            if 'building' in t and t.get('building') not in ('no', 'roof', 'carport'):
                ways[wy.get('id')] = ([x.get('ref') for x in wy.iter('nd')], t)
    H, W = hm.shape
    mask = np.zeros(hm.shape, bool)
    out = []
    for wid, (refs, t) in ways.items():
        if len(refs) < 4 or refs[0] != refs[-1] or not all(r in nodes for r in refs):
            continue
        pts = [frame.xz(*nodes[r]) for r in refs[:-1]]
        xs, zs = [p[0] for p in pts], [p[1] for p in pts]
        if min(xs) < x0 or max(xs) > x1 or min(zs) < z0 or max(zs) > z1:
            continue
        box, fill, area = obb(pts)
        if area < 12:
            continue
        # the ground under it: the lowest corner (the wall runs down to it)
        ii = np.clip(((np.asarray(xs) - x0) / sp).round().astype(int), 0, W - 1)
        jj = np.clip(((np.asarray(zs) - z0) / sp).round().astype(int), 0, H - 1)
        base = float(hm[jj, ii].min())
        kind = t.get('building', 'yes')
        house = kind in ('house', 'detached', 'residential', 'semidetached_house', 'bungalow', 'farm') or (kind == 'yes' and area < 260)
        small = area < 45 or kind in ('garage', 'garages', 'shed')
        lv = t.get('building:levels')
        try:
            levels = float(lv) if lv else None
        except ValueError:
            levels = None
        try:
            height = float(t['height'].split()[0]) if 'height' in t else None
        except ValueError:
            height = None
        if small:
            wall = 2.6
        elif house:
            wall = (levels or (2 if (area > 110 and rnd.random() < 0.6) else 1)) * 2.8 + 0.4
        else:
            wall = height or (levels or (1 if area > 1500 else 2)) * 3.8
        # the roof: OSM's roof:shape when tagged, else a pitched roof on a box-shaped house (a fifth hipped)
        shape = ROOF_SHAPES.get(t.get('roof:shape', ''), None)
        boxy = fill > 0.72 and box[3] > 4.0
        if shape is None or (shape != 'flat' and not boxy):
            shape = ('hip' if rnd.random() < HIP_SHARE else 'gable') if (house and boxy) else 'flat'
        if shape == 'hip' and box[2] < box[3] * 1.15:
            shape = 'pyramid'
        gable = shape != 'flat'
        b = dict(id=wid, kind='house' if house else ('shed' if small else 'other'),
                 base=round(base, 2), wall=round(wall, 2), roof=shape,
                 colour=rnd.randrange(8), brick=(not house and not small) or (house and rnd.random() < 0.12))
        if gable:
            cx, cz, L, Wd, ang = box
            b.update(obb=[round(cx, 2), round(cz, 2), round(L, 2), round(Wd, 2), round(ang, 4)],
                     ridge=round(Wd / 2 * math.tan(math.radians(rnd.uniform(26, 36) if shape == 'gable' else rnd.uniform(22, 30))), 2))
        else:
            b['pts'] = [[round(x, 2), round(z, 2)] for x, z in pts]
        out.append(b)
        # cover its cells (its oriented box, padded 1.5 m) so trees keep off
        cx, cz, L, Wd, ang = box
        rr = int((math.hypot(L, Wd) / 2 + 1.5) / sp) + 1
        ci, cj = int((cx - x0) / sp), int((cz - z0) / sp)
        gi, gj = np.meshgrid(np.arange(max(0, ci - rr), min(W, ci + rr + 1)), np.arange(max(0, cj - rr), min(H, cj + rr + 1)))
        dx, dz = x0 + gi * sp - cx, z0 + gj * sp - cz
        u = dx * math.cos(ang) + dz * math.sin(ang)
        v = -dx * math.sin(ang) + dz * math.cos(ang)
        inside = (np.abs(u) < L / 2 + 1.5) & (np.abs(v) < Wd / 2 + 1.5)
        mask[gj[inside], gi[inside]] = True
    return out, mask


# ------------------------------------------------------------------ water
WATER_MIN_M2 = 1500.0     # a water body smaller than this stays ground
WATER_CELL_M = 4.0        # the water surface's mesh cells


def water_bodies(classes, hm, road_dist, x0, z0, sp):
    """WorldCover water (80) as level surfaces: each body's level is its DEM surface (3DEP flattens water),
    the ground under it is carved down (deeper away from the shore, not under roads) so the terrain doesn't
    poke through. Returns (carved heights, [{level, quads: [[x0, z0, x1, z1], ...]}], water mask).
    The quads are row runs of WATER_CELL_M cells, merged down the rows, over the body grown into higher ground."""
    from scipy import ndimage
    wet = ndimage.binary_opening(classes == 80, iterations=1)
    labels, n = ndimage.label(wet)
    out = hm.copy()
    bodies, mask = [], np.zeros(hm.shape, bool)
    f = max(1, int(round(WATER_CELL_M / sp)))
    for k, sl in enumerate(ndimage.find_objects(labels), start=1):
        if sl is None:
            continue
        # a margin around the body's box for the grown edge
        j0, j1 = max(0, sl[0].start - 2 * f), min(hm.shape[0], sl[0].stop + 2 * f)
        i0, i1 = max(0, sl[1].start - 2 * f), min(hm.shape[1], sl[1].stop + 2 * f)
        body = labels[j0:j1, i0:i1] == k
        if body.sum() * sp * sp < WATER_MIN_M2:
            continue
        level = float(np.percentile(hm[j0:j1, i0:i1][body], 25))
        depth = np.clip(0.4 + ndimage.distance_transform_edt(body) * sp * 0.15, 0.4, 3.0)
        carve = body & (road_dist[j0:j1, i0:i1] > 2.0)
        win = out[j0:j1, i0:i1]
        win[carve] = np.minimum(win[carve], level - depth[carve])
        mask[j0:j1, i0:i1] |= body
        # the surface: the body grown a cell into ground that stands above it (so the shore hides the
        # cells' steps; never over a road or lower ground), on WATER_CELL_M cells, as merged row runs
        above = (out[j0:j1, i0:i1] >= level + 0.05) & (road_dist[j0:j1, i0:i1] > 1.5)
        grown = body | (ndimage.binary_dilation(body, iterations=f) & above)
        hh, ww = grown.shape[0] // f, grown.shape[1] // f
        coarse = grown[:hh * f, :ww * f].reshape(hh, f, ww, f).mean(axis=(1, 3)) >= 0.5
        quads, open_runs = [], {}
        for r in range(hh + 1):
            row = coarse[r] if r < hh else np.zeros(ww, bool)
            runs, c = set(), 0
            while c < ww:
                if row[c]:
                    s = c
                    while c < ww and row[c]: c += 1
                    runs.add((s, c))
                c += 1
            for run in list(open_runs):
                if run not in runs:
                    quads.append((run, open_runs.pop(run), r))
            for run in runs:
                open_runs.setdefault(run, r)
        cell = f * sp
        bx, bz = x0 + i0 * sp, z0 + j0 * sp
        bodies.append(dict(level=round(level, 2), quads=[[round(bx + a * cell, 1), round(bz + r0 * cell, 1),
                                                          round(bx + b * cell, 1), round(bz + r1 * cell, 1)]
                                                         for (a, b), r0, r1 in quads]))
    return out, bodies, mask
