"""Turns one painted top-down character into a mesh pet for Tomatail.

    python make_painted_pet.py <pet-dir> --grid     # grid.png (grid-<pose>.png): the
                                                    # painting with labelled pixel coordinates
    python make_painted_pet.py <pet-dir>            # cut, unroll, write mesh/

Two body plans:

  lizard (default): one painting.png, long body, long tail, four legs spread
      out to the sides (the gecko, the chameleon).
  mammal: short legs mostly under the body, an optional tail, and several
      poses, one painting each ("walk" and "rest" for a dog). cut.json has a
      "poses" object; each pose is cut on its own into mesh/<pose>/ and the
      app blends between them (see PaintedPets.swift, MammalMeshPainter).

<pet-dir> holds:
    painting.png  (lizard) the character seen from above, head up, tail down,
                  four legs spread to the sides; transparent or plain white background
    painting-<pose>.png  (mammal) one painting per pose, same scale, head up
    cut.json      where the parts are (see CUT below, pixels of the painting)

Writes:
    <pet-dir>/mesh/   body.png (body [+ tail] unrolled into a straight strip),
                      head.png, leg sprites with two-bone meshes, mesh.json
                      (mammal: one such set per pose in mesh/<pose>/), pet.json
                      → copied into the app by make-app.sh
    <pet-dir>/check.png  (check-<pose>.png) the cut drawn over the painting (look at it!)

Needs numpy, pillow, scipy.

CUT (cut.json), everything in painting pixels, origin top-left, y down:
    name            shown in the app's menu (looked up in the String Catalog)
    pet             which pet wears it: "chameleon" (default), "gecko" or "corgi"
    body_plan       "lizard" (default) or "mammal"
    poses           (mammal) {"walk": {...}, "rest": {...}}: each pose holds the
                    fields below for its own painting ("painting": file name,
                    default painting-<pose>.png); fields given next to "poses"
                    are defaults for every pose
    axis_x          the body's centre line (x)
    neck_y          where the head turns on the body
    head_line       optional [[x, y], ...] left to right: the head's lower edge;
                    default a straight line at neck_y
    head_poly       optional [[x, y], ...]: the head's outline, drawn round it by
                    hand (when paws lie against the head)
    strip_top       optional: where the body strip starts under the head
                    (default neck_y - 48)
    shoulder_y, hip_y
    tail_base_y, trace_from_y   (with a tail) the spine runs straight down axis_x
                    to trace_from_y; below it the tail's centre line is traced
    rump_y          (no tail) the back end of the body; the strip stops there
    legs            {"front_left": [shoulder, elbow, middle of hand],
                     "back_left": [hip, knee, middle of foot]}  ([x, y] each);
                    "front_right"/"back_right" optional (default: mirrored).
                    Mammals may leave out any pair (legs hidden under the body).
    half_width      optional strip half-width (default: widest body + 10)
    matte_threshold optional: white background brighter than this (0-255,
                    default 240) is cut away
    hue_shift       optional: turns the painting's colours round the colour
                    wheel by this many degrees before cutting (shading, white
                    and black stay as painted); the gecko uses -33 (green to
                    orange) while painting.png stays as it was painted
"""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as ndi


def grid(painting, out):
    """The painting with a labelled pixel grid, for measuring cut.json."""
    img = Image.open(painting).convert("RGBA")
    W, H = img.size
    bg = Image.new("RGBA", img.size, (255, 255, 255, 255))
    bg.alpha_composite(img)
    d = ImageDraw.Draw(bg)
    step = 50
    for x in range(0, W, step):
        d.line([(x, 0), (x, H)], fill=(255, 0, 0, 90) if x % 100 else (255, 0, 0, 170), width=1)
        if x % 100 == 0:
            d.text((x + 2, 2), str(x), fill=(200, 0, 0, 255))
    for y in range(0, H, step):
        d.line([(0, y), (W, y)], fill=(0, 0, 255, 90) if y % 100 else (0, 0, 255, 170), width=1)
        if y % 100 == 0:
            d.text((2, y + 2), str(y), fill=(0, 0, 200, 255))
    bg.convert("RGB").save(out)
    print("wrote", out, f"({W}x{H})")


