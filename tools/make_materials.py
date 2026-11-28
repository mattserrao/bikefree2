#!/usr/bin/env python3
"""Make the shared materials in maps/common/ from ambientCG's CC0 photo-scanned sets (step 4).

    python3 tools/make_materials.py          # downloads to tools/.cache/ambientcg, writes maps/common/*.png

Ground (Terrain3D): the photo's detail as near-neutral luminance (mean 0.8) with its height in alpha, and
its normal map (OpenGL) with roughness in alpha. The NAIP colour map gives the hue, so the ground keeps the
real place's colours while the texture adds grass blades, leaf litter, soil and gravel close up.
Trees: bark, and leaf cards built from single leaves (broadleaf) or drawn needles (conifer), RGBA.
Buildings: siding (neutral, tinted per house), brick, roof shingles. Roads: asphalt.

ambientCG (https://ambientcg.com) assets are CC0. The ids used are listed in SETS.
"""
import io, math, os, random, urllib.request, zipfile
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', '.cache', 'ambientcg')
OUT = os.path.join(ROOT, 'maps', 'common')
SIZE = 1024

SETS = {
    'grass': 'Grass004', 'forest': 'Ground078', 'soil': 'Ground048', 'gravel': 'Gravel023',
    'asphalt': 'Asphalt031', 'bark': 'Bark012', 'leaf': 'LeafSet024',
    'siding': 'WoodSiding008', 'brick': 'Bricks105', 'roof': 'RoofingTiles013A',
}


def fetch(asset):
    d = os.path.join(CACHE, asset)
    if not os.path.isdir(d):
        os.makedirs(CACHE, exist_ok=True)
        url = f'https://ambientcg.com/get?file={asset}_1K-PNG.zip'
        req = urllib.request.Request(url, headers={'User-Agent': 'bikefree2 (github.com/mattserrao/bikefree2)'})
        data = urllib.request.urlopen(req, timeout=120).read()
        zipfile.ZipFile(io.BytesIO(data)).extractall(d)
    return d


def load(asset, kind, mode='RGB'):
    p = os.path.join(fetch(asset), f'{asset}_1K-PNG_{kind}.png')
    if not os.path.exists(p):
        return None
    return np.asarray(Image.open(p).convert(mode).resize((SIZE, SIZE), Image.LANCZOS), dtype=np.float32) / 255.0


def lum(rgb):
    return rgb[..., 0] * 0.2126 + rgb[..., 1] * 0.7152 + rgb[..., 2] * 0.0722


def save(arr, name):
    os.makedirs(OUT, exist_ok=True)
    Image.fromarray(np.clip(arr * 255 + 0.5, 0, 255).astype(np.uint8)).save(os.path.join(OUT, name), optimize=True)
    print('  maps/common/' + name)


def ground(name, out_name=None):
    """Terrain3D pair: albedo (neutral detail, height in A) and normal (roughness in A)."""
    a = SETS[name]
    name = out_name or name
    col, nrm = load(a, 'Color'), load(a, 'NormalGL')
    disp, rough = load(a, 'Displacement', 'L'), load(a, 'Roughness', 'L')
    l = lum(col)
    grey = np.repeat(l[..., None], 3, axis=2)
    keep = 0.25                                   # a little of the photo's own hue survives
    detail = grey * (1 - keep) + col * keep
    detail *= 0.8 / max(1e-3, float(l.mean()))    # mean 0.8: NAIP × this ≈ NAIP, with the detail on top
    disp = disp if disp is not None else l
    save(np.dstack([np.clip(detail, 0, 1), disp]), f'ground_{name}_albedo_h.png')
    rough = rough if rough is not None else np.full(l.shape, 0.85, np.float32)
    save(np.dstack([nrm, rough]), f'ground_{name}_normal_r.png')


def plain(name, tint=None, neutral=False):
    """Colour and normal+roughness for a mesh material."""
    a = SETS[name]
    col, nrm = load(a, 'Color'), load(a, 'NormalGL')
    rough = load(a, 'Roughness', 'L')
    if neutral:   # neutral luminance (mean 0.75), tinted per instance by vertex colour
        l = lum(col)
        col = np.repeat((l * 0.75 / max(1e-3, float(l.mean())))[..., None], 3, axis=2)
    if tint is not None:   # toward this colour, keeping the photo's light and dark
        t = np.asarray(tint, np.float32)
        l = lum(col)[..., None] / max(1e-3, float(lum(col).mean()))
        col = np.clip(l * t, 0, 1) * 0.7 + col * 0.3
    save(np.clip(col, 0, 1), f'{name}_albedo.png')
    rough = rough if rough is not None else np.full(col.shape[:2], 0.8, np.float32)
    save(np.dstack([nrm, rough]), f'{name}_normal_r.png')


