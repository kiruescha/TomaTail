import Foundation

/// What the chameleon looks like this frame, on top of the gecko-style
/// skeleton pose (`GeckoPose`): colours, tail curl, turret eyes, tongue.
public struct ChameleonLook: Sendable {
    /// The new colours (from the head down to `waveFront`) and the old ones
    /// (behind it). A colour change runs down the body as a wave.
    public var palette = ChameleonPalette.base
    public var previous = ChameleonPalette.base
    /// Fraction along the body (0 snout … 1 tail tip) the new colour has reached.
    public var waveFront = 2.0
    /// 0 tail trailing … 1 rolled into a spiral.
    public var tailCurl = 0.0
    /// +1 rolls to its left, −1 to its right.
    public var curlSide = 1.0
    /// Where each eye turret points (unit vectors, world space). Independent.
    public var eyeDirections: [Vec2] = [Vec2(1, 0), Vec2(1, 0)]
    /// Forward-back rocking of the body (world offset, feet stay planted).
    public var rock = Vec2.zero
    /// Tongue: tip position and how far out (0 in … 1 at the tip).
    public var tongueTip: Vec2?
    public var tongueOut = 0.0
    /// Chewing after a catch: a little jaw bob, 0 … 1.
    public var chew = 0.0
    /// A tiny fly buzzing about (nil: none), and its age for the wingbeat.
    public var fly: Vec2?
    public var flyAge = 0.0
    public init() {}
}


/// Draws the chameleon in the gecko's flat style (top-down, flat fills, no
/// outlines, a flat black shadow), but shaped like a real chameleon:
///
/// - a **steep, ridged back**: the body is narrow (chameleons are flattened
///   side to side and tall), the high ridge along the spine is lit, the
///   flanks fall away below it, and the ridge and its crest of little bumps
///   cast small flat shadows onto the flanks, so the back reads as tall;
/// - a pointed **casque** rising over the back of the head;
/// - big **turret eyes** on the sides of the head: cones of skin ringed with
///   folds, each with a white eye and a dark pupil that looks its own way;
/// - two-toed "mitten" feet and a tail that rolls into a spiral.
public struct ChameleonPainter {
    public var iris = RGBA(0.94, 0.76, 0.37)
    public var pupil = RGBA(0.10, 0.10, 0.09)
    public var sclera = RGBA(0.99, 0.98, 0.95)
    public var tongue = RGBA(0.90, 0.50, 0.56)
    public var tongueTip = RGBA(0.80, 0.38, 0.46)
    public var shadowOpacity = 0.16
    public init() {}

    /// Half-width keys (fraction of length) seen from above: a pointed snout,
    /// the head widest at the eyes, a narrow neck under the casque, a slim
    /// (side-flattened) trunk, a tail that tapers to a point.
    public static let halfWidthKeys: [(Double, Double)] = [
        (0.000, 0.014), (0.030, 0.036), (0.062, 0.052), (0.095, 0.050), (0.130, 0.040),
        (0.160, 0.044), (0.220, 0.062), (0.290, 0.070), (0.360, 0.068), (0.420, 0.056),
        (0.470, 0.040), (0.560, 0.032), (0.750, 0.022), (0.900, 0.014), (1.000, 0.007),
    ]
    /// Where the tail starts (the spine's tail joint, see `BodyPlan`).
    static let tailT = 0.46
    static let eyeScale = 1.7
    /// Which way the small flat shadows fall (same as the drop shadow).
    static let shadowDir = Vec2(0.5, -0.85).normalized()

    public func paint(_ pose: GeckoPose, look: ChameleonLook, on canvas: GeckoCanvas, silhouette: RGBA? = nil) {
        let shape = Shape(pose: pose, look: look)
        if let c = silhouette {
            drawSilhouette(shape, color: c, offset: .zero, on: canvas)
            return
        }
        drawSilhouette(shape, color: RGBA(0, 0, 0, shadowOpacity), offset: PetPaint.shadowOffset(pose.length), on: canvas)
        drawTongue(shape, look: look, on: canvas)
        drawCreature(shape, tones: Tones(look.palette), on: canvas)
        if look.waveFront < 1.02 {
            // The old colours behind the wave front, with a band of the
            // in-between colour at the front so the change looks soft.
            let mid = Tones(ChameleonPalette.mix(look.previous, look.palette, 0.5))
            canvas.clip(shape.region(from: look.waveFront)) { drawCreature(shape, tones: mid, on: canvas) }
            canvas.clip(shape.region(from: look.waveFront + 0.07)) {
                drawCreature(shape, tones: Tones(look.previous), on: canvas)
            }
        }
        let eyeTones = Tones(look.waveFront > 0.06 ? look.palette : look.previous)
        for (i, e) in shape.eyes.enumerated() {
            drawEye(e, direction: look.eyeDirections[min(i, look.eyeDirections.count - 1)], tones: eyeTones, on: canvas)
        }
        if let f = look.fly { drawFly(at: f, age: look.flyAge, L: pose.length, on: canvas) }
    }

