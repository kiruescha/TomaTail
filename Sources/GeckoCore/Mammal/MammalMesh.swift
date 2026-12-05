import Foundation

/// A painted mammal: several paintings of the same animal in different
/// poses (a dog standing and a dog lying flat), each cut like a painted
/// lizard (Art/PaintedPets/make_painted_pet.py, body plan "mammal") into a
/// straight body strip, a rigid head and leg sprites. One `ChameleonMeshRig`
/// per pose; the painter blends between them.
///
/// Body plan: short legs mostly under the body, no long tail (the rump is
/// the back end of the strip), the head a big part of the length.
public struct MammalRig {
    /// Every pose by name ("walk", "rest").
    public var poses: [String: ChameleonMeshRig]
    /// The standing pose, used for walking and as the size reference.
    public var walk: ChameleonMeshRig
    /// Lying down (nil: the pet has only one pose and stays standing).
    public var rest: ChameleonMeshRig?

    public init?(poses: [String: ChameleonMeshRig]) {
        guard let walk = poses["walk"] ?? poses.values.first else { return nil }
        self.poses = poses
        self.walk = walk
        rest = poses["rest"]
    }

    /// Reads `<directory>/<pose>/mesh.json` (and its images) for each pose.
    public static func load(from directory: URL, poses names: [String], image: (URL) -> PetImage?) -> MammalRig? {
        var poses: [String: ChameleonMeshRig] = [:]
        for name in names {
            guard let rig = ChameleonMeshRig.load(from: directory.appendingPathComponent(name), image: image) else { return nil }
            poses[name] = rig
        }
        return MammalRig(poses: poses)
    }
}

extension ChameleonMeshRig {
    /// The snout tip (rows ahead of the strip's top are negative).
    var snoutRow: Double { strip.landmarks["snout"] ?? (landmark("neck") - 0.3 * (landmark("hip") - landmark("neck"))) }
    /// The back end of the body: the rump, or the tail tip.
    var rumpRow: Double { strip.landmarks["rump"] ?? landmark("tip") }
}

/// The body language of a mammal for one frame (set by the pet, drawn by
/// `MammalMeshPainter`). All amounts 0 … 1 unless said otherwise.
public struct MammalLook: Sendable, Equatable {
    /// Lying (the rest painting) at the front and at the back: lying down,
    /// the chest goes down first and the rump follows; getting up, the rump
    /// comes up first.
    public var restFront = 0.0
    public var restRear = 0.0
    /// The lying legs, each 0 (folded under the body) … 1 (out as painted).
    /// Order: front left, front right, back left, back right (`LegID`).
    public var legOut: [Double] = [1, 1, 1, 1]
    /// Sitting: the hindquarters tucked under (the back end drawn shorter).
    public var sit = 0.0
    /// Curled up asleep, -1 … 1 (the sign is the way round).
    public var curl = 0.0
    /// A shake-off, now (radians of twist; head and rump swing opposite ways).
    public var shake = 0.0
    /// Head tilted (puzzled), -1 … 1.
    public var headTilt = 0.0
    /// Where the breath is now, -1 (out) … 1 (in), and how deep it goes
    /// (fraction of the ribcage's width).
    public var breath = 0.0
    public var breathDepth = 0.03
    /// Each leg's swing, -1 (back) … 1 (forward), and lift, 0 … 1.
    public var legSwing: [Double] = [0, 0, 0, 0]
    public var legLift: [Double] = [0, 0, 0, 0]
    /// A full swing, front to back, as a fraction of the body length.
    public var stride = 0.07
    /// Up in a bouncy trot or a gallop (drawn a little bigger, the shadow further off).
    public var bounce = 0.0
    /// Play bow: front down (smaller), rump up (bigger).
    public var bow = 0.0
    /// A long stretch: the body a little longer, the head reaching forward.
    public var stretch = 0.0
    /// Head lowered (to the water bowl, sniffing).
    public var headDrop = 0.0
    /// Tongue out, 0 … 1 (lapping).
    public var tongue = 0.0
    /// Lying paws twitching (dreams), radians, per leg.
    public var twitch: [Double] = [0, 0, 0, 0]

