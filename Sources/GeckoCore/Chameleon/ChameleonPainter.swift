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

/// Draws the chameleon in the gecko's style: top-down, flat fills, no
/// outlines, flat black shadow at 16 %, amber eyes. Stateless.
///
/// Differences from the gecko: a plump trunk and a pointed head with a casque,
/// big turret eyes that each look their own way, two-lobed "mitten" feet,
/// a tail that rolls into a spiral at rest, and colours that change.
public struct ChameleonPainter {
    public var iris = RGBA(0.94, 0.76, 0.37)
    public var pupil = RGBA(0.11, 0.12, 0.10)
    public var highlight = RGBA(1, 1, 1, 0.9)
    public var tongue = RGBA(0.90, 0.50, 0.56)
    public var tongueTip = RGBA(0.80, 0.38, 0.46)
    public var shadowOpacity = 0.22
    /// Where the light comes from (world space): top left, as on the reference art.
    public var light = Vec2(-0.45, 0.89).normalized()
    public init() {}

    /// Half-width keys (fraction of length): pointed snout, head widening to
    /// the casque, a short neck, a round trunk, a tail that tapers to a point.
    public static let halfWidthKeys: [(Double, Double)] = [
        (0.000, 0.026), (0.025, 0.058), (0.060, 0.078), (0.095, 0.080), (0.130, 0.066),
        (0.160, 0.062), (0.210, 0.076), (0.280, 0.092), (0.360, 0.089), (0.420, 0.070),
        (0.470, 0.048), (0.560, 0.040), (0.750, 0.028), (0.900, 0.018), (1.000, 0.011),
    ]
    /// Where the tail starts (the spine's tail joint, see `BodyPlan`).
    static let tailT = 0.46
    static let eyeScale = 1.75