    /// Everything that gets drawn, for the layer bounds.
    public func bounds(_ pose: GeckoPose, look: ChameleonLook) -> Rect {
        let shape = Shape(pose: pose, look: look)
        var pts: [Vec2] = []
        for s in shape.samples {
            let w = s.halfWidth
            pts.append(s.point + Vec2(w, w)); pts.append(s.point - Vec2(w, w))
        }
        let toe = 0.05 * pose.length
        for l in shape.legs { pts.append(l.knee); pts.append(l.foot + Vec2(toe, toe)); pts.append(l.foot - Vec2(toe, toe)) }
        for e in shape.eyes { let r = e.radius * 1.15; pts.append(e.center + Vec2(r, r)); pts.append(e.center - Vec2(r, r)) }
        if let f = look.fly { let r = 0.06 * pose.length; pts.append(f + Vec2(r, r)); pts.append(f - Vec2(r, r)) }
        if let tip = look.tongueTip, look.tongueOut > 0 {
            let r = 0.04 * pose.length
            pts.append(tip + Vec2(r, r)); pts.append(tip - Vec2(r, r))
        }
        let b = Rect.bounding(pts) ?? Rect(x: 0, y: 0, width: 1, height: 1)
        let pad = 0.03 * pose.length + 3  // room for the flat shadow and antialiasing
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }

    // MARK: Geometry

    struct Sample { var t: Double; var point: Vec2; var normal: Vec2; var halfWidth: Double }
    struct Eye { var center: Vec2; var radius: Double; var openness: Double; var pupilScale: Double }

    /// The chameleon's outline samples, legs and eyes, derived from the pose.
    struct Shape {
        var L: Double
        var samples: [Sample] = []
        var legs: [GeckoPose.LegPose] = []
        var eyes: [Eye] = []
        var snout: Vec2 = .zero
        var forward = Vec2(1, 0)