    /// How far lying down he is overall (setting it lays the front and the back alike).
    public var rest: Double {
        get { (restFront + restRear) / 2 }
        set { restFront = newValue; restRear = newValue }
    }
    public init() {}
}

/// Where a mammal is: its body's centre line and where its head points.
public struct MammalPose: Sendable {
    /// Snout-to-rump length in points.
    public var length: Double
    /// The centre line from the snout (t = 0) to the rump (t = 1), smooth
    /// and fairly stiff (a dog's back bends a little, a lizard's a lot).
    public var centre: [(t: Double, point: Vec2)]
    /// Where the head faces (world direction, already limited by the neck).
    public var headDirection: Vec2
    public var look: MammalLook

    public init(length: Double, centre: [(t: Double, point: Vec2)], headDirection: Vec2, look: MammalLook) {
        self.length = length
        self.centre = centre
        self.headDirection = headDirection
        self.look = look
    }

    /// Point and left-hand normal at `t`; beyond the ends it carries straight on.
    public func frame(at t: Double) -> (point: Vec2, left: Vec2) {
        let c = centre
        guard c.count >= 2 else { return (c.first?.point ?? .zero, Vec2(0, 1)) }
        if t <= c[0].t {
            let fwd = (c[0].point - c[1].point).normalized()
            return (c[0].point + fwd * ((c[0].t - t) * length), fwd.perpendicular)
        }
        let n = c.count - 1
        if t >= c[n].t {
            let fwd = (c[n - 1].point - c[n].point).normalized()
            return (c[n].point - fwd * ((t - c[n].t) * length), fwd.perpendicular)
        }
        var lo = 0, hi = n
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if c[mid].t <= t { lo = mid } else { hi = mid }
        }
        let u = (t - c[lo].t) / max(c[hi].t - c[lo].t, 1e-9)
        let p0 = c[max(0, lo - 1)].point, p1 = c[lo].point, p2 = c[hi].point, p3 = c[min(n, hi + 1)].point
        let u2 = u * u, u3 = u2 * u
        let p = (p1 * 2 + (p2 - p0) * u + (p0 * 2 - p1 * 5 + p2 * 4 - p3) * u2 + (p1 * 3 - p0 - p2 * 3 + p3) * u3) * 0.5
        // Tangent of the same curve, so the cross-sections turn smoothly.
        let d = ((p2 - p0) + (p0 * 2 - p1 * 5 + p2 * 4 - p3) * (2 * u) + (p1 * 3 - p0 - p2 * 3 + p3) * (3 * u2)) * 0.5
        let fwd = (d * -1).normalized(or: (p1 - p2).normalized())
        return (p, fwd.perpendicular)
    }

    /// The middle of the body.
    public var middle: Vec2 { frame(at: 0.55).point }
}

/// Draws a painted mammal: each pose's strip bent along the centre line,
/// its head turned (within the neck's reach), its legs stepping under the
/// body.
///
/// Standing and lying are one body that changes shape: both paintings are
/// laid on the same outline (matched at the neck, shoulders, hips and rump,
/// the widths blended row by row), which morphs from the standing dog's to
/// the lying dog's — the chest first, then the rump — while the lying legs
/// unfold from under the body one after another. Only the fur's painting
/// fades from one picture to the other, on the same shape.
public struct MammalMeshPainter {
    public var rig: MammalRig
    /// Source rows between mesh cross-sections.
    public var rowStep = 10.0
    public var shadowOpacity = 0.2
    /// How far the painted head turns from the neck (radians).
    public var headTurnLimit = 0.85

    public init(rig: MammalRig) { self.rig = rig }

    /// World units per painting pixel, and the row ↔ t map of each pose:
    /// the standing painting fills the length snout to rump; every pose
    /// keeps the painting's scale and is lined up on the neck.
    struct Scale {
        let k: Double
        let tNeck: Double
        let L: Double
        func t(_ row: Double, in r: ChameleonMeshRig) -> Double { tNeck + (row - r.landmark("neck")) * k / L }
    }

