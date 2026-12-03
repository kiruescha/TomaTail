import Foundation

/// The painted chameleon, cut for mesh deformation (made by
/// Art/ChameleonRig/make_mesh_rig.py from Kirill's painting):
///
/// - `body`: body and tail unrolled into one straight strip. Row = distance
///   along the spine (neck at the top, tail tip at the bottom), column =
///   sideways offset. It is bent along the simulated spine every frame, so the
///   stripes and the dorsal ridge curve with the body and the tail rolls up.
/// - `head` and four legs: rigid sprites hung on the strip.
public struct ChameleonMeshRig {
    public struct Strip: Decodable {
        public var rows: Int
        public var halfWidth: Double
        /// Half-width of the painted body every `widthStep` rows (source px).
        public var widths: [Double]
        public var widthStep: Int
        public var landmarks: [String: Double]
    }

    public struct Sprite: Decodable {
        public var file: String
        public var anchor: Anchor
        /// Where it hangs, in the sprite's own pixels.
        public var pivot: [Double]
        /// Legs: the middle of the foot. Head: the tip of the snout.
        public var foot: [Double]?
        public var snout: [Double]?
        public struct Anchor: Decodable { public var row: Double; public var offset: Double }
    }

    struct File: Decodable {
        var strip: Strip
        var sprites: [String: Sprite]
    }

    public var strip: Strip
    public var sprites: [String: Sprite]
    public var body: PetImage
    public var images: [String: PetImage]

    /// Reads `mesh.json` and the images next to it. `image` decodes one file
    /// (the canvas backend's loader, e.g. `PetImageLoader.load`).
    public static func load(from directory: URL, image: (URL) -> PetImage?) -> ChameleonMeshRig? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("mesh.json")),
              let file = try? JSONDecoder().decode(File.self, from: data),
              let body = image(directory.appendingPathComponent("body.png")) else { return nil }
        var images: [String: PetImage] = [:]
        for (name, s) in file.sprites {
            guard let img = image(directory.appendingPathComponent(s.file)) else { return nil }
            images[name] = img
        }
        return ChameleonMeshRig(strip: file.strip, sprites: file.sprites, body: body, images: images)
    }

    func landmark(_ name: String) -> Double { strip.landmarks[name] ?? 0 }

    /// Painted half-width at `row` (source px).
    func width(atRow row: Double) -> Double {
        let f = row / Double(strip.widthStep)
        let i = Int(f.rounded(.down))
        guard i >= 0 else { return strip.widths.first ?? strip.halfWidth }
        guard i + 1 < strip.widths.count else { return strip.widths.last ?? strip.halfWidth }
        return GMath.lerp(strip.widths[i], strip.widths[i + 1], f - Double(i))
    }
}

/// Draws the chameleon from the painted rig, deformed by the same pose the
/// vector painter uses (spine, tail curl, rocking, legs, head turn).
public struct ChameleonMeshPainter {
    public var rig: ChameleonMeshRig
    /// Source rows between mesh cross-sections (each has two cells across).
    public var rowStep = 12.0
    public var shadowOpacity = 0.2
    public var tongue = RGBA(0.90, 0.50, 0.56)
    public var tongueTip = RGBA(0.80, 0.38, 0.46)

    public init(rig: ChameleonMeshRig) { self.rig = rig }