        init(pose: GeckoPose, look: ChameleonLook) {
            L = pose.length
            let body = pose.body
            guard body.count > 2 else { return }
            forward = pose.heading
            func at(_ t: Double) -> GeckoPose.BodySample {
                var i = 1
                while i < body.count - 1 && body[i].t < t { i += 1 }
                let a = body[i - 1], b = body[i]
                let u = b.t > a.t ? GMath.clamp((t - a.t) / (b.t - a.t), 0, 1) : 0
                return .init(t: t, point: Vec2.lerp(a.point, b.point, u),
                             normal: Vec2.lerp(a.normal, b.normal, u).normalized(or: a.normal),
                             halfWidth: GMath.lerp(a.halfWidth, b.halfWidth, u))
            }
            // Dense along the head and the tail (the spiral needs it).
            var ts = stride(from: 0.0, to: 0.16, by: 0.012).map { $0 }
            ts += stride(from: 0.16, to: tailT, by: 0.03).map { $0 }
            ts += stride(from: tailT, through: 1.0, by: 0.0125).map { $0 }
            if ts.last! < 1 { ts.append(1) }

            // The rolled-up tail: a spiral that tightens toward the tip.
            let curl = GMath.smoothstep(0, 1, look.tailCurl)
            let base = at(tailT)
            let back = (base.point - at(tailT - 0.03).point).normalized(or: -pose.heading)
            let tailLength = (1 - tailT) * L
            var spiral: [Double: Vec2] = [:]
            if curl > 1e-3 {
                var p = base.point
                var s = 0.0
                let n = 200
                let ds = tailLength / Double(n)
                let turn = 2.25 * Double.pi
                var k = 0
                let tailTs = ts.filter { $0 >= tailT }
                for step in 0...n {
                    let u = s / tailLength
                    while k < tailTs.count, (tailTs[k] - tailT) / (1 - tailT) <= u + 1e-9 {
                        spiral[tailTs[k]] = p
                        k += 1
                    }
                    let angle = back.angle + look.curlSide * turn * pow(u, 2.1)
                    p = p + Vec2.fromAngle(angle) * ds
                    s += ds
                    if step == n { while k < tailTs.count { spiral[tailTs[k]] = p; k += 1 } }
                }
            }
            var pts: [(Double, Vec2, Double)] = ts.map { t in
                let s = at(t)
                // Width: the chameleon profile, keeping the pose's breathing and head scale.
                let ratio = s.halfWidth / max(0.4, GMath.profile(BodyPlan.halfWidthKeys, at: t) * L)
                let w = GMath.profile(ChameleonPainter.halfWidthKeys, at: t) * L * GMath.clamp(ratio, 0.6, 1.6)
                var p = s.point
                if let q = spiral[t] { p = Vec2.lerp(p, q, curl * GMath.smoothstep(tailT, tailT + 0.06, t)) }
                // Rocking moves the body over the planted feet; the tail lags.
                p += look.rock * (1 - 0.6 * GMath.smoothstep(0.4, 0.8, t))
                return (t, p, w)
            }
            // A little chewing bob of the head.
            if look.chew > 0 {
                for i in pts.indices where pts[i].0 < 0.12 {
                    pts[i].2 *= 1 + 0.06 * look.chew * (1 - pts[i].0 / 0.12)
                }
            }
            samples = pts.indices.map { i in
                let a = pts[max(0, i - 1)].1, b = pts[min(pts.count - 1, i + 1)].1
                let normal = (a - b).normalized(or: pose.heading).perpendicular
                return Sample(t: pts[i].0, point: pts[i].1, normal: normal, halfWidth: max(0.4, pts[i].2))
            }
            snout = samples[0].point + (samples[0].point - samples[1].point).normalized(or: pose.heading) * (0.012 * L)
            let rock = look.rock
            legs = pose.legs.map { leg in
                var l = leg
                l.attach += rock
                l.knee += rock * 0.5
                return l
            }
            eyes = pose.eyes.enumerated().map { i, e in
                // Turrets sit out on the sides of the head.
                let side = (e.center - (pose.eyes[1 - i].center)).normalized(or: .zero)
                return Eye(center: e.center + rock + side * (0.006 * L), radius: e.radius * ChameleonPainter.eyeScale,
                           openness: e.openness, pupilScale: e.pupilScale)
            }
        }

        /// Closed outline of the body from fraction `from` to the tail tip.
        func outline(from: Double, reversed: Bool = false) -> GPath {
            let part = samples.filter { $0.t >= from - 1e-9 }
            guard part.count > 2 else { return GPath() }
            var pts: [Vec2] = []
            if from <= 0 { pts.append(snout) }
            for s in part.dropLast() { pts.append(s.point + s.normal * s.halfWidth) }
            pts.append(part.last!.point)
            for s in part.dropLast().reversed() { pts.append(s.point - s.normal * s.halfWidth) }
            return .smoothClosed(reversed ? pts.reversed() : pts)
        }

        /// Head and trunk down to `b` (with the snout), for the fill over the tail.
        func front(to b: Double) -> GPath {
            let part = samples.filter { $0.t <= b + 1e-9 }
            guard part.count > 1 else { return GPath() }
            var pts = [snout]
            pts += part.map { $0.point + $0.normal * $0.halfWidth }
            pts += part.reversed().map { $0.point - $0.normal * $0.halfWidth }
            return .smoothClosed(pts)
        }

        /// A rectangle well around the creature (counter-clockwise).
        func frame(margin: Double) -> GPath {
            let b = Rect.bounding(samples.map(\.point)) ?? Rect(x: 0, y: 0, width: 1, height: 1)
            return .polyline([Vec2(b.minX - margin, b.minY - margin), Vec2(b.maxX + margin, b.minY - margin),
                              Vec2(b.maxX + margin, b.maxY + margin), Vec2(b.minX - margin, b.maxY + margin)]).closed()
        }

        /// Closed outline of the samples between `a` and `b` (no snout, flat ends).
        func chunk(_ a: Double, _ b: Double) -> GPath {
            let part = samples.filter { $0.t >= a - 1e-9 && $0.t <= b + 1e-9 }
            guard part.count > 1 else { return GPath() }
            var pts = part.map { $0.point + $0.normal * $0.halfWidth }
            if part.last!.t >= 1 - 1e-9 { pts.removeLast(); pts.append(part.last!.point) }
            pts += part.reversed().map { $0.point - $0.normal * $0.halfWidth }
            return .polyline(pts).closed()
        }

