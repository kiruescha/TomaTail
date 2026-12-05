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
    /// 0 standing (the walk painting) … 1 lying (the rest painting).
    public var rest = 0.0
    /// Where the breath is now, -1 (out) … 1 (in), and how deep it goes
    /// (fraction of the ribcage's width).
    public var breath = 0.0
    public var breathDepth = 0.03
    /// Each leg's swing, -1 (back) … 1 (forward), and lift, 0 … 1.
    /// Order: front left, front right, back left, back right (`LegID`).
    public var legSwing: [Double] = [0, 0, 0, 0]
    public var legLift: [Double] = [0, 0, 0, 0]
    /// A full swing, front to back, as a fraction of the body length.
    public var stride = 0.07
    /// Up in a bouncy trot (drawn a little bigger, the shadow further off).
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
/// body; standing and lying blended with a crossfade while the body widens
/// and settles (and the other way round when it gets up).
public struct MammalMeshPainter {
    public var rig: MammalRig
    /// Source rows between mesh cross-sections.
    public var rowStep = 10.0
    public var shadowOpacity = 0.2
    /// How far the painted head turns from the neck (radians).
    public var headTurnLimit = 0.85
    public var tongueColour = RGBA(0.93, 0.47, 0.55)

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

    struct Layout {
        var meshes: [TexturedMesh] = []
        var snout: Vec2 = .zero
        var headForward = Vec2(0, 1)
    }

    func layout(_ pose: MammalPose) -> Layout {
        let look = pose.look
        let sc = scale(pose)
        var out = Layout()
        let restU = rig.rest == nil ? 0 : GMath.clamp(look.rest, 0, 1)
        // Crossfade: the outgoing pose stays solid while the incoming one
        // fades in on top, then fades out (no see-through moment).
        let walkAlpha = GMath.clamp(2 * (1 - restU), 0, 1)
        let restAlpha = GMath.clamp(2 * restU, 0, 1)
        // A bouncy step is drawn a little bigger, from the middle of the body.
        let grow = 1 + 0.035 * look.bounce
        let mid = pose.middle
        func lift(_ p: Vec2) -> Vec2 { grow == 1 ? p : mid + (p - mid) * grow }

        if walkAlpha > 0 {
            // Standing, the body widens a little as it lies down.
            append(rig.walk, pose: pose, sc: sc, widen: 1 + 0.06 * restU, lying: false, alpha: walkAlpha,
                   lift: lift, into: &out)
        }
        if let rest = rig.rest, restAlpha > 0 {
            append(rest, pose: pose, sc: sc, widen: 0.94 + 0.06 * restU, lying: true, alpha: restAlpha,
                   lift: lift, into: &out)
        }
        return out
    }