    /// The pose's body as a function of t, from the vector painter's shape
    /// (which already rolls the tail and rocks the body).
    struct Frame {
        let samples: [ChameleonPainter.Sample]
        func at(_ t: Double) -> (point: Vec2, left: Vec2) {
            var lo = 0, hi = samples.count - 1
            if t <= samples[lo].t { return (samples[lo].point, samples[lo].normal) }
            if t >= samples[hi].t { return (samples[hi].point, samples[hi].normal) }
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if samples[mid].t <= t { lo = mid } else { hi = mid }
            }
            let a = samples[lo], b = samples[hi]
            let u = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
            // Catmull-Rom through the neighbours, so the coarse trunk samples
            // still give a smooth curve.
            let p0 = samples[max(0, lo - 1)].point, p3 = samples[min(samples.count - 1, hi + 1)].point
            let p1 = a.point, p2 = b.point
            let u2 = u * u, u3 = u2 * u
            let p = (p1 * 2 + (p2 - p0) * u + (p0 * 2 - p1 * 5 + p2 * 4 - p3) * u2 + (p1 * 3 - p0 - p2 * 3 + p3) * u3) * 0.5
            return (p, Vec2.lerp(a.normal, b.normal, u).normalized(or: a.normal))
        }
    }

    /// Everything about one frame's drawing.
    struct Layout {
        var k: Double  // world units per source pixel
        var vertices: [[Vec2]] = []  // [row][column] world
        var uvs: [[Vec2]] = []
        var head: Affine2?
        var snout: Vec2 = .zero
        var legs: [(String, Affine2)] = []
    }

    // Row ↔ t: the trunk keeps the painting's proportions (shoulder and hip
    // land on the simulation's), the tail stretches to the tail tip.
    func t(ofRow row: Double) -> Double {
        let shoulder = rig.landmark("shoulder"), hip = rig.landmark("hip")
        let tailBase = rig.landmark("tailBase"), tip = rig.landmark("tip")
        let rowsPerL = (hip - shoulder) / (BodyPlan.hipT - BodyPlan.shoulderT)
        if row <= tailBase { return BodyPlan.hipT + (row - hip) / rowsPerL }
        let t0 = BodyPlan.hipT + (tailBase - hip) / rowsPerL
        return t0 + (row - tailBase) / (tip - tailBase) * (1 - t0)
    }

    func layout(_ pose: GeckoPose, look: ChameleonLook) -> Layout? {
        let shape = ChameleonPainter.Shape(pose: pose, look: look)
        guard shape.samples.count > 3 else { return nil }
        let frame = Frame(samples: shape.samples)
        let L = pose.length
        let rowsPerL = (rig.landmark("hip") - rig.landmark("shoulder")) / (BodyPlan.hipT - BodyPlan.shoulderT)
        let k = L / rowsPerL
        var out = Layout(k: k)
        let hw = rig.strip.halfWidth
        let margin = 10.0

        // Strip cross-sections.
        let last = Double(rig.strip.rows - 1)
        var rows = Array(stride(from: 0.0, to: last, by: rowStep))
        rows.append(last)
        for row in rows {
            let (p, left) = frame.at(t(ofRow: row))
            let w = min(hw, rig.width(atRow: row) + margin)
            let cols = [-w, 0, w]
            out.vertices.append(cols.map { u in p - left * (u * k) })
            out.uvs.append(cols.map { u in Vec2(hw + u, row) })
        }

        func world(row: Double, offset: Double) -> (point: Vec2, left: Vec2, fwd: Vec2) {
            let (p, left) = frame.at(t(ofRow: row))
            return (p - left * (offset * k), left, left.rotated(by: -.pi / 2))
        }

        // Head: rigid, at the neck, facing where the head faces.
        if let s = rig.sprites["head"] {
            let neck = world(row: s.anchor.row, offset: s.anchor.offset)
            // A painted head can't look back over its own body: limit the turn.
            let turn = GMath.clamp(neck.fwd.signedAngle(to: pose.heading.normalized(or: neck.fwd)), -0.6, 0.6)
            let f = neck.fwd.rotated(by: turn), left = f.perpendicular
            let m = Affine2(x: -left * k, y: -f * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: neck.point)
            out.head = m
            if let sn = s.snout { out.snout = m.apply(Vec2(sn[0], sn[1])) }
        }

        // Legs: rigid, swinging and stretching the way the simulated legs do.
        let names: [LegID: String] = [.frontLeft: "front_left_leg", .frontRight: "front_right_leg",
                                      .backLeft: "back_left_leg", .backRight: "back_right_leg"]
        for leg in shape.legs {
            guard let name = names[leg.id], let s = rig.sprites[name], let foot = s.foot else { continue }
            let at = world(row: s.anchor.row, offset: s.anchor.offset)
            let base = Affine2(x: -at.left * k, y: -at.fwd * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point)
            // Swing: how far the simulated leg turned from its rest direction.
            let restAngle = (leg.id.isFront ? 0.95 : 2.25) * leg.id.side
            let rest = at.fwd.rotated(by: restAngle)
            let v = leg.foot - leg.attach
            let swing = GMath.clamp(rest.signedAngle(to: v), -1.1, 1.1)
            let stretch = GMath.clamp(v.length / (BodyPlan.limbReach * L), 0.8, 1.2)
            // Painted pivot→foot direction in the world, before the swing.
            let axis = (base.apply(Vec2(foot[0], foot[1])) - at.point).normalized()
            let lift = 1 + 0.08 * leg.lift
            func shape(_ e: Vec2) -> Vec2 {
                // stretch along the leg, a little bigger when lifted, then swing
                let along = axis * (e.dot(axis) * (stretch - 1))
                return ((e + along) * lift).rotated(by: swing)
            }
            let ex = shape(Vec2(base.a, base.b)), ey = shape(Vec2(base.c, base.d))
            out.legs.append((name, Affine2(x: ex, y: ey, sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point)))
        }
        // Back legs under the front ones.
        out.legs.sort { ($0.0.hasPrefix("back") ? 0 : 1) < ($1.0.hasPrefix("back") ? 0 : 1) }
        return out
    }

    public func paint(_ pose: GeckoPose, look: ChameleonLook, on canvas: GeckoCanvas) {
        guard let lay = layout(pose, look: look) else { return }
        let L = pose.length
        if let target = look.tongueTip, look.tongueOut > 0.01 {
            let root = lay.snout - pose.heading * (0.05 * L)
            let tip = Vec2.lerp(root, target, look.tongueOut)
            canvas.stroke(.polyline([root, tip]), color: tongue, width: 0.022 * L)
            canvas.fill(.circle(tip, 0.026 * L), color: tongueTip)
        }
        if let f = look.fly { drawFly(at: f, age: look.flyAge, L: L, on: canvas) }
        canvas.shadowed(offset: PetPaint.shadowOffset(L), blur: 0.025 * L, color: RGBA(0, 0, 0, shadowOpacity)) {
            for (name, m) in lay.legs {
                if let img = rig.images[name] { canvas.draw(img, transform: m, clip: nil) }
            }
            drawStrip(lay, on: canvas)
            if let m = lay.head, let img = rig.images["head"] { canvas.draw(img, transform: m, clip: nil) }
        }
    }

    private func drawStrip(_ lay: Layout, on canvas: GeckoCanvas) {
        let v = lay.vertices, uv = lay.uvs
        for i in 0..<(v.count - 1) {
            for j in 0..<(v[i].count - 1) {
                let a = (v[i][j], uv[i][j]), b = (v[i][j + 1], uv[i][j + 1])
                let c = (v[i + 1][j + 1], uv[i + 1][j + 1]), d = (v[i + 1][j], uv[i + 1][j])
                for tri in [(a, b, c), (a, c, d)] {
                    guard let m = Affine2.mapping((tri.0.1, tri.1.1, tri.2.1), to: (tri.0.0, tri.1.0, tri.2.0)) else { continue }
                    canvas.draw(rig.body, transform: m, clip: [tri.0.0, tri.1.0, tri.2.0])
                }
            }
        }
    }

    private func drawFly(at p: Vec2, age: Double, L: Double, on canvas: GeckoCanvas) {
        let beat = 0.5 + 0.5 * sin(age * 2 * .pi * 18)
        canvas.fill(.circle(p + PetPaint.shadowOffset(L) * 0.6, 0.016 * L), color: RGBA(0, 0, 0, 0.16))
        for side in [-1.0, 1.0] {
            let dir = Vec2.fromAngle(.pi / 2 + side * (0.5 + 0.5 * beat))
            canvas.fill(.ellipse(center: p + dir * (0.017 * L), rx: 0.02 * L, ry: 0.011 * L, angle: dir.angle),
                        color: RGBA(1, 1, 1, 0.75))
        }
        canvas.fill(.circle(p, 0.014 * L), color: RGBA(0.16, 0.16, 0.18))
    }

    /// Everything that gets drawn, for the layer bounds.
    public func bounds(_ pose: GeckoPose, look: ChameleonLook) -> Rect {
        guard let lay = layout(pose, look: look) else { return pose.bounds }
        var pts = lay.vertices.flatMap { $0 }
        func corners(_ m: Affine2, _ img: PetImage?) {
            guard let img else { return }
            let w = Double(img.width), h = Double(img.height)
            pts += [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)].map(m.apply)
        }
        if let m = lay.head { corners(m, rig.images["head"]) }
        for (name, m) in lay.legs { corners(m, rig.images[name]) }
        let L = pose.length
        if let f = look.fly { let r = 0.06 * L; pts += [f + Vec2(r, r), f - Vec2(r, r)] }
        if let tip = look.tongueTip, look.tongueOut > 0 { let r = 0.04 * L; pts += [tip + Vec2(r, r), tip - Vec2(r, r)] }
        let b = Rect.bounding(pts) ?? pose.bounds
        let pad = 0.06 * L + 3  // shadow
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }
}