        /// The two flanks between `a` and `b` as open curves (for outlines).
        func flanks(_ a: Double, _ b: Double) -> GPath {
            let part = samples.filter { $0.t >= a - 1e-9 && $0.t <= b + 1e-9 }
            guard part.count > 1 else { return GPath() }
            var path = GPath()
            path.smoothThrough(part.map { $0.point + $0.normal * $0.halfWidth }, startNew: true)
            path.smoothThrough(part.map { $0.point - $0.normal * $0.halfWidth }, startNew: true)
            return path
        }

        /// The body outline shrunk to `k` of its width and moved `shift` of the
        /// half-width toward the light: shading and highlight ribbons.
        func ribbon(_ k: Double, shift: Double, light: Vec2, from a: Double = 0, to b: Double = 1) -> GPath {
            let part = samples.filter { $0.t >= a - 1e-9 && $0.t <= b + 1e-9 }
            guard part.count > 2 else { return GPath() }
            func c(_ s: Sample) -> Vec2 { s.point + s.normal * (s.normal.dot(light) * shift * s.halfWidth) }
            var pts = part.map { c($0) + $0.normal * ($0.halfWidth * k) }
            pts += part.reversed().map { c($0) - $0.normal * ($0.halfWidth * k) }
            return .smoothClosed(pts)
        }

        /// Everything from fraction `from` down to the tail tip, as overlapping
        /// discs (a clip region that follows a curled tail), legs included.
        func region(from: Double) -> GPath {
            var p = GPath()
            for s in samples where s.t >= from { p = p.appending(.circle(s.point, s.halfWidth * 1.35 + 0.012 * L)) }
            for leg in legs where (leg.id.isFront ? BodyPlan.shoulderT : BodyPlan.hipT) >= from {
                for u in stride(from: 0.0, through: 1.0, by: 0.25) {
                    p = p.appending(.circle(Vec2.lerp(leg.attach, leg.knee, u), 0.04 * L))
                    p = p.appending(.circle(Vec2.lerp(leg.knee, leg.foot, u), 0.04 * L))
                }
                p = p.appending(.circle(leg.foot, 0.07 * L))
            }
            return p
        }

        func centreline(_ a: Double, _ b: Double) -> [Vec2] {
            samples.filter { $0.t >= a && $0.t <= b }.map(\.point)
        }

        func sample(near t: Double) -> Sample {
            samples.min { abs($0.t - t) < abs($1.t - t) }!
        }
    }

    // MARK: Tones

    /// Flat tones worked out from the current palette, so they follow the
    /// chameleon as it changes colour.
    struct Tones {
        /// Flanks (the body colour), the lit ridge of the back, the little
        /// shadows the ridge casts, the crest bumps, bars, feet tips, turret folds.
        var flank, ridge, ridgeShadow, crest, bars, toe, fold: RGBA
        init(_ p: ChameleonPalette) {
            let b = OKLab(p.body)
            func lab(_ dL: Double, _ k: Double) -> RGBA {
                var c = b.scaledChroma(k)
                c.L = GMath.clamp(b.L + dL, 0.08, 0.97)
                return c.displayable.rgba
            }
            flank = p.body
            ridge = lab(0.1, 0.92)
            ridgeShadow = lab(-0.12, 1.1)
            var cream = OKLab.mix(b, OKLab(RGBA(1.0, 0.94, 0.80)), 0.55)
            cream.L = max(cream.L, b.L + 0.14)
            crest = cream.displayable.rgba
            bars = p.markings
            toe = p.light
            fold = lab(-0.09, 1.05)
        }
    }

    // MARK: Parts

    private func drawSilhouette(_ shape: Shape, color: RGBA, offset: Vec2, on canvas: GeckoCanvas) {
        let L = shape.L
        var limbs = GPath()
        for leg in shape.legs { limbs = limbs.appending(.polyline([leg.attach, leg.knee, leg.foot])) }
        canvas.stroke(limbs.translated(by: offset), color: color, width: legWidth(L))
        var body = shape.outline(from: 0)
        for leg in shape.legs { body = body.appending(.circle(leg.foot, 0.03 * L)) }
        for e in shape.eyes { body = body.appending(.circle(e.center, e.radius)) }
        canvas.fill(body.translated(by: offset), color: color)
    }

    private func legWidth(_ L: Double) -> Double { 0.036 * L }