    func scale(_ pose: MammalPose) -> Scale {
        let w = rig.walk
        let k = pose.length / max(w.rumpRow - w.snoutRow, 1) * (1 + 0.05 * pose.look.stretch)
        return Scale(k: k, tNeck: (w.landmark("neck") - w.snoutRow) * k / pose.length, L: pose.length)
    }

    /// A pose's rows on a common scale: 0 at the neck, 1 the shoulders,
    /// 2 the hips, 3 the rump (straight on beyond the ends).
    struct Marks {
        let rig: ChameleonMeshRig
        let rows: [Double]
        init(_ r: ChameleonMeshRig) {
            rig = r
            let n = r.landmark("neck"), s = r.landmark("shoulder"), h = r.landmark("hip"), p = r.rumpRow
            rows = [n, max(s, n + 1), max(h, s + 2), max(p, h + 3)]
        }
        func s(_ row: Double) -> Double {
            let i = row <= rows[1] ? 0 : (row <= rows[2] ? 1 : 2)
            return Double(i) + (row - rows[i]) / (rows[i + 1] - rows[i])
        }
        func row(_ s: Double) -> Double {
            let i = s < 1 ? 0 : (s < 2 ? 1 : 2)
            return rows[i] + (s - Double(i)) * (rows[i + 1] - rows[i])
        }
    }

    /// The shared outline: where a point of the body (`s`, see `Marks`) is
    /// along the centre line and how wide the body is there.
    struct Shape {
        let sc: Scale
        let walk: Marks
        let rest: Marks?
        let look: MammalLook
        /// How far lying the body is at `s`: the chest leads, the rump follows.
        func lying(_ s: Double) -> Double {
            rest == nil ? 0 : GMath.lerp(look.restFront, look.restRear, GMath.smoothstep(0.9, 2.4, s))
        }
        func t(_ s: Double) -> Double {
            var t = sc.t(walk.row(s), in: walk.rig)
            if let r = rest {
                let b = lying(s)
                if b > 0 { t = GMath.lerp(t, sc.t(r.row(s), in: r.rig), b) }
            }
            if look.sit > 0 {
                // Sitting: the hindquarters folded under, so from above the
                // back end is shorter.
                let ts = sc.t(walk.rows[1], in: walk.rig)
                if t > ts { t = ts + (t - ts) * (1 - 0.3 * look.sit) }
            }
            return t
        }
        func halfWidth(_ s: Double) -> Double {
            var w = walk.rig.width(atRow: walk.row(s))
            if let r = rest {
                let b = lying(s)
                if b > 0 { w = GMath.lerp(w, r.rig.width(atRow: r.row(s)), b) }
            }
            // Sitting, the haunches spread a little.
            return w * (1 + 0.08 * look.sit * GMath.smoothstep(1.5, 2.6, s))
        }
        /// Scales a pose's own half-width at `row` to the shared outline.
        func widthFactor(_ m: Marks, row: Double) -> Double {
            let own = max(m.rig.width(atRow: row), 4)
            return GMath.clamp(halfWidth(m.s(row)) / own, 0.5, 2)
        }
    }

    struct Layout {
        var meshes: [TexturedMesh] = []
        var snout: Vec2 = .zero
        var headForward = Vec2(0, 1)
        var hasSnout = false
    }

