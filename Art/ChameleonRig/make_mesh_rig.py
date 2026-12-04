"""Builds the mesh rig for the painted chameleon from the cut-out layers.

Input:  source/*.png + source/rig.json  (full-canvas 1254x1254 layers, cut by
        source/scripts/rig.py from the painted top-down chameleon)
Output: mesh/  (copied into Tomatail.app/Contents/Resources/ChameleonMesh)
        body.png   – body + tail "unrolled" into one straight strip: row = arc
                     length along the spine (neck at the top, tail tip at the
                     bottom), column = sideways offset. The curled tail tip of
                     the painting is straightened, so the app can bend the
                     whole strip along the simulated spine (and roll the tail
                     itself when the chameleon rests).
        head.png, front_left_leg.png, …  – rigid sprites, cropped
        mesh.json  – strip landmarks and widths, sprite pivots and feet

Run:  python3 Art/ChameleonRig/make_mesh_rig.py   (needs numpy, pillow, scipy)
"""
import json, os
import numpy as np
from PIL import Image
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "source")
OUT = os.path.join(HERE, "mesh")
os.makedirs(OUT, exist_ok=True)
rig = json.load(open(os.path.join(SRC, "rig.json")))
CX = 626.0          # symmetry axis of the painting
TOP = 328.0         # the strip starts here (under the head, hidden by it)
STRAIGHT_TO = 900.0  # spine is the vertical axis down to here, then traced
HW = 150            # strip half-width in source pixels (torso is ~141)


def load(name):
    return np.asarray(Image.open(os.path.join(SRC, name + ".png")).convert("RGBA")).astype(np.float32) / 255


def over(top, bottom):
    a = top[..., 3:4]
    out = np.empty_like(top)
    out[..., 3:4] = a + bottom[..., 3:4] * (1 - a)
    pm = top[..., :3] * a + bottom[..., :3] * bottom[..., 3:4] * (1 - a)
    out[..., :3] = pm / np.maximum(out[..., 3:4], 1e-6)
    return out


# ---------------------------------------------------------------- body + tail
comp = load("tail_tip")
comp = over(load("tail_base"), comp)
comp = over(load("body_torso"), comp)
A = ndi.binary_fill_holes(comp[..., 3] > 0.3).astype(np.float32)
H, W = A.shape


def run_width(p, n, limit=80):
    """Extent of the solid run through p along ±n: (left, right) in px."""
    ext = []
    for sgn in (-1, 1):
        k = 0
        while k < limit:
            q = p + n * sgn * (k + 1)
            x, y = int(round(q[0])), int(round(q[1]))
            if not (0 <= x < W and 0 <= y < H) or A[y, x] < 0.5:
                break
            k += 1
        ext.append(k)
    return ext


# Centre line: straight down the axis, then traced through the curl by
# re-centring every small step on the tail's cross-section.
pts = [np.array([CX, y]) for y in np.arange(TOP, STRAIGHT_TO, 1.0)]
p = np.array([CX, STRAIGHT_TO]); d = np.array([0.0, 1.0])
for _ in range(2000):
    pts.append(p.copy())
    n = np.array([d[1], -d[0]])
    l, r = run_width(p, n, 40)
    if l + r < 3:
        break
    # nudge toward the middle of the cross-section, a little per step
    shift = np.clip((r - l) / 2 * 0.25, -0.6, 0.6)
    q = p + d * 1.0 + n * shift
    nd = (q - p) / np.linalg.norm(q - p)
    d = 0.8 * d + 0.2 * nd
    d /= np.linalg.norm(d)
    p = q
    if A[int(round(p[1])), int(round(p[0]))] < 0.3:
        break
pts = np.array(pts)
# smooth only the traced part, resample at 1 px arc length
k0 = int(STRAIGHT_TO - TOP)
tail = pts[k0 - 40:]
tail = np.stack([ndi.gaussian_filter1d(tail[:, i], 12, mode="nearest") for i in (0, 1)], 1)
pts = np.concatenate([pts[:k0 - 40], tail])
seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
s = np.concatenate([[0], np.cumsum(seg)])
L = s[-1]
rows = int(np.floor(L)) + 1
ss = np.arange(rows, dtype=float)
cx = np.interp(ss, s, pts[:, 0]); cy = np.interp(ss, s, pts[:, 1])
C = np.stack([cx, cy], 1)
D = np.gradient(C, axis=0)
D /= np.linalg.norm(D, axis=1, keepdims=True)
N = np.stack([D[:, 1], -D[:, 0]], 1)  # image "right" when walking down