    /// The whole creature in one set of tones (eyes and tongue apart).
    private func drawCreature(_ shape: Shape, tones: Tones, on canvas: GeckoCanvas) {
        let L = shape.L
        for leg in shape.legs { drawLeg(leg, L: L, tones: tones, on: canvas) }
        // The tail in pieces from the tip up, so a rolled-up tail shows its coils:
        // each piece's edge is a thin darker line over the coil beneath it.
        let cuts: [(Double, Double)] = [(0.88, 1.0), (0.76, 0.9), (0.64, 0.78), (0.5, 0.66)]
        for (a, b) in cuts {
            canvas.stroke(shape.flanks(a, b), color: tones.ridgeShadow, width: 0.012 * L)
            canvas.fill(shape.chunk(a, b), color: tones.flank)
            drawBack(shape, from: a, to: b, tones: tones, on: canvas)
        }
        canvas.fill(shape.front(to: 0.53).appending(.circle(shape.sample(near: 0.53).point, shape.sample(near: 0.53).halfWidth)),
                    color: tones.flank)
        drawBack(shape, from: 0.12, to: 0.53, tones: tones, on: canvas)
        drawCasque(shape, tones: tones, on: canvas)
    }

    /// The steep back between `a` and `b`: bars down the flanks, then the lit
    /// ridge with the small shadow it casts on the far flank, then the crest.
    private func drawBack(_ shape: Shape, from a: Double, to b: Double, tones: Tones, on canvas: GeckoCanvas) {
        let L = shape.L
        let down = Self.shadowDir * (0.012 * L)
        canvas.clip(a < 0.5 ? shape.front(to: b) : shape.chunk(a, b)) {
            // Bars on the flanks, from below the ridge down to the belly.
            for t in [0.21, 0.27, 0.33, 0.39, 0.57, 0.66, 0.75, 0.84] where t >= a && t <= b {
                let s = shape.sample(near: t)
                let back = s.normal.rotated(by: .pi / 2) * (0.2 * s.halfWidth)
                for side in [-1.0, 1.0] {
                    let p0 = s.point + s.normal * (side * 0.4 * s.halfWidth)
                    let p1 = s.point + s.normal * (side * 1.1 * s.halfWidth) + back
                    canvas.stroke(.polyline([p0, p1]), color: tones.bars, width: (t < 0.5 ? 0.02 : 0.014) * L)
                }
            }
            // The ridge: a narrow lit band, casting a little shadow downhill.
            let k = a < 0.5 ? 0.34 : 0.3
            let ridge = shape.ribbon(k, shift: 0, light: .zero, from: max(a, 0.12), to: b)
            canvas.fill(ridge.translated(by: down), color: tones.ridgeShadow)
            canvas.fill(ridge, color: tones.ridge)
        }
        // The crest: little bumps along the top of the ridge (bigger on the
        // trunk, fading out down the tail), each with its own small shadow.
        // Small saw teeth pointing back, like the real crest seen from above.
        for t in stride(from: 0.17, through: 0.62, by: 0.034) where t >= a && t <= b {
            let s = shape.sample(near: t)
            let size = GMath.lerp(0.011, 0.004, GMath.smoothstep(0.25, 0.62, t)) * L
            let fwd = s.normal.rotated(by: -.pi / 2)
            var tooth = GPath()
            tooth.move(s.point + fwd * size + s.normal * (size * 0.7))
            tooth.line(s.point - fwd * (size * 1.3))
            tooth.line(s.point + fwd * size - s.normal * (size * 0.7))
            tooth.close()
            canvas.fill(tooth.translated(by: Self.shadowDir * (size * 0.6)), color: tones.ridgeShadow)
            canvas.fill(tooth, color: tones.crest)
        }
    }

    /// The casque: a pointed helmet rising from between the eyes and running
    /// back over the neck, lit on top with its shadow on the neck.
    private func drawCasque(_ shape: Shape, tones: Tones, on canvas: GeckoCanvas) {
        let L = shape.L
        let a = shape.sample(near: 0.025), b = shape.sample(near: 0.075), c = shape.sample(near: 0.12)
        let tip = shape.sample(near: 0.185)
        let casque = GPath.smoothClosed([
            a.point,
            b.point + b.normal * (b.halfWidth * 0.5),
            c.point + c.normal * (c.halfWidth * 0.45),
            tip.point,
            c.point - c.normal * (c.halfWidth * 0.45),
            b.point - b.normal * (b.halfWidth * 0.5),
        ])
        canvas.fill(casque.translated(by: Self.shadowDir * (0.016 * L)), color: tones.ridgeShadow)
        canvas.fill(casque, color: tones.ridge)
        // Its sharp ridge line, carrying on into the crest.
        var line = GPath()
        line.smoothThrough([b.point, c.point, tip.point], startNew: true)
        canvas.stroke(line, color: tones.crest, width: 0.01 * L)
    }

