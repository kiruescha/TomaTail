import numpy as np, cv2, json, sys, os
from scipy import ndimage as ndi

SRC = sys.argv[1]
OUT = sys.argv[2]
os.makedirs(OUT, exist_ok=True)

bgr = cv2.imread(SRC)
img = bgr[:, :, ::-1].astype(np.float32)  # RGB
H, W = img.shape[:2]
YY, XX = np.mgrid[0:H, 0:W]
CX = 626.0  # symmetry axis

# ---------------------------------------------------------------- matte
mn = img.min(2)
core = (mn < 240).astype(np.uint8)
n, lab, st, _ = cv2.connectedComponentsWithStats(core)
core = lab == (1 + np.argmax(st[1:, 4]))
core = ndi.binary_fill_holes(core)
solid = ndi.binary_erosion(core, iterations=2)
band = ndi.binary_dilation(core, iterations=3) & ~solid
_, (iy, ix) = ndi.distance_transform_edt(~solid, return_indices=True)
F = img[iy, ix]  # nearest solid colour
alpha = np.zeros((H, W), np.float32)
alpha[solid] = 1
fb = F - 255; cb = img - 255
a_band = np.clip((fb * cb).sum(2) / np.maximum((fb * fb).sum(2), 1), 0, 1)
alpha[band] = a_band[band]
alpha[alpha < 0.02] = 0
# drop faint halo specks not attached to the animal (compression noise in the white bg)
lab_a, _ = ndi.label(alpha > 0, structure=np.ones((3, 3)))
alpha[~np.isin(lab_a, np.unique(lab_a[solid]))] = 0
# decontaminate colour: C = a F + (1-a) 255
rgb = img.copy()
a3 = alpha[..., None]
un = (img - (1 - a3) * 255) / np.maximum(a3, 1e-3)
w = np.clip((alpha - 0.25) / 0.5, 0, 1)[..., None]
dec = np.clip(w * un + (1 - w) * F, 0, 255)
rgb[band] = dec[band]
sil = alpha > 0

# ---------------------------------------------------------------- cut geometry
# head bottom: dark rim line found per column
L = img @ np.array([0.3, 0.59, 0.11], np.float32)
xs = np.arange(546, 709)
ys = np.array([355 + np.argmin(L[355:400, x]) for x in xs], float)
ys = ndi.median_filter(ys, 7)
def head_line(x):
    y = np.interp(x, xs, ys)
    return np.where((x >= 540) & (x <= 714), y, 362)
head_reg = (YY <= head_line(XX)) & (XX > 480) & (XX < 775)

def mirror(pts):
    return [(2 * CX - x, y) for x, y in pts][::-1]

left = [(548, 300), (548, 368), (535, 400), (522, 430), (510, 462), (503, 490),
        (470, 560), (503, 630), (510, 647), (522, 680), (535, 710), (548, 740),
        (553, 760), (558, 780), (561, 795)]
# rounded bottom of torso (convex arc, overlaps tail_base)
arc = [(CX + 65 * np.cos(t), 795 + 20 * np.sin(t)) for t in np.linspace(np.pi, 0, 25)]
torso_poly = np.array(left + arc[1:-1] + mirror(left), np.int32)
torso_reg = np.zeros((H, W), np.uint8)
cv2.fillPoly(torso_reg, [torso_poly], 1, lineType=cv2.LINE_8)
torso_reg = torso_reg.astype(bool) & ~head_reg

def tail_split(x):  # rounded bottom of tail_base
    d = np.clip((x - CX) / 36.0, -1, 1)
    return 984 + 12 * np.sqrt(1 - d * d)
below_torso = sil & ~torso_reg & ~head_reg & (XX > 545) & (XX < 712) & (YY > 770)
tail_tip_reg = below_torso & (YY > tail_split(XX))
tail_base_reg = below_torso & ~tail_tip_reg