# sample the strip (premultiplied bilinear)
u = np.arange(-HW, HW + 1, dtype=float)
X = C[:, 0:1] + N[:, 0:1] * u[None, :]
Y = C[:, 1:2] + N[:, 1:2] * u[None, :]
pm = np.dstack([comp[..., :3] * comp[..., 3:4], comp[..., 3:4]])
strip = np.stack([ndi.map_coordinates(pm[..., c], [Y, X], order=1, mode="constant") for c in range(4)], -1)
# keep only the run connected to the centre (the curl's other coils must not leak in)
half = np.zeros(rows)
for i in range(rows):
    l, r = run_width(C[i], N[i], HW)
    lo, hi = HW - l - 2, HW + r + 2
    strip[i, :max(lo, 0)] = 0
    strip[i, hi + 1:] = 0
    half[i] = max(l, r) + 2
a = strip[..., 3:4]
rgb = strip[..., :3] / np.maximum(a, 1e-6)
out = np.dstack([rgb, a]).clip(0, 1)
out[out[..., 3] < 0.004] = 0
Image.fromarray((out * 255).round().astype(np.uint8), "RGBA").save(os.path.join(OUT, "body.png"), optimize=True)


def row_of(y):  # straight part: row = y - TOP
    return float(y - TOP)


parts = rig["parts"]
landmarks = {
    "neck": row_of(parts["head"]["pivot"]["y"]),
    "shoulder": row_of(parts["front_left_leg"]["pivot"]["y"]),
    "hip": row_of(parts["back_left_leg"]["pivot"]["y"]),
    "tailBase": row_of(parts["tail_base"]["pivot"]["y"]),
    "tip": float(rows - 1),
}

# ---------------------------------------------------------------- sprites
# Leg bones in the painting (left legs; right legs are mirrored about CX):
# shoulder/hip pivot → elbow/knee → middle of the hand/foot.
BONES = {
    "front_left_leg": [(540, 422), (458, 448), (405, 375)],
    "back_left_leg": [(538, 697), (462, 660), (418, 735)],
}
for k in list(BONES):
    BONES[k.replace("left", "right")] = [(2 * CX - x, y) for x, y in BONES[k]]
CELL = 10  # leg mesh grid, source px

torso_a = load("body_torso")[..., 3]


def seg_dist(px, py, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float)
    d = b - a
    t = np.clip(((px - a[0]) * d[0] + (py - a[1]) * d[1]) / (d @ d), 0, 1)
    return np.hypot(px - (a[0] + t * d[0]), py - (a[1] + t * d[1]))


def round_root(name):
    """The leg as painted outside the body, and inside it (and just past its
    edge) a plain round tube ending in a ball at the shoulder/hip. The
    cut-out's hidden part had straight edges that showed when the leg turned."""
    lay = load(name)
    a = lay[..., 3]
    p0, p1, _ = BONES[name]
    d = np.subtract(p1, p0).astype(float); seglen = np.linalg.norm(d); d /= seglen
    n = np.array([-d[1], d[0]])
    # where the bone leaves the body, and the limb's thickness a little further on
    exit_t = next(t for t in np.arange(0, seglen, 1.0)
                  if torso_a[int(p0[1] + d[1] * t), int(p0[0] + d[0] * t)] < 0.5)
    q = np.array(p0) + d * min(exit_t + 18, seglen * 0.8)
    run = []
    for sgn in (-1, 1):
        k = 0
        while k < 80:
            z = q + n * sgn * (k + 1)
            if a[int(round(z[1])), int(round(z[0]))] < 0.5: break
            k += 1
        run.append(k)
    r = (run[0] + run[1]) / 2
    along = (XX - p0[0]) * d[0] + (YY - p0[1]) * d[1]
    cut = exit_t + 10  # tube up to here, painted limb beyond (soft over 4 px)
    painted = a * (torso_a < 0.5) * np.clip((along - cut) / 4 + 0.5, 0, 1)
    tube = np.clip(r + 0.5 - seg_dist(XX, YY, p0, p1), 0, 1) * (a > 0)
    alpha = np.maximum(painted, tube)
    rgba = lay.copy(); rgba[..., 3] = alpha
    return rgba, r