    public func paint(_ pose: GeckoPose, look: ChameleonLook, on canvas: GeckoCanvas, silhouette: RGBA? = nil) {
        let shape = Shape(pose: pose, look: look)
        if let c = silhouette {
            drawSilhouette(shape, color: c, outline: 0, on: canvas)
            return
        }
        drawTongue(shape, look: look, on: canvas)
        drawCreature(shape, tones: Tones(look.palette), shadow: true, on: canvas)
        if look.waveFront < 1.02 {
            // The old colours behind the wave front, with a band of the
            // in-between colour at the front so the change looks soft.
            let mid = Tones(ChameleonPalette.mix(look.previous, look.palette, 0.5))
            canvas.clip(shape.region(from: look.waveFront)) {
                drawCreature(shape, tones: mid, shadow: false, on: canvas)
            }
            canvas.clip(shape.region(from: look.waveFront + 0.07)) {
                drawCreature(shape, tones: Tones(look.previous), shadow: false, on: canvas)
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
        for e in shape.eyes { let r = e.radius * 1.1; pts.append(e.center + Vec2(r, r)); pts.append(e.center - Vec2(r, r)) }
        if let f = look.fly { let r = 0.06 * pose.length; pts.append(f + Vec2(r, r)); pts.append(f - Vec2(r, r)) }
        if let tip = look.tongueTip, look.tongueOut > 0 {
            let r = 0.04 * pose.length
            pts.append(tip + Vec2(r, r)); pts.append(tip - Vec2(r, r))
        }
        let b = Rect.bounding(pts) ?? Rect(x: 0, y: 0, width: 1, height: 1)
        let pad = 0.08 * pose.length + 3  // outline and the soft shadow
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

    /// Every tone is worked out from the current body colour, so the shading,
    /// outline and markings follow the chameleon as it changes colour.
    struct Tones {
        var base, outline, rim, light, gloss, stripe, bars, toe: RGBA
        init(_ p: ChameleonPalette) {
            let b = OKLab(p.body)
            func lab(_ dL: Double, _ k: Double) -> RGBA {
                var c = b.scaledChroma(k)
                c.L = GMath.clamp(b.L + dL, 0.06, 0.98)
                return c.rgba
            }
            base = p.body
            outline = lab(-0.27, 1.15)
            rim = lab(-0.14, 1.2)
            light = lab(0.13, 0.85)
            gloss = RGBA(1, 1, 0.97)
            var cream = OKLab.mix(b, OKLab(RGBA(1.0, 0.93, 0.78)), 0.62)
            cream.L = max(cream.L, b.L + 0.1)
            stripe = cream.rgba
            bars = p.markings
            toe = lab(0.05, 0.95)
        }
    }

    // MARK: Parts

    /// The whole creature in one set of tones (the eyes and the tongue apart).
    private func drawCreature(_ shape: Shape, tones: Tones, shadow: Bool, on canvas: GeckoCanvas) {
        let L = shape.L
        let ow = 0.009 * L  // outline width
        // 1. The silhouette, a little bigger, in the outline colour: the outline
        //    of body, legs and turrets as one shape, casting the soft shadow.
        if shadow {
            canvas.shadowed(offset: Vec2(0.018 * L, -0.03 * L), blur: 0.035 * L, color: RGBA(0, 0, 0, shadowOpacity)) {
                drawSilhouette(shape, color: tones.outline, outline: ow, on: canvas)
            }
        } else {
            drawSilhouette(shape, color: tones.outline, outline: ow, on: canvas)
        }
        // 2. Legs and feet.
        for leg in shape.legs { drawLeg(leg, L: L, tones: tones, on: canvas) }
        // 3. The tail in pieces from the tip up, each with its own outline, so a
        //    rolled-up tail shows every coil; then the trunk and head over it.
        let cuts: [(Double, Double)] = [(0.88, 1.0), (0.76, 0.9), (0.64, 0.78), (0.52, 0.66)]
        let body = shape.outline(from: 0)
        for (a, b) in cuts {
            canvas.stroke(shape.flanks(a, b), color: tones.outline, width: 2 * ow)
            canvas.fill(shape.chunk(a, b), color: tones.base)
            drawTailMarkings(shape, from: a, to: b, tones: tones, on: canvas)
        }
        canvas.fill(shape.front(to: 0.55).appending(trunkCap(shape)), color: tones.base)
        // 4. Soft shading: darker toward the edges, a light band and a glossy
        //    streak along the back on the side facing the light.
        canvas.clip(body) {
            canvas.fillBlurred(shape.frame(margin: 0.4 * L).appending(shape.outline(from: 0, reversed: true)),
                               color: tones.rim, radius: 0.045 * L)
            canvas.fillBlurred(shape.ribbon(0.42, shift: 0.45, light: light), color: tones.light.withAlpha(0.7), radius: 0.02 * L)
            canvas.fillBlurred(shape.ribbon(0.16, shift: 0.62, light: light, from: 0.04, to: 0.44),
                               color: tones.gloss.withAlpha(0.55), radius: 0.007 * L)
        }
        // 5. Markings on the trunk: side bars, the light stripe down the back
        //    with its little crest bumps, and the casque.
        canvas.clip(shape.chunk(0.1, 0.54)) {
            for t in [0.2, 0.25, 0.3, 0.35, 0.4, 0.45] {
                let s = shape.sample(near: t)
                let back = s.normal.rotated(by: .pi / 2) * (0.25 * s.halfWidth)
                for side in [-1.0, 1.0] {
                    let a = s.point + s.normal * (side * 0.28 * s.halfWidth)
                    let b = s.point + s.normal * (side * 1.1 * s.halfWidth) + back
                    canvas.stroke(.polyline([a, b]), color: tones.bars.withAlpha(0.75), width: 0.017 * L)
                }
            }
        }
        var stripe = GPath()
        stripe.smoothThrough(shape.centreline(0.13, 0.52), startNew: true)
        canvas.stroke(stripe, color: tones.outline.withAlpha(0.3), width: 0.024 * L)
        canvas.stroke(stripe, color: tones.stripe, width: 0.017 * L)
        drawCasque(shape, tones: tones, on: canvas)
    }

    /// A rounded end to the trunk fill where it meets the tail.
    private func trunkCap(_ shape: Shape) -> GPath {
        let s = shape.sample(near: 0.54)
        return .circle(s.point, s.halfWidth)
    }

    private func drawSilhouette(_ shape: Shape, color: RGBA, outline ow: Double, on canvas: GeckoCanvas) {
        let L = shape.L
        var limbs = GPath()
        for leg in shape.legs { limbs = limbs.appending(.polyline([leg.attach, leg.knee, leg.foot])) }
        canvas.stroke(limbs, color: color, width: legWidth(L) + 2 * ow)
        for leg in shape.legs {
            for (tip, r) in toes(leg, L: L) { canvas.stroke(.polyline([leg.foot, tip]), color: color, width: 2 * r + 2 * ow) }
            canvas.fill(.circle(leg.foot, 0.02 * L + ow), color: color)
        }
        let body = shape.outline(from: 0)
        canvas.fill(body, color: color)
        if ow > 0 { canvas.stroke(body, color: color, width: 2 * ow) }
        for e in shape.eyes { canvas.fill(.circle(e.center, e.radius + ow), color: color) }
    }

    private func legWidth(_ L: Double) -> Double { 0.046 * L }

    /// Chunky rounded toes in two bunches (tip, radius).
    private func toes(_ leg: GeckoPose.LegPose, L: Double) -> [(Vec2, Double)] {
        let scale = 1 + 0.2 * leg.lift
        let spread = 1 - 0.3 * leg.lift
        return [-0.78, -0.42, 0.42, 0.78].map { a in
            let dir = leg.toeDirection.rotated(by: a * spread)
            return (leg.foot + dir * (0.034 * L * scale), 0.0105 * L * scale)
        }
    }

    private func drawLeg(_ leg: GeckoPose.LegPose, L: Double, tones: Tones, on canvas: GeckoCanvas) {
        let limb = GPath.polyline([leg.attach, leg.knee, leg.foot])
        canvas.stroke(limb, color: tones.base, width: legWidth(L))
        for (tip, r) in toes(leg, L: L) { canvas.stroke(.polyline([leg.foot, tip]), color: tones.toe, width: 2 * r) }
        canvas.fill(.circle(leg.foot, 0.02 * L), color: tones.base)
        // A light streak on the side facing the light.
        let off = light * (0.009 * L)
        canvas.stroke(.polyline([leg.attach + off, leg.knee + off, leg.foot + off]), color: tones.light.withAlpha(0.55),
                      width: 0.014 * L)
        for (tip, r) in toes(leg, L: L) { canvas.fill(.circle(tip + light * (r * 0.35), r * 0.4), color: tones.light.withAlpha(0.7)) }
    }

    /// Bars and the light stripe on one piece of the tail.
    private func drawTailMarkings(_ shape: Shape, from a: Double, to b: Double, tones: Tones, on canvas: GeckoCanvas) {
        let L = shape.L
        canvas.clip(shape.chunk(a, b)) {
            for t in stride(from: 0.53, through: 0.95, by: 0.06) where t >= a && t <= b {
                let s = shape.sample(near: t)
                for side in [-1.0, 1.0] {
                    canvas.stroke(.polyline([s.point + s.normal * (side * 0.25 * s.halfWidth),
                                             s.point + s.normal * (side * 1.1 * s.halfWidth)]),
                                  color: tones.bars.withAlpha(0.75), width: 0.014 * L)
                }
            }
            // Shade toward the coil's edges.
            canvas.stroke(shape.flanks(a, b), color: tones.rim.withAlpha(0.35), width: 0.022 * L)
            var line = GPath()
            line.smoothThrough(shape.centreline(max(0.5, a - 0.02), min(0.97, b + 0.02)), startNew: true)
            canvas.stroke(line, color: tones.stripe, width: 0.012 * L)
        }
    }

    /// The casque: a raised, light ridge on the head with a crisp edge.
    private func drawCasque(_ shape: Shape, tones: Tones, on canvas: GeckoCanvas) {
        let L = shape.L
        let a = shape.sample(near: 0.02), b = shape.sample(near: 0.08), c = shape.sample(near: 0.13)
        let tip = shape.sample(near: 0.17)
        let ridge = GPath.smoothClosed([
            a.point,
            b.point + b.normal * (b.halfWidth * 0.36),
            c.point + c.normal * (c.halfWidth * 0.32),
            tip.point,
            c.point - c.normal * (c.halfWidth * 0.32),
            b.point - b.normal * (b.halfWidth * 0.36),
        ])
        canvas.fill(ridge, color: tones.light)
        canvas.stroke(ridge, color: tones.outline.withAlpha(0.55), width: 0.007 * L)
        // Its sharp middle line.
        var line = GPath()
        line.smoothThrough([a.point, b.point, c.point, tip.point], startNew: true)
        canvas.stroke(line, color: tones.stripe, width: 0.008 * L)
    }

    private func drawTongue(_ shape: Shape, look: ChameleonLook, on canvas: GeckoCanvas) {
        guard let target = look.tongueTip, look.tongueOut > 0.01 else { return }
        let L = shape.L
        let root = shape.snout - shape.forward * (0.02 * L)
        let tip = Vec2.lerp(root, target, look.tongueOut)
        let dark = RGBA(0.62, 0.24, 0.32)
        canvas.stroke(.polyline([root, tip]), color: dark, width: 0.034 * L)
        canvas.fill(.circle(tip, 0.036 * L), color: dark)
        canvas.stroke(.polyline([root, tip]), color: tongue, width: 0.022 * L)
        canvas.fill(.circle(tip, 0.027 * L), color: tongue)
        canvas.fill(.circle(tip + light * (0.01 * L), 0.009 * L), color: RGBA(1, 1, 1, 0.7))
    }

    /// A tiny fly: a dark body and two pale, beating wings.
    private func drawFly(at p: Vec2, age: Double, L: Double, on canvas: GeckoCanvas) {
        let beat = 0.5 + 0.5 * sin(age * 2 * .pi * 18)
        canvas.fill(.circle(p + Vec2(0.01 * L, -0.016 * L), 0.016 * L), color: RGBA(0, 0, 0, 0.16))
        for side in [-1.0, 1.0] {
            let dir = Vec2.fromAngle(.pi / 2 + side * (0.5 + 0.5 * beat))
            canvas.fill(.ellipse(center: p + dir * (0.017 * L), rx: 0.02 * L, ry: 0.011 * L, angle: dir.angle),
                        color: RGBA(1, 1, 1, 0.75))
        }
        canvas.fill(.circle(p, 0.014 * L), color: RGBA(0.16, 0.16, 0.18))
    }

    /// A turret eye: a round, shaded cone of skin with one big white eye and
    /// a dark pupil that can point anywhere, independently of the other eye.
    private func drawEye(_ e: Eye, direction: Vec2, tones: Tones, on canvas: GeckoCanvas) {
        let r = e.radius
        let turret = GPath.circle(e.center, r)
        canvas.fill(turret, center: e.center + light * (0.35 * r), radius: 1.25 * r, inner: tones.light, outer: tones.rim)
        // The turret's folds of skin, ringing the opening.
        let open = GMath.clamp(e.openness, 0, 1)
        let c = e.center + direction * (0.3 * r)
        canvas.stroke(.circle(e.center + direction * (0.12 * r), r * 0.78), color: tones.outline.withAlpha(0.25), width: 0.06 * r)
        if open > 0.15 {
            let rs = r * 0.56 * (0.55 + 0.45 * open)
            canvas.fill(.circle(c, rs + 0.05 * r), color: tones.outline)
            canvas.fill(.circle(c, rs), color: RGBA(0.99, 0.99, 0.97))
            let p = c + direction * (0.18 * rs)
            canvas.fill(.circle(p, rs * 0.74 * GMath.clamp(e.pupilScale, 0.7, 1.3)), color: iris)
            canvas.fill(.circle(p, rs * 0.58 * GMath.clamp(e.pupilScale, 0.6, 1.4)), color: pupil)
            canvas.fill(.circle(p + light * (0.26 * rs), rs * 0.2), color: RGBA(1, 1, 1, 0.95))
        } else {
            // Asleep: the opening closes to a soft, smiling arc.
            let across = direction.perpendicular * (0.36 * r)
            var lid = GPath()
            lid.move(c - across)
            lid.cubic(c - across * 0.5 - direction * (0.16 * r), c + across * 0.5 - direction * (0.16 * r), c + across)
            canvas.stroke(lid, color: tones.outline, width: 0.09 * r)
        }
        canvas.fillBlurred(.ellipse(center: e.center + light * (0.48 * r), rx: 0.22 * r, ry: 0.13 * r, angle: light.perpendicular.angle),
                           color: RGBA(1, 1, 1, 0.65), radius: 0.06 * r)
    }
}