rest = sil & ~head_reg & ~torso_reg & ~below_torso
parts_reg = {
    'head': sil & head_reg,
    'body_torso': sil & torso_reg,
    'front_left_leg': rest & (XX < CX) & (YY < 560),
    'front_right_leg': rest & (XX >= CX) & (YY < 560),
    'back_left_leg': rest & (XX < CX) & (YY >= 560),
    'back_right_leg': rest & (XX >= CX) & (YY >= 560),
    'tail_base': tail_base_reg,
    'tail_tip': tail_tip_reg,
}
# reassign stray islands (anti-aliased specks) to the neighbouring part they touch most
names = list(parts_reg)
for _ in range(2):
    for k in names:
        lab_, n_ = ndi.label(parts_reg[k], structure=np.ones((3, 3)))
        if n_ <= 1: continue
        sizes = ndi.sum(np.ones_like(lab_), lab_, range(1, n_ + 1))
        keep = 1 + int(np.argmax(sizes))
        for i in range(1, n_ + 1):
            if i == keep: continue
            isl = lab_ == i
            ring = ndi.binary_dilation(isl, iterations=2) & ~isl
            cnt = {j: (parts_reg[j] & ring).sum() for j in names if j != k}
            best = max(cnt, key=cnt.get)
            if cnt[best] == 0:  # floating halo speck: give it to the nearest part
                dist = {j: ndi.distance_transform_edt(~parts_reg[j])[isl].min() for j in names if j != k}
                best = min(dist, key=dist.get)
            parts_reg[k] = parts_reg[k] & ~isl
            parts_reg[best] = parts_reg[best] | isl
assert sum(r.astype(int) for r in parts_reg.values()).max() == 1
assert (sum(r.astype(int) for r in parts_reg.values()) == sil).all()

# rig: pivots (canvas px), parent, z (0 = bottom)
rig = {
    'tail_tip':        dict(pivot=(626, 990), parent='tail_base', z=0, r=40, dir=(0.0, 1.0)),
    'tail_base':       dict(pivot=(626, 796), parent='body_torso', z=1, r=70, dir=(0.0, 1.0)),
    'back_left_leg':   dict(pivot=(540, 697), parent='body_torso', z=2, r=64, dir=(-0.97, -0.25)),
    'back_right_leg':  dict(pivot=(712, 697), parent='body_torso', z=3, r=64, dir=(0.97, -0.25)),
    'front_left_leg':  dict(pivot=(540, 422), parent='body_torso', z=4, r=60, dir=(-0.95, 0.3)),
    'front_right_leg': dict(pivot=(712, 422), parent='body_torso', z=5, r=60, dir=(0.95, 0.3)),
    'body_torso':      dict(pivot=(626, 560), parent=None, z=6),
    'head':            dict(pivot=(626, 376), parent='body_torso', z=7),
}
order = sorted(rig, key=lambda k: rig[k]['z'])

layers = {}
for k in order:
    a = np.where(parts_reg[k], alpha, 0).astype(np.float32)
    layers[k] = np.dstack([rgb, a])

def covered_above(k):
    """pixels fully hidden by layers stacked above k (at rest)"""
    c = np.zeros((H, W), bool)
    for j in order:
        if rig[j]['z'] > rig[k]['z']:
            c |= layers[j][..., 3] >= 0.999
    return c