    func layout(_ pose: MammalPose) -> Layout {
        let look = pose.look, L = pose.length
        let sc = scale(pose)
        let walkMarks = Marks(rig.walk)
        let restMarks = rig.rest.map(Marks.init)
        let shape = Shape(sc: sc, walk: walkMarks, rest: restMarks, look: look)
        var out = Layout()
        // The lying painting's fur shows as the body settles; the shape is
        // shared, so this is a fade on one outline, not two dogs.
        let lying = restMarks == nil ? 0 : GMath.clamp(look.rest, 0, 1)
        let restFur = GMath.smoothstep(0.15, 0.85, lying)
        let curl = min(1, abs(look.curl))
        // A bouncy step is drawn a little bigger, from the middle of the body.
        let grow = 1 + 0.035 * look.bounce + 0.03 * look.sit
        let mid = pose.middle
        func lift(_ p: Vec2) -> Vec2 { grow == 1 ? p : mid + (p - mid) * grow }
        func world(_ m: Marks, row: Double, offset: Double) -> (point: Vec2, left: Vec2, fwd: Vec2) {
            let s = m.s(row)
            let (p, left) = pose.frame(at: shape.t(s))
            return (p - left * (offset * sc.k * shape.widthFactor(m, row: row)), left, left.rotated(by: -.pi / 2))
        }

        // Legs first (under the body): the standing paws, then the lying legs
        // (folded under the body until they slide out).
        var legs: [TexturedMesh] = []
        let w = rig.walk
        for id in [LegID.backLeft, .backRight, .frontLeft, .frontRight] {
            let gone = id.isFront ? look.restFront : look.restRear
            let alpha = (1 - GMath.smoothstep(0.1, 0.7, gone)) * (1 - GMath.smoothstep(0.1, 0.6, curl))
            guard alpha > 0.01, let m = standingPaw(w, id: id, look: look, L: L, sc: sc, extraSwing: id.isFront ? 0.6 * look.restFront : 0,
                                                    world: { world(walkMarks, row: $0, offset: $1) }, lift: lift) else { continue }
            var mesh = m
            mesh.opacity = alpha
            legs.append(mesh)
        }
        if let r = rig.rest, let rm = restMarks, lying > 0.001 {
            for id in [LegID.backLeft, .backRight, .frontLeft, .frontRight] {
                let out = GMath.clamp(look.legOut[id.rawValue], 0, 1)
                guard out > 0.01, var m = lyingLeg(r, id: id, out: out, twitch: look.twitch[id.rawValue], k: sc.k,
                                                    world: { world(rm, row: $0, offset: $1) }, lift: lift) else { continue }
                m.opacity = GMath.smoothstep(0, 0.3, out)
                legs.append(m)
            }
        }
        out.meshes += legs

        // Bodies on the shared outline.
        if restFur < 0.995 { out.meshes.append(strip(walkMarks, pose: pose, shape: shape, sc: sc, alpha: 1, lift: lift)) }
        if let rm = restMarks, restFur > 0.005 {
            out.meshes.append(strip(rm, pose: pose, shape: shape, sc: sc, alpha: restFur, lift: lift))
        }

        // Heads: both paintings' heads sit on the same neck.
        let limit = headTurnLimit + 0.6 * curl
        if restFur < 0.995 {
            head(walkMarks, alpha: 1, pose: pose, shape: shape, sc: sc, limit: limit, lift: lift, into: &out)
        }
        if let rm = restMarks, restFur > 0.005 {
            head(rm, alpha: restFur, pose: pose, shape: shape, sc: sc, limit: limit, lift: lift, into: &out)
        }
        return out
    }

    /// A standing paw: it slides forward and back under the body with the
    /// step, a little bigger while it is up. No hind paws in the painting
    /// (hidden under a standing dog): the front paw again, under the hip.
    private func standingPaw(_ r: ChameleonMeshRig, id: LegID, look: MammalLook, L: Double, sc: Scale, extraSwing: Double,
                             world: (Double, Double) -> (point: Vec2, left: Vec2, fwd: Vec2), lift: (Vec2) -> Vec2) -> TexturedMesh? {
        let names = ["front_left_leg", "front_right_leg", "back_left_leg", "back_right_leg"]
        var sprite = r.sprites[names[id.rawValue]], image = r.images[names[id.rawValue]]
        var anchor = sprite?.anchor
        if sprite == nil, !id.isFront {
            let front = names[id == .backLeft ? 0 : 1]
            sprite = r.sprites[front]; image = r.images[front]
            if let a = sprite?.anchor {
                let hip = r.landmark("hip"), shoulder = r.landmark("shoulder")
                let ratio = r.width(atRow: hip) / max(r.width(atRow: a.row), 1)
                anchor = .init(row: hip - 0.1 * (hip - shoulder), offset: a.offset * min(ratio, 1.3) * 0.92)
            }
        }
        guard let s = sprite, let img = image, let a = anchor else { return nil }
        let i = id.rawValue
        let at = world(a.row, a.offset)
        let swing = (look.legSwing[i] * 0.5 * look.stride + extraSwing * 0.08) * L
        let liftScale = 1 + 0.07 * look.legLift[i]
        let base = Affine2(x: -at.left * (sc.k * liftScale), y: -at.fwd * (sc.k * liftScale),
                           sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point + at.fwd * swing)
        let w = Double(img.width), h = Double(img.height)
        let uvs = [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]
        return TexturedMesh(image: img, positions: uvs.map { lift(base.apply($0)) }, uvs: uvs, triangles: [0, 1, 2, 0, 2, 3])
    }