def white_matte_core(rgb, cut):
    """The character on a white background: the biggest blob of paint
    darker than the threshold, holes filled (white fur inside an outline
    stays)."""
    mn = rgb.min(2)
    lab, n = ndi.label(mn < float(cut.get("matte_threshold", 240)))
    sizes = ndi.sum(np.ones_like(lab), lab, range(1, n + 1))
    return ndi.binary_fill_holes(lab == 1 + int(np.argmax(sizes)))


def hue_shifted(rgb, degrees):
    """`rgb` (0-255 floats) with every hue turned by `degrees` (HSV); grey,
    white and black stay where they are, and so does every value."""
    r, g, b = (rgb[..., i] / 255 for i in range(3))
    mx = np.maximum(np.maximum(r, g), b)
    d = mx - np.minimum(np.minimum(r, g), b)
    h = np.zeros_like(mx)
    m = d > 1e-6
    rr = (mx == r) & m
    gg = (mx == g) & m & ~rr
    bb = m & ~rr & ~gg
    h[rr] = ((g - b)[rr] / d[rr]) % 6
    h[gg] = (b - r)[gg] / d[gg] + 2
    h[bb] = (r - g)[bb] / d[bb] + 4
    h = (h * 60 + degrees) % 360
    s = np.where(mx > 0, d / np.maximum(mx, 1e-6), 0)
    c = mx * s
    x = c * (1 - np.abs((h / 60) % 2 - 1))
    i = (h // 60).astype(int) % 6
    z = np.zeros_like(c)
    R = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [c, x, z, z, x, c])
    G = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [x, c, c, x, z, z])
    B = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [z, z, x, c, c, x])
    return np.stack([R, G, B], -1) * 255 + (mx - c)[..., None] * 255