YY, XX = np.mgrid[0:H, 0:W].astype(np.float32)
sprites = {}
for name in ["head", "front_left_leg", "front_right_leg", "back_left_leg", "back_right_leg"]:
    piv = parts[name]["pivot"]
    if name == "head":
        img = Image.open(os.path.join(SRC, name + ".png")).convert("RGBA")
    else:
        rgba, radius = round_root(name)
        img = Image.fromarray((rgba * 255).round().clip(0, 255).astype(np.uint8), "RGBA")
    x0, y0, x1, y1 = img.getbbox()
    x0 -= 2; y0 -= 2; x1 += 2; y1 += 2
    crop = img.crop((x0, y0, x1, y1))
    crop.save(os.path.join(OUT, name + ".png"), optimize=True)
    entry = {
        "file": name + ".png",
        "origin": [x0, y0],
        "size": [x1 - x0, y1 - y0],
        # where it hangs on the body strip: row and sideways offset (+ = image right)
        "anchor": {"row": row_of(piv["y"]), "offset": float(piv["x"] - CX)},
        "pivot": [piv["x"] - x0, piv["y"] - y0],
    }
    if name == "head":
        a = np.asarray(crop)[..., 3] > 128
        yy, xx = np.nonzero(a)
        entry["snout"] = [float(CX - x0), float(yy.min())]  # yy is already in the crop
    else:
        bones = [[float(x - x0), float(y - y0)] for x, y in BONES[name]]
        entry["bones"] = bones
        entry["foot"] = bones[2]
        # A grid over the sprite, only the cells that have paint, each vertex
        # weighted between the upper bone and the lower bone (smooth elbow).
        ca = np.asarray(crop)[..., 3]
        w, h = crop.size
        nx, ny = (w + CELL - 1) // CELL, (h + CELL - 1) // CELL
        verts, weights, index = [], [], {}
        tris = []
        for j in range(ny):
            for i in range(nx):
                if ca[j * CELL:(j + 1) * CELL, i * CELL:(i + 1) * CELL].max() == 0:
                    continue
                corner = []
                for (ii, jj) in [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]:
                    if (ii, jj) not in index:
                        vx, vy = min(ii * CELL, w), min(jj * CELL, h)
                        d1 = seg_dist(np.float32(vx), np.float32(vy), bones[0], bones[1])
                        d2 = seg_dist(np.float32(vx), np.float32(vy), bones[1], bones[2])
                        w2 = d1 ** 2 / max(d1 ** 2 + d2 ** 2, 1e-6)
                        index[(ii, jj)] = len(verts)
                        verts.append([float(vx), float(vy)])
                        weights.append(round(float(w2), 3))
                    corner.append(index[(ii, jj)])
                tris += [corner[0], corner[1], corner[2], corner[0], corner[2], corner[3]]
        entry["mesh"] = {"vertices": verts, "lowerWeights": weights, "triangles": tris}
        entry["rootRadius"] = radius
    sprites[name] = entry

meta = {
    "note": "Generated by Art/ChameleonRig/make_mesh_rig.py. Units: source pixels (1254 canvas).",
    "strip": {"file": "body.png", "rows": rows, "halfWidth": HW,
              "widths": [round(float(v), 1) for v in half[::4]], "widthStep": 4,
              "landmarks": landmarks},
    "sprites": sprites,
    "drawOrder": ["back_left_leg", "back_right_leg", "front_left_leg", "front_right_leg", "body", "head"],
}
json.dump(meta, open(os.path.join(OUT, "mesh.json"), "w"), indent=1)
print("rows", rows, "landmarks", landmarks)