def extrude(lay, fill, d, skip=3, T=160):
    """fill pixels by walking back along -d (the limb axis) into the part's own
    solid pixels, then `skip` further px; fallback nearest solid pixel."""
    src = lay[..., 3] >= 0.999
    src = ndi.binary_erosion(src, iterations=1)
    out = lay.copy()
    py, px = np.where(fill)
    got = np.zeros(len(py), bool)
    vals = np.zeros((len(py), 3), np.float32)
    dx, dy = d
    for t in range(1, T):
        sx = np.round(px - dx * t).astype(int); sy = np.round(py - dy * t).astype(int)
        ok = (~got) & (sx >= 0) & (sx < W) & (sy >= 0) & (sy < H)
        hit = np.zeros_like(ok)
        hit[ok] = src[sy[ok], sx[ok]]
        if hit.any():
            sx2 = np.clip(np.round(px - dx * (t + skip)).astype(int), 0, W - 1)
            sy2 = np.clip(np.round(py - dy * (t + skip)).astype(int), 0, H - 1)
            good2 = src[sy2, sx2]
            vals[hit & good2] = lay[sy2[hit & good2], sx2[hit & good2], :3]
            vals[hit & ~good2] = lay[sy[hit & ~good2], sx[hit & ~good2], :3]
            got |= hit
        if got.all():
            break
    if (~got).any():
        _, (ny, nx) = ndi.distance_transform_edt(~src, return_indices=True)
        vals[~got] = lay[ny[py[~got], px[~got]], nx[py[~got], px[~got]], :3]
    out[py, px, :3] = vals
    out[py, px, 3] = 1.0
    # soften extrusion streaks inside the fill only
    blur = cv2.GaussianBlur(out[..., :3], (0, 0), 1.2)
    m = ndi.binary_dilation(fill, iterations=1) & ~(lay[..., 3] >= 0.999)
    m = fill
    out[m, :3] = blur[m]
    return out

def disc(c, r):
    return (XX - c[0]) ** 2 + (YY - c[1]) ** 2 <= r * r

# ---- legs + tail: rounded overlap under the parent (disc around pivot)
for k in ['tail_tip', 'tail_base', 'back_left_leg', 'back_right_leg', 'front_left_leg', 'front_right_leg']:
    R = rig[k]
    hid = covered_above(k)
    own = layers[k][..., 3] > 0
    fill = disc(R['pivot'], R['r']) & hid & ~own
    # extrude from the side of the cut facing the limb: direction points from limb into body
    d = -np.array(R['dir']); d = d / np.linalg.norm(d)
    layers[k] = extrude(layers[k], fill, d)

# ---- torso: fill behind the head (dome under the head's lower edge)
hid = covered_above('body_torso')
own = layers['body_torso'][..., 3] > 0
dome = ((XX - 626) / 79.0) ** 2 + ((YY - 384) / 52.0) ** 2 <= 1
fill = dome & hid & ~own & (YY > 330)
layers['body_torso'] = extrude(layers['body_torso'], fill, np.array([0.0, -1.0]), skip=6)

# ---------------------------------------------------------------- save
for k in order:
    o = np.clip(layers[k], 0, None)
    out = np.dstack([o[..., :3], o[..., 3] * 255]).round().clip(0, 255).astype(np.uint8)
    out[out[..., 3] == 0] = 0
    cv2.imwrite(f'{OUT}/{k}.png', cv2.cvtColor(out, cv2.COLOR_RGBA2BGRA), [cv2.IMWRITE_PNG_COMPRESSION, 9])

meta = {
    'canvas': {'width': W, 'height': H},
    'coords': 'pixels, origin top-left, y down. pivot_norm = pivot / canvas size. Every PNG is full canvas, part at its original position.',
    'draw_order_bottom_to_top': order,
    'parts': {}
}
for k in order:
    a = layers[k][..., 3] > 0
    ys_, xs_ = np.where(a)
    p = rig[k]['pivot']
    meta['parts'][k] = {
        'file': f'{k}.png',
        'z': rig[k]['z'],
        'parent': rig[k]['parent'],
        'pivot': {'x': p[0], 'y': p[1]},
        'pivot_norm': {'x': round(p[0] / W, 5), 'y': round(p[1] / H, 5)},
        'bbox': {'x': int(xs_.min()), 'y': int(ys_.min()), 'w': int(xs_.max() - xs_.min() + 1), 'h': int(ys_.max() - ys_.min() + 1)},
        'tested_rotation_deg': [-15, 15],
    }
json.dump(meta, open(f'{OUT}/rig.json', 'w'), indent=2)
np.save(f'{OUT}/../alpha_full.npy', alpha)
print('ok')