def cut_pose(painting, cut, OUT, check_path):
    """Cuts one painting into a strip, a head and legs (mesh.json in OUT)."""
    src = np.asarray(Image.open(painting).convert("RGBA")).astype(np.float32)
    H, W = src.shape[:2]
    os.makedirs(OUT, exist_ok=True)
    CX = float(cut["axis_x"])
    NECK = float(cut["neck_y"])
    TOP = float(cut.get("strip_top", NECK - 48))
    # A tail is optional (mammals): without trace_from_y the strip runs straight
    # down the axis to rump_y, the back end of the body.
    HAS_TAIL = "trace_from_y" in cut
    STRAIGHT_TO = float(cut["trace_from_y"] if HAS_TAIL else cut["rump_y"] + 6)
    YY, XX = np.mgrid[0:H, 0:W].astype(np.float32)

    # ---------------------------------------------------------------- matte
    rgb = src[..., :3]
    if src[..., 3].min() < 250:  # real transparency
        alpha = src[..., 3] / 255
        # drop specks not connected to the animal
        lab, n = ndi.label(alpha > 0.05, structure=np.ones((3, 3)))
        if n > 1:
            sizes = ndi.sum(np.ones_like(lab), lab, range(1, n + 1))
            alpha = alpha * (lab == 1 + int(np.argmax(sizes)))
        rgb = rgb.copy()
    else:  # white background: matte it (colour decontaminated at the edge)
        core = white_matte_core(rgb, cut)
        if "matte_solid" in cut:
            # Fur fading pale into the white (no outline): only paint darker
            # than matte_solid (or enclosed by it) counts as solid; the pale
            # fringe outside it gets its alpha from the colour, so it does not
            # show as a light rim on a dark background.
            solid = ndi.binary_fill_holes(core & (rgb.min(2) < float(cut["matte_solid"])))
            solid = ndi.binary_erosion(solid, iterations=1)
        else:
            solid = ndi.binary_erosion(core, iterations=2)
        band = ndi.binary_dilation(core, iterations=3) & ~solid
        _, (iy, ix) = ndi.distance_transform_edt(~solid, return_indices=True)
        F = rgb[iy, ix]
        alpha = np.zeros((H, W), np.float32)
        alpha[solid] = 1
        fb = F - 255; cb = rgb - 255
        alpha[band] = np.clip((fb * cb).sum(2) / np.maximum((fb * fb).sum(2), 1), 0, 1)[band]
        if "matte_solid" in cut:
            # A grey drop shadow or glow painted round the animal has no hue:
            # next to coloured fur, a pixel is only as opaque as its colour is
            # strong (half the fur's chroma: half covered).
            chroma = lambda c: c.max(2) - c.min(2)
            # (Darker than the fur next to it is shadow too: fur fading into
            # white only gets lighter.) The fringe left fades a little faster.
            shade = (chroma(F) > 25) | (rgb.mean(2) < F.mean(2) - 3)
            cap = np.where(shade, chroma(rgb) / np.maximum(chroma(F), 1), 1.0)
            alpha[band] = (np.minimum(alpha, np.clip(cap * 1.15, 0, 1)) ** 1.6)[band]
        alpha[alpha < 0.02] = 0
        a3 = alpha[..., None]
        un = (rgb - (1 - a3) * 255) / np.maximum(a3, 1e-3)
        w = np.clip((alpha - 0.25) / 0.5, 0, 1)[..., None]
        rgb = rgb.copy()
        rgb[band] = np.clip(w * un + (1 - w) * F, 0, 255)[band]
    if cut.get("hue_shift"):  # after the matte: the cut stays exactly the same
        rgb = np.clip(hue_shifted(rgb, float(cut["hue_shift"])), 0, 255)
    rgb /= 255
    sil = alpha > 0
    solidA = alpha > 0.5

    # ---------------------------------------------------------------- legs' bones
    # Any of the four legs may be missing (a corgi's hind legs are hidden under
    # the body when it stands); a right leg defaults to the left one mirrored.
    legs = {}
    for front in ("front", "back"):
        lb = cut.get("legs", {}).get(front + "_left")
        rb = cut.get("legs", {}).get(front + "_right")
        if lb is None and rb is None:
            continue
        if lb is not None:
            legs[front + "_left_leg"] = [tuple(map(float, p)) for p in lb]
        legs[front + "_right_leg"] = [tuple(map(float, p)) for p in rb] if rb else [(2 * CX - x, y) for x, y in legs[front + "_left_leg"]]

    # ---------------------------------------------------------------- head
    if "head_line" in cut:
        hl = np.array(cut["head_line"], float)
        line_y = np.interp(XX, hl[:, 0], hl[:, 1], left=NECK, right=NECK)
    else:
        line_y = np.full((H, W), NECK, np.float32)
    if "head_poly" in cut:
        # The head drawn round by hand: for paws lying beside the head (a dog
        # resting with its front legs forward), which touch it in the painting.
        poly = Image.new("L", (W, H), 0)
        ImageDraw.Draw(poly).polygon([tuple(map(float, q)) for q in cut["head_poly"]], fill=255)
        head = sil & (np.asarray(poly) > 0)
    else:
        lab, _ = ndi.label(sil & (YY <= line_y), structure=np.ones((3, 3)))
        ys = np.nonzero(sil[:, int(CX)])[0]
        head_seed = lab[int(ys.min()) + 3, int(CX)] if len(ys) else 0
        head = (lab == head_seed) & (head_seed > 0)

    # ---------------------------------------------------------------- torso tube
    # Half-width each side of the axis, row by row, with the leg roots bridged
    # (the legs widen the rows where they join).
    def run(y, sgn, limit):
        x = int(CX); k = 0
        while k < limit:
            xx = x + sgn * (k + 1)
            if xx < 0 or xx >= W or not solidA[y, xx]:
                break
            k += 1
        return k

    y0, y1 = int(TOP), int(STRAIGHT_TO)
    rows = np.arange(y0, y1 + 1)
    half = {}
    for side, sgn in (("left", -1), ("right", 1)):
        wv = np.array([run(y, sgn, W) for y in rows], float)
        for name, b in legs.items():
            if side not in name:
                continue
            up = np.hypot(b[1][0] - b[0][0], b[1][1] - b[0][1])
            R = max(0.55 * up, 24)
            lo, hi = b[0][1] - R, b[0][1] + R
            m = (rows >= lo) & (rows <= hi)
            out = ~m
            wv[m] = np.interp(rows[m], rows[out], wv[out])
        # under the head the body keeps its neck width
        wv[rows < NECK] = wv[np.searchsorted(rows, NECK)]
        half[side] = ndi.gaussian_filter1d(wv, 3)
        if "tube" in cut:
            # The body's half-width set by hand, [[y, half], ...] (where paws lie
            # against the body, as a dog's front legs beside its head and ears,
            # the measured width would take the paws in).
            k = np.array(cut["tube"], float)
            inside = (rows >= k[:, 0].min()) & (rows <= k[:, 0].max())
            half[side][inside] = np.interp(rows[inside], k[:, 0], k[:, 1])
    tube = np.zeros((H, W), bool)
    for i, y in enumerate(rows):
        tube[y, int(CX - half["left"][i]):int(CX + half["right"][i]) + 1] = True

    # ---------------------------------------------------------------- leg masks
    # (With a tail, nothing below trace_from_y is a leg; without one, hind
    # legs may stretch out behind the rump, as a dog lying flat does.)
    outside = sil & ~tube & ~head & ((YY <= STRAIGHT_TO) if HAS_TAIL else True)
    lab, _ = ndi.label(outside, structure=np.ones((3, 3)))
    leg_mask = {}
    for name, b in legs.items():
        reach = (np.hypot(b[1][0] - b[0][0], b[1][1] - b[0][1]) + np.hypot(b[2][0] - b[1][0], b[2][1] - b[1][1])) * 1.35
        near = np.hypot(XX - b[0][0], YY - b[0][1]) <= reach
        fx, fy = int(round(b[2][0])), int(round(b[2][1]))
        ids = np.unique(lab[max(fy - 6, 0):fy + 7, max(fx - 6, 0):fx + 7])
        ids = ids[ids > 0]
        if len(ids) == 0:
            sys.exit(f"{name}: no paint near the foot point {b[2]}; fix cut.json")
        leg_mask[name] = np.isin(lab, ids) & near
    any_leg = np.zeros((H, W), bool)
    for m in leg_mask.values():
        any_leg |= m

    # ---------------------------------------------------------------- body + tail
    body_alpha = alpha * (~any_leg & ~head)
    body_rgb = rgb.copy()
    # under the head: the body's own colours, carried up from the neck
    hidden = tube & (head | (YY < line_y)) & (YY >= TOP)
    src_body = (body_alpha > 0.99) & ~hidden & (YY > line_y)
    _, (ny, nx) = ndi.distance_transform_edt(~src_body, return_indices=True)
    body_rgb[hidden] = rgb[ny[hidden], nx[hidden]]
    body_alpha = np.where(hidden, 1.0, body_alpha)
    comp = np.dstack([body_rgb, body_alpha]).astype(np.float32)
    A = ndi.binary_fill_holes(body_alpha > 0.3).astype(np.float32)
    HW = int(cut.get("half_width", int(max(half["left"].max(), half["right"].max())) + 10))


    def run_width(p, n, limit=80):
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


    pts = [np.array([CX, y]) for y in np.arange(TOP, STRAIGHT_TO, 1.0)]
    # Below trace_from_y: step along the tail, re-centre each point on the
    # tail's cross-section, and steer by the last few centred points (a secant,
    # so the path neither wobbles nor spirals inward).
    p = np.array([CX, STRAIGHT_TO]); d = np.array([0.0, 1.0])
    for _ in range(4 * H if HAS_TAIL else 0):
        n = np.array([d[1], -d[0]])
        l, r = run_width(p, n, HW)
        if l + r < 3:
            break
        p = p + n * (r - l) / 2 * 0.5
        pts.append(p.copy())
        if len(pts) > 12:
            sec = pts[-1] - pts[-12]
            if np.linalg.norm(sec) > 1e-6:
                d = 0.7 * d + 0.3 * sec / np.linalg.norm(sec)
                d /= np.linalg.norm(d)
        p = p + d
        if not (0 <= p[0] < W and 0 <= p[1] < H) or A[int(round(p[1])), int(round(p[0]))] < 0.3:
            break
    pts = np.array(pts)
    k0 = int(STRAIGHT_TO - TOP)
    tail = pts[max(k0 - 40, 0):]
    if HAS_TAIL and len(tail) > 30:
        tail = np.stack([ndi.gaussian_filter1d(tail[:, i], 12, mode="nearest") for i in (0, 1)], 1)
    pts = np.concatenate([pts[:max(k0 - 40, 0)], tail])
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    Ltot = s[-1]
    nrows = int(np.floor(Ltot)) + 1
    ss = np.arange(nrows, dtype=float)
    C = np.stack([np.interp(ss, s, pts[:, 0]), np.interp(ss, s, pts[:, 1])], 1)
    D = np.gradient(C, axis=0)
    D /= np.linalg.norm(D, axis=1, keepdims=True)
    N = np.stack([D[:, 1], -D[:, 0]], 1)
    u = np.arange(-HW, HW + 1, dtype=float)
    X = C[:, 0:1] + N[:, 0:1] * u[None, :]
    Y = C[:, 1:2] + N[:, 1:2] * u[None, :]
    pm = np.dstack([comp[..., :3] * comp[..., 3:4], comp[..., 3:4]])
    strip = np.stack([ndi.map_coordinates(pm[..., c], [Y, X], order=1, mode="constant") for c in range(4)], -1)
    widths = np.zeros(nrows)
    for i in range(nrows):
        l, r = run_width(C[i], N[i], HW)
        lo, hi = HW - l - 2, HW + r + 2
        strip[i, :max(lo, 0)] = 0
        strip[i, hi + 1:] = 0
        widths[i] = max(l, r) + 2
    a = strip[..., 3:4]
    out = np.dstack([strip[..., :3] / np.maximum(a, 1e-6), a]).clip(0, 1)
    out[out[..., 3] < 0.004] = 0
    Image.fromarray((out * 255).round().astype(np.uint8), "RGBA").save(os.path.join(OUT, "body.png"), optimize=True)


    def row_of(y):
        return float(y - TOP)


    # Head end: the snout tip on the axis (the painted head reaches this far
    # ahead of the strip's first row; negative rows).
    snout_y = float(np.nonzero(head[:, int(CX)])[0].min()) if head[:, int(CX)].any() else TOP
    landmarks = {"snout": row_of(snout_y), "neck": row_of(NECK), "shoulder": row_of(cut["shoulder_y"]),
                 "hip": row_of(cut["hip_y"]), "tip": float(nrows - 1)}
    if HAS_TAIL:
        landmarks["tailBase"] = row_of(cut["tail_base_y"])
        order = ["neck", "shoulder", "hip", "tailBase", "tip"]
    else:
        # No tail: the strip ends at the rump (tailBase = tip for readers that expect one).
        landmarks["rump"] = landmarks["tailBase"] = float(min(nrows - 1, row_of(cut["rump_y"])))
        order = ["neck", "shoulder", "hip", "rump"]
    if not all(landmarks[a] < landmarks[b] for a, b in zip(order, order[1:])):
        sys.exit(f"landmarks out of order: {landmarks}")


    # ---------------------------------------------------------------- sprites
    def seg_dist(px, py, a, b):
        a = np.asarray(a, float); b = np.asarray(b, float)
        dd = b - a
        t = np.clip(((px - a[0]) * dd[0] + (py - a[1]) * dd[1]) / (dd @ dd), 0, 1)
        return np.hypot(px - (a[0] + t * dd[0]), py - (a[1] + t * dd[1]))


    def leg_sprite(name):
        """The leg as painted outside the body; inside it a round tube in the
        leg's own colours, ending in a ball at the shoulder/hip, so the root
        stays round when the leg swings."""
        m = leg_mask[name]
        p0, p1, _ = legs[name]
        dd = np.subtract(p1, p0); seglen = np.linalg.norm(dd); dd = dd / seglen
        nrm = np.array([-dd[1], dd[0]])
        exit_t = next((t for t in np.arange(0, seglen, 1.0)
                       if not tube[int(p0[1] + dd[1] * t), int(p0[0] + dd[0] * t)]), seglen * 0.5)
        # the limb's half-thickness: the leg mask's widest point near the upper
        # bone (the thigh is often mostly hidden under the body)
        inner = ndi.distance_transform_edt(m)
        near_upper = m & (seg_dist(XX, YY, p0, p1) < 0.6 * seglen)
        r = max(0.85 * float(inner[near_upper].max()) if near_upper.any() else 6.0, 6.0)
        # the painted leg, minus a few pixels next to the body (its anti-aliased
        # rim against the body would show as a sliver once the leg turns)
        far = ndi.distance_transform_edt(~tube) > 5
        keep = ndi.binary_opening(m & far, structure=np.ones((3, 3)), iterations=2)
        painted = alpha * keep
        tube_a = np.clip(r + 0.5 - seg_dist(XX, YY, p0, p1), 0, 1)
        a = np.maximum(painted, tube_a)
        # tube colours: the visible limb's cross-section, carried back along the
        # bone (so its shading runs lengthwise like the painted part)
        srcm = keep & (alpha > 0.99)
        t_s = next((t for t in np.arange(exit_t, seglen, 1.0)
                    if srcm[int(round(p0[1] + dd[1] * t)), int(round(p0[0] + dd[0] * t))]), None)
        col = rgb.copy()
        fill = (tube_a > 0) & ~srcm
        fy, fx = np.nonzero(fill)
        perp = (fx - p0[0]) * nrm[0] + (fy - p0[1]) * nrm[1]
        base = np.array(p0) + dd * (t_s + 4 if t_s is not None else exit_t)
        sx = np.clip(np.round(base[0] + nrm[0] * perp).astype(int), 0, W - 1)
        sy = np.clip(np.round(base[1] + nrm[1] * perp).astype(int), 0, H - 1)
        _, (iy, ix) = ndi.distance_transform_edt(~srcm, return_indices=True)
        col[fy, fx] = rgb[iy[sy, sx], ix[sy, sx]]
        col = np.where(fill[..., None], ndi.gaussian_filter(col, (1.5, 1.5, 0)), col)
        return np.dstack([col, a]), r


    def save_crop(rgba):
        img = Image.fromarray((rgba * 255).round().clip(0, 255).astype(np.uint8), "RGBA")
        x0, y0, x1, y1 = img.getbbox()
        x0 -= 2; y0 -= 2; x1 += 2; y1 += 2
        return img.crop((x0, y0, x1, y1)), x0, y0


    CELL = 10
    sprites = {}
    head_rgba = np.dstack([rgb, alpha * head])
    crop, x0, y0 = save_crop(head_rgba)
    crop.save(os.path.join(OUT, "head.png"), optimize=True)
    hy, hx = np.nonzero(np.asarray(crop)[..., 3] > 128)
    sprites["head"] = {"file": "head.png", "origin": [x0, y0], "size": list(crop.size),
                       "anchor": {"row": row_of(NECK), "offset": 0.0},
                       "pivot": [CX - x0, NECK - y0], "snout": [float(CX - x0), float(hy.min())]}
    radii = {}
    for name in legs:
        rgba, radius = leg_sprite(name)
        crop, x0, y0 = save_crop(rgba)
        crop.save(os.path.join(OUT, name + ".png"), optimize=True)
        bones = [[float(x - x0), float(y - y0)] for x, y in legs[name]]
        ca = np.asarray(crop)[..., 3]
        w, h = crop.size
        nx_, ny_ = (w + CELL - 1) // CELL, (h + CELL - 1) // CELL
        verts, weights, index, tris = [], [], {}, []
        for j in range(ny_):
            for i in range(nx_):
                if ca[j * CELL:(j + 1) * CELL, i * CELL:(i + 1) * CELL].max() == 0:
                    continue
                corner = []
                for (ii, jj) in [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]:
                    if (ii, jj) not in index:
                        vx, vy = min(ii * CELL, w), min(jj * CELL, h)
                        d1 = seg_dist(np.float32(vx), np.float32(vy), bones[0], bones[1])
                        d2 = seg_dist(np.float32(vx), np.float32(vy), bones[1], bones[2])
                        index[(ii, jj)] = len(verts)
                        verts.append([float(vx), float(vy)])
                        weights.append(round(float(d1 ** 2 / max(d1 ** 2 + d2 ** 2, 1e-6)), 3))
                    corner.append(index[(ii, jj)])
                tris += [corner[0], corner[1], corner[2], corner[0], corner[2], corner[3]]
        piv = legs[name][0]
        sprites[name] = {"file": name + ".png", "origin": [x0, y0], "size": list(crop.size),
                         "anchor": {"row": row_of(piv[1]), "offset": float(piv[0] - CX)},
                         "pivot": bones[0], "bones": bones, "foot": bones[2],
                         "mesh": {"vertices": verts, "lowerWeights": weights, "triangles": tris},
                         "rootRadius": radius}

    meta = {
        "note": "Generated by Art/PaintedPets/make_painted_pet.py. Units: painting pixels.",
        "strip": {"file": "body.png", "rows": nrows, "halfWidth": HW,
                  "widths": [round(float(v), 1) for v in widths[::4]], "widthStep": 4, "landmarks": landmarks},
        "sprites": sprites,
        "drawOrder": ["back_left_leg", "back_right_leg", "front_left_leg", "front_right_leg", "body", "head"],
    }
    json.dump(meta, open(os.path.join(OUT, "mesh.json"), "w"), indent=1)

    # ---------------------------------------------------------------- check.png
    base = Image.new("RGBA", (W, H), (255, 255, 255, 255))
    base.alpha_composite(Image.fromarray((np.dstack([rgb, alpha]) * 255).astype(np.uint8), "RGBA"))
    tint = np.zeros((H, W, 4), np.uint8)
    colors = {"head": (255, 0, 200), "front_left_leg": (0, 120, 255), "front_right_leg": (0, 200, 255),
              "back_left_leg": (255, 140, 0), "back_right_leg": (255, 210, 0)}
    for name, c in colors.items():
        if name != "head" and name not in leg_mask:
            continue
        m = head if name == "head" else leg_mask[name]
        tint[m] = (*c, 110)
    base.alpha_composite(Image.fromarray(tint, "RGBA"))
    dr = ImageDraw.Draw(base)
    for i in range(0, len(C), 3):
        dr.point(tuple(C[i]), fill=(255, 0, 0, 255))
    marks = [("neck", NECK), ("shoulder", cut["shoulder_y"]), ("hip", cut["hip_y"]), ("strip top", TOP)]
    marks += [("tail base", cut["tail_base_y"]), ("trace from", STRAIGHT_TO)] if HAS_TAIL else [("rump", cut["rump_y"])]
    for nm, y in marks:
        dr.line([(CX - 60, y), (CX + 60, y)], fill=(200, 0, 0, 255))
        dr.text((CX + 64, y - 6), nm, fill=(200, 0, 0, 255))
    for i, y in enumerate(rows):
        if i % 3 == 0:
            dr.point((CX - half["left"][i], y), fill=(0, 160, 0, 255))
            dr.point((CX + half["right"][i], y), fill=(0, 160, 0, 255))
    for b in legs.values():
        dr.line([b[0], b[1], b[2]], fill=(0, 0, 0, 255), width=3)
        for q in b:
            dr.ellipse([q[0] - 5, q[1] - 5, q[0] + 5, q[1] + 5], outline=(0, 0, 0, 255), width=2)
    if "head_poly" in cut:
        dr.line([tuple(map(float, q)) for q in cut["head_poly"] + cut["head_poly"][:1]], fill=(255, 0, 200, 255), width=2)
    base.convert("RGB").save(check_path)
    print("rows", nrows, "landmarks", landmarks, "half width", HW)
    print("wrote", OUT, "and", check_path)


