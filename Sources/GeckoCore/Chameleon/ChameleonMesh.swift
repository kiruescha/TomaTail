import Foundation

/// The painted chameleon, cut for mesh deformation (made by
/// Art/ChameleonRig/make_mesh_rig.py from Kirill's painting):
///
/// - `body`: body and tail unrolled into one straight strip. Row = distance
///   along the spine (neck at the top, tail tip at the bottom), column =
///   sideways offset. It is bent along the simulated spine every frame, so the
///   stripes and the dorsal ridge curve with the body and the tail rolls up.
/// - `head`: a rigid sprite at the neck.
/// - four legs: small meshes with two bones each (upper arm/thigh and
///   forearm/shin), so they bend at the elbow and knee like the simulated legs.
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
        /// Legs: shoulder/hip → elbow/knee → hand/foot, in the sprite's pixels.
        public var bones: [[Double]]?
        /// Legs: a grid over the painted pixels, each vertex weighted toward
        /// the lower bone (0 upper … 1 lower) so the elbow bends smoothly.
        public var mesh: LegMesh?
        public struct LegMesh: Decodable {
            public var vertices: [[Double]]
            public var lowerWeights: [Double]
            public var triangles: [Int]
        }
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

/// Draws a painted pet from its rig, deformed by the same pose the chameleon's
/// vector painter uses (spine, tail curl, rocking, legs, head turn). The gecko
/// uses it too, with a plain `ChameleonLook()` (no curl, rocking or tongue).
public struct ChameleonMeshPainter {
    public var rig: ChameleonMeshRig
    /// Source rows between mesh cross-sections (each has two cells across).
    public var rowStep = 12.0
    public var shadowOpacity = 0.2
    public var tongue = RGBA(0.90, 0.50, 0.56)
    public var tongueTip = RGBA(0.80, 0.38, 0.46)
    /// Follows the look's colour change (the chameleon); off, the painting
    /// keeps its own colours (the gecko).
    public var changesColour = true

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
        var meshes: [TexturedMesh] = []  // back to front
        var snout: Vec2 = .zero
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

        // Colour: the painting turns from the colours it had to the ones it
        // wants, head first, in a soft band that runs down to the tail tip.
        let base = ChameleonPalette.base.body
        let recolour = (old: ColourMatrix.shifting(from: base, to: look.previous.body),
                        new: ColourMatrix.shifting(from: base, to: look.palette.body))
        let front = look.waveFront
        func blend(_ t: Double) -> Double { 1 - GMath.smoothstep(front - 0.045, front + 0.045, t) }
        func coloured(_ m: TexturedMesh, t: [Double]) -> TexturedMesh {
            var m = m
            if changesColour, recolour.old != .identity || recolour.new != .identity {
                m.recolour = recolour
                m.blend = t.map(blend)
            }
            return m
        }

        func world(row: Double, offset: Double) -> (point: Vec2, left: Vec2, fwd: Vec2) {
            let (p, left) = frame.at(t(ofRow: row))
            return (p - left * (offset * k), left, left.rotated(by: -.pi / 2))
        }

        // Legs: two bones each, turned the way the simulated leg's bones turn
        // away from their rest pose. Back legs first (they go under).
        let names: [LegID: String] = [.frontLeft: "front_left_leg", .frontRight: "front_right_leg",
                                      .backLeft: "back_left_leg", .backRight: "back_right_leg"]
        for leg in shape.legs.sorted(by: { ($0.id.isFront ? 1 : 0) < ($1.id.isFront ? 1 : 0) }) {
            guard let name = names[leg.id], let s = rig.sprites[name], let img = rig.images[name],
                  let bones = s.bones, bones.count == 3, let mesh = s.mesh else { continue }
            let at = world(row: s.anchor.row, offset: s.anchor.offset)
            let base = Affine2(x: -at.left * k, y: -at.fwd * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: at.point)
            let j0 = base.apply(Vec2(bones[0][0], bones[0][1]))
            let j1 = base.apply(Vec2(bones[1][0], bones[1][1]))
            let j2 = base.apply(Vec2(bones[2][0], bones[2][1]))
            // Two-bone IK with the painted bone lengths, from the painted
            // shoulder/hip to the simulated foot: planted feet stay put on the
            // desktop while the body walks over them (no sliding), and the
            // elbow/knee bends to the same side as in the painting.
            let upperLen = (j1 - j0).length, lowerLen = (j2 - j1).length
            // The foot goes where the painting has it, moved by however far
            // the simulated foot is from its own resting spot: at rest the leg
            // is exactly as painted, and a planted foot stays put in the world.
            let restAngle = (leg.id.isFront ? 0.95 : 2.25) * leg.id.side
            let simRestFoot = leg.attach + at.fwd.rotated(by: restAngle) * (BodyPlan.limbReach * L)
            let target = j2 + (leg.foot - simRestFoot)
            let dist = (target - j0).length
            let st = GMath.clamp(dist / (0.97 * (upperLen + lowerLen)), 1, 1.15) * (1 + 0.06 * leg.lift)
            let side: Double = (j2 - j0).cross(j1 - j0) >= 0 ? 1 : -1
            let hint = (target - j0).normalized(or: j2 - j0).perpendicular * side
            let j1Posed = LimbIK.joint(root: j0, end: target, upper: upperLen * st, lower: lowerLen * st, bendHint: hint)
            let j2Posed = j1Posed + (target - j1Posed).normalized(or: j2 - j1) * (lowerLen * st)
            let d1 = (j1 - j0).signedAngle(to: j1Posed - j0)
            let d2 = (j2 - j1).signedAngle(to: j2Posed - j1Posed)
            let positions = zip(mesh.vertices, mesh.lowerWeights).map { v, w -> Vec2 in
                let x = base.apply(Vec2(v[0], v[1]))
                let a = j0 + (x - j0).rotated(by: d1) * st
                let b = j1Posed + (x - j1).rotated(by: d2) * st
                return Vec2.lerp(a, b, w)
            }
            let legT = t(ofRow: s.anchor.row)
            out.meshes.append(coloured(TexturedMesh(image: img, positions: positions,
                                                    uvs: mesh.vertices.map { Vec2($0[0], $0[1]) }, triangles: mesh.triangles),
                                       t: mesh.lowerWeights.map { legT + 0.03 * $0 }))
        }