def leaf_cards():
    """Broadleaf: a 512² card of ~70 leaves from one photo-scanned leaf, scattered and tinted. Conifer: needles."""
    a = SETS['leaf']
    d = fetch(a)
    col = Image.open(os.path.join(d, f'{a}_1K-PNG_Color.png')).convert('RGB')
    op = Image.open(os.path.join(d, f'{a}_1K-PNG_Opacity.png')).convert('L')
    # the set is a 3 × 3 grid of leaves: take the middle one
    w, h = col.size
    box = (w // 3, h // 3, 2 * w // 3, 2 * h // 3)
    leaf = col.crop(box).convert('RGBA')
    leaf.putalpha(op.crop(box))
    rnd = random.Random(4)
    N = 512
    card = Image.new('RGBA', (N, N), (0, 0, 0, 0))
    for k in range(90):
        s = rnd.uniform(0.11, 0.19) * N
        lf = leaf.resize((int(s), int(s)), Image.LANCZOS).rotate(rnd.uniform(0, 360), resample=Image.BICUBIC, expand=True)
        arr = np.asarray(lf, dtype=np.float32)
        shade = rnd.uniform(0.55, 1.0)
        arr[..., :3] *= np.asarray([shade * rnd.uniform(0.8, 1.0), shade, shade * rnd.uniform(0.7, 0.95)])
        lf = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
        # inside a rough circle, so the card reads as a cluster
        ang, rad = rnd.uniform(0, math.tau), N * 0.36 * math.sqrt(rnd.random())
        x, y = int(N / 2 + rad * math.cos(ang) - lf.width / 2), int(N / 2 + rad * math.sin(ang) - lf.height / 2)
        card.alpha_composite(lf, (max(0, min(N - lf.width, x)), max(0, min(N - lf.height, y))))
    save(np.asarray(card, dtype=np.float32) / 255.0, 'leaves_broadleaf.png')
    # conifer: a branch tip, its side sprigs dense with dark needles
    card = Image.new('RGBA', (N, N), (0, 0, 0, 0))
    dr = ImageDraw.Draw(card)

    def sprig(x0, y0, ang, length, width):
        for k in range(int(length / 2.2)):
            f = k / max(1, length / 2.2)
            px, py = x0 + math.cos(ang) * length * f, y0 + math.sin(ang) * length * f
            for side in (-1, 1):
                na = ang + side * rnd.uniform(0.75, 1.15)
                nl = rnd.uniform(0.028, 0.045) * N * (1 - 0.45 * f)
                g = rnd.uniform(0.3, 0.55)
                ex = min(N - 3, max(2, px + math.cos(na) * nl))
                ey = min(N - 3, max(2, py + math.sin(na) * nl))
                dr.line([(px, py), (ex, ey)], fill=(int(70 * g), int(150 * g), int(95 * g), 255), width=2)
        dr.line([(x0, y0), (x0 + math.cos(ang) * length, y0 + math.sin(ang) * length)], fill=(75, 55, 40, 255), width=width)

    sx, sy, ex, ey = 0.06 * N, 0.56 * N, 0.94 * N, 0.44 * N
    stem = math.atan2(ey - sy, ex - sx)
    for k in range(13):
        f = 0.08 + 0.84 * k / 12
        px, py = sx + (ex - sx) * f, sy + (ey - sy) * f
        for side in (-1, 1):
            a2 = stem + side * rnd.uniform(0.6, 1.0)
            ln = (0.30 - 0.16 * f) * N * rnd.uniform(0.85, 1.1)
            sprig(px, py, a2, ln, 2)
    sprig(sx, sy, stem, math.hypot(ex - sx, ey - sy), 4)
    card = card.filter(ImageFilter.SMOOTH)
    save(np.asarray(card, dtype=np.float32) / 255.0, 'leaves_conifer.png')


def main():
    print('Ground (Terrain3D):')
    for n in ('grass', 'forest', 'soil', 'gravel'):
        ground(n)
    ground('asphalt', out_name='paved')
    print('Roads, trees, buildings:')
    plain('asphalt')
    plain('bark', tint=(0.42, 0.38, 0.34))
    plain('siding', neutral=True)
    plain('brick')
    plain('roof')
    leaf_cards()


if __name__ == '__main__':
    main()