    /// Legs and two-lobed "mitten" feet, the way chameleons grip twigs.
    private func drawLeg(_ leg: GeckoPose.LegPose, L: Double, tones: Tones, on canvas: GeckoCanvas) {
        canvas.stroke(.polyline([leg.attach, leg.knee, leg.foot]), color: tones.flank, width: legWidth(L))
        let scale = 1 + 0.22 * leg.lift
        let spread = 0.62 - 0.25 * leg.lift
        for side in [-1.0, 1.0] {
            let dir = leg.toeDirection.rotated(by: side * spread)
            let c = leg.foot + dir * (0.016 * L * scale)
            canvas.fill(.ellipse(center: c, rx: 0.022 * L * scale, ry: 0.012 * L * scale, angle: dir.angle), color: tones.flank)
            canvas.fill(.circle(leg.foot + dir * (0.033 * L * scale), 0.0068 * L * scale), color: tones.toe)
        }
    }

    private func drawTongue(_ shape: Shape, look: ChameleonLook, on canvas: GeckoCanvas) {
        guard let target = look.tongueTip, look.tongueOut > 0.01 else { return }
        let L = shape.L
        let root = shape.snout - shape.forward * (0.02 * L)
        let tip = Vec2.lerp(root, target, look.tongueOut)
        canvas.stroke(.polyline([root, tip]), color: tongue, width: 0.022 * L)
        canvas.fill(.circle(tip, 0.026 * L), color: tongueTip)
    }

    /// A tiny fly: a dark body and two pale, beating wings.
    private func drawFly(at p: Vec2, age: Double, L: Double, on canvas: GeckoCanvas) {
        let beat = 0.5 + 0.5 * sin(age * 2 * .pi * 18)
        canvas.fill(.circle(p + PetPaint.shadowOffset(L) * 0.6, 0.016 * L), color: RGBA(0, 0, 0, shadowOpacity))
        for side in [-1.0, 1.0] {
            let dir = Vec2.fromAngle(.pi / 2 + side * (0.5 + 0.5 * beat))
            canvas.fill(.ellipse(center: p + dir * (0.017 * L), rx: 0.02 * L, ry: 0.011 * L, angle: dir.angle),
                        color: RGBA(1, 1, 1, 0.75))
        }
        canvas.fill(.circle(p, 0.014 * L), color: RGBA(0.16, 0.16, 0.18))
    }

    /// A real chameleon's turret eye: a cone of skin ringed with folds that
    /// narrow toward the opening, and in the opening a white eye with an
    /// amber ring and a dark pupil, looking its own way.
    private func drawEye(_ e: Eye, direction: Vec2, tones: Tones, on canvas: GeckoCanvas) {
        let r = e.radius
        canvas.fill(.circle(e.center, r), color: tones.flank)
        // The folds: rings that step toward the opening, like the cone's layers.
        canvas.fill(.circle(e.center + direction * (0.14 * r), r * 0.8), color: tones.fold)
        canvas.fill(.circle(e.center + direction * (0.19 * r), r * 0.72), color: tones.flank)
        canvas.fill(.circle(e.center + direction * (0.28 * r), r * 0.55), color: tones.fold)
        canvas.fill(.circle(e.center + direction * (0.32 * r), r * 0.48), color: tones.ridge)
        let c = e.center + direction * (0.4 * r)
        let open = GMath.clamp(e.openness, 0, 1)
        if open > 0.15 {
            let rs = r * 0.36 * (0.5 + 0.5 * open)
            canvas.fill(.circle(c, rs), color: sclera)
            let p = c + direction * (0.22 * rs)
            canvas.fill(.circle(p, rs * 0.68 * GMath.clamp(e.pupilScale, 0.75, 1.25)), color: iris)
            canvas.fill(.circle(p, rs * 0.48 * GMath.clamp(e.pupilScale, 0.6, 1.4)), color: pupil)
            canvas.fill(.circle(p + Vec2(-0.3, 0.34) * rs, rs * 0.18), color: RGBA(1, 1, 1, 0.95))
        } else {
            // Asleep: the skin closes over the eye into a little seam.
            let across = direction.perpendicular * (0.3 * r)
            canvas.stroke(.polyline([c - across, c + across]), color: tones.ridgeShadow, width: 0.08 * r)
        }
    }
}