    /// A lying leg, as painted when `out` is 1; folded in under the body
    /// (turned toward the belly and drawn in toward the shoulder or hip) as
    /// `out` goes to 0. Twitching about the elbow/knee in its sleep.
    private func lyingLeg(_ r: ChameleonMeshRig, id: LegID, out: Double, twitch: Double, k: Double,
                          world: (Double, Double) -> (point: Vec2, left: Vec2, fwd: Vec2), lift: (Vec2) -> Vec2) -> TexturedMesh? {
        let names = ["front_left_leg", "front_right_leg", "back_left_leg", "back_right_leg"]
        guard let s = r.sprites[names[id.rawValue]], let img = r.images[names[id.rawValue]],
              let bones = s.bones, bones.count == 3, let mesh = s.mesh else { return nil }
        let at = world(s.anchor.row, s.anchor.offset)
        let base = Affine2(x: -at.left * k, y: -at.fwd * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point)
        let j0 = Vec2(bones[0][0], bones[0][1]), j1 = Vec2(bones[1][0], bones[1][1]), foot = Vec2(bones[2][0], bones[2][1])
        // Painting coordinates: y down, the head up. Folded, a front leg
        // points back under the chest, a hind leg forward under the belly.
        let inward = s.anchor.offset < 0 ? 1.0 : -1.0
        let tucked = Vec2(inward * 0.8, id.isFront ? 0.6 : -0.6)
        let fold = (1 - out) * 0.85 * (foot - j0).signedAngle(to: tucked)
        let shrink = 0.45 + 0.55 * out
        let d1 = 0.25 * twitch, d2 = twitch
        let j1Moved = j0 + (j1 - j0).rotated(by: d1)
        let positions = zip(mesh.vertices, mesh.lowerWeights).map { v, wt -> Vec2 in
            let x = Vec2(v[0], v[1])
            let upper = j0 + (x - j0).rotated(by: d1)
            let lower = j1Moved + (x - j1).rotated(by: d1 + d2)
            let p = Vec2.lerp(upper, lower, wt)
            let folded = j0 + (p - j0).rotated(by: fold) * shrink
            return lift(base.apply(folded))
        }
        return TexturedMesh(image: img, positions: positions, uvs: mesh.vertices.map { Vec2($0[0], $0[1]) }, triangles: mesh.triangles)
    }

    /// A pose's body strip laid on the shared outline. Breathing swells the
    /// ribcage; a play bow makes the lowered front smaller and the raised
    /// rump bigger.
    private func strip(_ m: Marks, pose: MammalPose, shape: Shape, sc: Scale, alpha: Double, lift: (Vec2) -> Vec2) -> TexturedMesh {
        let r = m.rig, look = pose.look
        let ribS = 1.5
        let hw = r.strip.halfWidth
        let last = Double(r.strip.rows - 1)
        var rows = Array(stride(from: 0.0, to: last, by: rowStep))
        rows.append(last)
        var positions: [Vec2] = [], uvs: [Vec2] = [], tris: [Int] = []
        for (n, row) in rows.enumerated() {
            let s = m.s(row)
            let (p, left) = pose.frame(at: shape.t(s))
            let rib = exp(-pow((s - ribS) / 0.55, 2))
            let front = 1 - GMath.smoothstep(0, ribS, s)
            let back = GMath.smoothstep(ribS, 2, s)
            let ws = (1 + look.breath * look.breathDepth * rib) * (1 - 0.08 * look.bow * front + 0.06 * look.bow * back)
                * shape.widthFactor(m, row: row)
            let w = min(hw, r.width(atRow: row) + 10)
            for u in [-w, -w / 2, 0, w / 2, w] {
                positions.append(lift(p - left * (u * sc.k * ws)))
                uvs.append(Vec2(hw + u, row))
            }
            if n > 0 {
                let a = (n - 1) * 5, b = n * 5
                for j in 0..<4 { tris += [a + j, a + j + 1, b + j + 1, a + j, b + j + 1, b + j] }
            }
        }
        var body = TexturedMesh(image: r.body, positions: positions, uvs: uvs, triangles: tris)
        body.opacity = alpha
        return body
    }