if len(sys.argv) < 2:
    sys.exit(__doc__)
PET = os.path.abspath(sys.argv[1])
CUT = json.load(open(os.path.join(PET, "cut.json"))) if os.path.exists(os.path.join(PET, "cut.json")) else {}
MESH = os.path.join(PET, "mesh")

if "poses" in CUT:
    # Mammal (or any multi-pose pet): every pose cut on its own.
    shared = {k: v for k, v in CUT.items() if k not in ("poses", "name", "pet", "body_plan")}
    for pose, own in CUT["poses"].items():
        painting = os.path.join(PET, own.get("painting", f"painting-{pose}.png"))
        if "--grid" in sys.argv:
            grid(painting, os.path.join(PET, f"grid-{pose}.png"))
            continue
        print(f"--- pose {pose}")
        cut_pose(painting, {**shared, **own}, os.path.join(MESH, pose), os.path.join(PET, f"check-{pose}.png"))
    if "--grid" not in sys.argv:
        json.dump({"name": CUT.get("name", os.path.basename(PET)), "pet": CUT.get("pet", "corgi"),
                   "bodyPlan": CUT.get("body_plan", "mammal"), "poses": list(CUT["poses"])},
                  open(os.path.join(MESH, "pet.json"), "w"), ensure_ascii=False)
elif "--grid" in sys.argv:
    grid(os.path.join(PET, "painting.png"), os.path.join(PET, "grid.png"))
else:
    cut_pose(os.path.join(PET, "painting.png"), CUT, MESH, os.path.join(PET, "check.png"))
    json.dump({"name": CUT.get("name", os.path.basename(PET)), "pet": CUT.get("pet", "chameleon")},
              open(os.path.join(MESH, "pet.json"), "w"), ensure_ascii=False)