    private func append(_ r: ChameleonMeshRig, pose: MammalPose, sc: Scale, widen: Double, lying: Bool, alpha: Double,
                        lift: (Vec2) -> Vec2, into out: inout Layout) {
        let look = pose.look, L = pose.length, k = sc.k
        let neck = r.landmark("neck"), shoulder = r.landmark("shoulder"), hip = r.landmark("hip")
        func world(row: Double, offset: Double) -> (point: Vec2, left: Vec2, fwd: Vec2) {
            let (p, left) = pose.frame(at: sc.t(row, in: r))
            return (p - left * (offset * k), left, left.rotated(by: -.pi / 2))
        }
        // How wide each row is drawn: breathing swells the ribcage; a play
        // bow makes the lowered front smaller and the raised rump bigger.
        let ribs = (shoulder + hip) / 2, ribSpan = max(hip - shoulder, 1)
        func widthScale(_ row: Double) -> Double {
            let rib = exp(-pow((row - ribs) / (0.55 * ribSpan), 2))
            let front = 1 - GMath.smoothstep(neck, ribs, row)
            let back = GMath.smoothstep(ribs, hip, row)
            return widen * (1 + look.breath * look.breathDepth * rib) * (1 - 0.08 * look.bow * front + 0.06 * look.bow * back)
        }
        var meshes: [TexturedMesh] = []

        // Legs first (under the body). Back legs before front legs.
        let names: [(LegID, String)] = [(.backLeft, "back_left_leg"), (.backRight, "back_right_leg"),
                                        (.frontLeft, "front_left_leg"), (.frontRight, "front_right_leg")]
        for (id, name) in names {
            var sprite = r.sprites[name], image = r.images[name]
            var anchor = sprite?.anchor
            if sprite == nil, !lying, !id.isFront {
                // No hind paws in the painting (hidden under a standing dog):
                // the front paw again, under the hip, peeking out as it steps.
                let front = id == .backLeft ? "front_left_leg" : "front_right_leg"
                sprite = r.sprites[front]; image = r.images[front]
                if let a = sprite?.anchor {
                    let ratio = r.width(atRow: hip) / max(r.width(atRow: a.row), 1)
                    anchor = .init(row: hip - 0.1 * (hip - shoulder), offset: a.offset * min(ratio, 1.3) * 0.92)
                }
            }
            guard let s = sprite, let img = image, let a = anchor else { continue }
            let i = id.rawValue
            let at = world(row: a.row, offset: a.offset * widen)
            if lying {
                // As painted, the lower leg twitching about the elbow/knee (dreams).
                guard let bones = s.bones, bones.count == 3, let mesh = s.mesh else { continue }
                let base = Affine2(x: -at.left * k, y: -at.fwd * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point)
                let j0 = base.apply(Vec2(bones[0][0], bones[0][1]))
                let j1 = base.apply(Vec2(bones[1][0], bones[1][1]))
                let tw = look.twitch[i]
                let d1 = 0.25 * tw, d2 = tw
                let j1Moved = j0 + (j1 - j0).rotated(by: d1)
                let positions = zip(mesh.vertices, mesh.lowerWeights).map { v, w -> Vec2 in
                    let x = base.apply(Vec2(v[0], v[1]))
                    let upper = j0 + (x - j0).rotated(by: d1)
                    let lower = j1Moved + (x - j1).rotated(by: d1 + d2)
                    return lift(Vec2.lerp(upper, lower, w))
                }
                var m = TexturedMesh(image: img, positions: positions, uvs: mesh.vertices.map { Vec2($0[0], $0[1]) },
                                     triangles: mesh.triangles)
                m.opacity = alpha
                meshes.append(m)
            } else {
                // Standing: the paw slides forward and back under the body
                // with the step, a little bigger while it is up.
                let swing = look.legSwing[i] * 0.5 * look.stride * L
                let liftScale = 1 + 0.07 * look.legLift[i]
                let origin = at.point + at.fwd * swing
                let base = Affine2(x: -at.left * (k * liftScale), y: -at.fwd * (k * liftScale),
                                   sending: Vec2(s.pivot[0], s.pivot[1]), to: origin)
                let w = Double(img.width), h = Double(img.height)
                let uvs = [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]
                var m = TexturedMesh(image: img, positions: uvs.map { lift(base.apply($0)) }, uvs: uvs, triangles: [0, 1, 2, 0, 2, 3])
                m.opacity = alpha
                meshes.append(m)
            }
        }

        // Body strip.
        let hw = r.strip.halfWidth
        let last = Double(r.strip.rows - 1)
        var rows = Array(stride(from: 0.0, to: last, by: rowStep))
        rows.append(last)
        var positions: [Vec2] = [], uvs: [Vec2] = [], tris: [Int] = []
        for (n, row) in rows.enumerated() {
            let (p, left) = pose.frame(at: sc.t(row, in: r))
            let ws = widthScale(row)
            let w = min(hw, r.width(atRow: row) + 10)
            for u in [-w, -w / 2, 0, w / 2, w] {
                positions.append(lift(p - left * (u * k * ws)))
                uvs.append(Vec2(hw + u, row))
            }
            if n > 0 {
                let a = (n - 1) * 5, b = n * 5
                for j in 0..<4 { tris += [a + j, a + j + 1, b + j + 1, a + j, b + j + 1, b + j] }
            }
        }
        var body = TexturedMesh(image: r.body, positions: positions, uvs: uvs, triangles: tris)
        body.opacity = alpha
        meshes.append(body)

        // Head: rigid, turned toward where the head faces (within the neck's
        // reach), lowered for a drink or a bow.
        if let s = r.sprites["head"], let img = r.images["head"] {
            let nk = world(row: s.anchor.row, offset: s.anchor.offset)
            let turn = GMath.clamp(nk.fwd.signedAngle(to: pose.headDirection.normalized(or: nk.fwd)), -headTurnLimit, headTurnLimit)
            let f = nk.fwd.rotated(by: turn), left = f.perpendicular
            let hs = k * (1 - 0.06 * look.headDrop - 0.07 * look.bow) * widen.squareRoot()
            let reach = f * ((0.035 * look.headDrop + 0.03 * look.stretch) * L)
            let m = Affine2(x: -left * hs, y: -f * hs, sending: Vec2(s.pivot[0], s.pivot[1]), to: nk.point + reach)
            let w = Double(img.width), h = Double(img.height)
            let uv = [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)]
            var head = TexturedMesh(image: img, positions: uv.map { lift(m.apply($0)) }, uvs: uv, triangles: [0, 1, 2, 0, 2, 3])
            head.opacity = alpha
            meshes.append(head)
            if !lying || alpha >= 1 || out.meshes.isEmpty {
                if let sn = s.snout { out.snout = lift(m.apply(Vec2(sn[0], sn[1]))) }
                out.headForward = f
            }
        }
        out.meshes += meshes
    }

    public func paint(_ pose: MammalPose, on canvas: GeckoCanvas) {
        let lay = layout(pose)
        let L = pose.length
        let shadow = PetPaint.shadowOffset(L) * (1 + 2.5 * pose.look.bounce + 0.8 * pose.look.bow)
        canvas.drawMeshes(lay.meshes, shadow: (shadow, RGBA(0, 0, 0, shadowOpacity)))
        if pose.look.tongue > 0.02 {
            // Lapping: the tongue curls out under the snout and back.
            let tip = lay.snout + lay.headForward * (0.035 * L * pose.look.tongue)
            canvas.fill(.ellipse(center: Vec2.lerp(lay.snout, tip, 0.6), rx: 0.022 * L, ry: 0.016 * L * (0.6 + 0.4 * pose.look.tongue),
                                 angle: lay.headForward.angle + .pi / 2), color: tongueColour)
        }
    }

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