        // Body + tail strip.
        let hw = rig.strip.halfWidth
        let margin = 10.0
        let last = Double(rig.strip.rows - 1)
        var rows = Array(stride(from: 0.0, to: last, by: rowStep))
        rows.append(last)
        var positions: [Vec2] = [], uvs: [Vec2] = [], tris: [Int] = [], ts: [Double] = []
        for (i, row) in rows.enumerated() {
            let tr = t(ofRow: row)
            let (p, left) = frame.at(tr)
            ts += [tr, tr, tr, tr, tr]
            let w = min(hw, rig.width(atRow: row) + margin)
            for u in [-w, -w / 2, 0, w / 2, w] {
                positions.append(p - left * (u * k))
                uvs.append(Vec2(hw + u, row))
            }
            if i > 0 {
                let a = (i - 1) * 5, b = i * 5
                for j in 0..<4 { tris += [a + j, a + j + 1, b + j + 1, a + j, b + j + 1, b + j] }
            }
        }
        out.meshes.append(coloured(TexturedMesh(image: rig.body, positions: positions, uvs: uvs, triangles: tris), t: ts))

        // Head: rigid, at the neck, facing where the head faces.
        if let s = rig.sprites["head"], let img = rig.images["head"] {
            let neck = world(row: s.anchor.row, offset: s.anchor.offset)
            // A painted head can't look back over its own body: limit the turn.
            let turn = GMath.clamp(neck.fwd.signedAngle(to: pose.heading.normalized(or: neck.fwd)), -0.6, 0.6)
            let f = neck.fwd.rotated(by: turn), left = f.perpendicular
            let m = Affine2(x: -left * k, y: -f * k, sending: Vec2(s.pivot[0], s.pivot[1]), to: neck.point)
            // In horizontal bands, so the colour wave crosses it smoothly; its
            // rows continue the strip's (the snout end is ahead of t = 0).
            let w = Double(img.width), h = Double(img.height)
            let bands = max(1, Int((h / 16).rounded(.up)))
            var hp: [Vec2] = [], huv: [Vec2] = [], ht: [Double] = [], htri: [Int] = []
            for i in 0...bands {
                let y = h * Double(i) / Double(bands)
                for x in [0, w] {
                    huv.append(Vec2(x, y)); hp.append(m.apply(Vec2(x, y)))
                    ht.append(t(ofRow: s.anchor.row + (y - s.pivot[1])))
                }
                if i > 0 { let a = (i - 1) * 2; htri += [a, a + 1, a + 3, a, a + 3, a + 2] }
            }
            out.meshes.append(coloured(TexturedMesh(image: img, positions: hp, uvs: huv, triangles: htri), t: ht))
            if let sn = s.snout { out.snout = m.apply(Vec2(sn[0], sn[1])) }
        }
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
        canvas.drawMeshes(lay.meshes, shadow: (PetPaint.shadowOffset(L), RGBA(0, 0, 0, shadowOpacity)))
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
        var pts = lay.meshes.flatMap(\.positions)
        let L = pose.length
        if let f = look.fly { let r = 0.06 * L; pts += [f + Vec2(r, r), f - Vec2(r, r)] }
        if let tip = look.tongueTip, look.tongueOut > 0 { let r = 0.04 * L; pts += [tip + Vec2(r, r), tip - Vec2(r, r)] }
        let b = Rect.bounding(pts) ?? pose.bounds
        let pad = 0.03 * L + 3  // shadow
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }
}