    /// The head: rigid, turned toward where the head faces (within the
    /// neck's reach), lowered for a drink or a bow, tilted when puzzled.
    private func head(_ m: Marks, alpha: Double, pose: MammalPose, shape: Shape, sc: Scale, limit: Double,
                      lift: (Vec2) -> Vec2, into out: inout Layout) {
        let r = m.rig, look = pose.look, L = pose.length, k = sc.k
        guard let s = r.sprites["head"], let img = r.images["head"] else { return }
        let (p, left0) = pose.frame(at: shape.t(m.s(s.anchor.row)))
        let fwd0 = left0.rotated(by: -.pi / 2)
        let turn = GMath.clamp(fwd0.signedAngle(to: pose.headDirection.normalized(or: fwd0)), -limit, limit) + 0.12 * look.headTilt
        let f = fwd0.rotated(by: turn), left = f.perpendicular
        let hs = k * (1 - 0.06 * look.headDrop - 0.07 * look.bow + 0.04 * look.sit)
        let reach = f * ((0.035 * look.headDrop + 0.03 * look.stretch) * L)
        let a = Affine2(x: -left * (hs * (1 - 0.08 * abs(look.headTilt))), y: -f * hs, sending: Vec2(s.pivot[0], s.pivot[1]),
                        to: p + reach)
        let w = Double(img.width), h = Double(img.height)
        let uv = [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]
        var mesh = TexturedMesh(image: img, positions: uv.map { lift(a.apply($0)) }, uvs: uv, triangles: [0, 1, 2, 0, 2, 3])
        mesh.opacity = alpha
        out.meshes.append(mesh)
        if alpha >= 0.5 || !out.hasSnout {
            out.hasSnout = true
            if let sn = s.snout { out.snout = lift(a.apply(Vec2(sn[0], sn[1]))) }
            out.headForward = f
        }
    }

    public func paint(_ pose: MammalPose, on canvas: GeckoCanvas) {
        let lay = layout(pose)
        let L = pose.length, look = pose.look
        // Lying or curled up, the body is on the floor: a tighter shadow.
        let low = max(look.rest, min(1, abs(look.curl)))
        let shadow = PetPaint.shadowOffset(L) * (1 + 2.5 * look.bounce + 0.8 * look.bow + 0.3 * look.sit) * (1 - 0.4 * low)
        canvas.drawMeshes(lay.meshes, shadow: (shadow, RGBA(0, 0, 0, shadowOpacity)))
        if look.tongue > 0.02 {
            // Lapping: the tongue curls out under the snout and back.
            let tip = lay.snout + lay.headForward * (0.035 * L * look.tongue)
            canvas.fill(.ellipse(center: Vec2.lerp(lay.snout, tip, 0.6), rx: 0.022 * L, ry: 0.016 * L * (0.6 + 0.4 * look.tongue),
                                 angle: lay.headForward.angle + .pi / 2), color: tongueColour)
        }
    }

    public var tongueColour = RGBA(0.93, 0.47, 0.55)

    /// Everything that gets drawn, for the layer bounds.
    public func bounds(_ pose: MammalPose) -> Rect {
        let lay = layout(pose)
        let pts = lay.meshes.flatMap(\.positions) + [lay.snout]
        let L = pose.length
        let b = Rect.bounding(pts) ?? Rect(x: pose.middle.x - L, y: pose.middle.y - L, width: 2 * L, height: 2 * L)
        let pad = 0.08 * L + 3  // shadow (further off in a bounce) and the tongue
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }

    /// Where the snout is in this pose (lapping, carrying a toy).
    public func snout(_ pose: MammalPose) -> Vec2 { layout(pose).snout }
}
