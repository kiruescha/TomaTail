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
    public var shadowOpacity = 0.16
    public init() {}

    /// Half-width keys (fraction of length): pointed snout, head widening to
    /// the casque, a short neck, a round trunk, a tail that tapers to a point.
    public static let halfWidthKeys: [(Double, Double)] = [
        (0.000, 0.016), (0.025, 0.040), (0.060, 0.058), (0.095, 0.058), (0.130, 0.047),
        (0.160, 0.052), (0.210, 0.074), (0.280, 0.090), (0.360, 0.087), (0.420, 0.067),
        (0.470, 0.042), (0.560, 0.031), (0.750, 0.018), (1.000, 0.005),
    ]
    /// Where the tail starts (the spine's tail joint, see `BodyPlan`).
    static let tailT = 0.46
    static let eyeScale = 1.35

    public func paint(_ pose: GeckoPose, look: ChameleonLook, on canvas: GeckoCanvas, silhouette: RGBA? = nil) {
        let shape = Shape(pose: pose, look: look)
        if let c = silhouette {
            drawBody(shape, palette: .init(body: c, markings: c, light: c, ring: c), from: 0, on: canvas, details: false)
            for e in shape.eyes { canvas.fill(.circle(e.center, e.radius * 1.06), color: c) }
            return
        }
        drawShadow(shape, on: canvas)
        drawTongue(shape, look: look, on: canvas)
        if let f = look.fly { drawFly(at: f, age: look.flyAge, L: pose.length, on: canvas) }
        drawBody(shape, palette: look.palette, from: 0, on: canvas, details: true)
        if look.waveFront < 1.02 {
            // The old colours behind the wave front, with a band of the
            // in-between colour at the front so the change looks soft.
            let mid = ChameleonPalette.mix(look.previous, look.palette, 0.5)
            drawBody(shape, palette: mid, from: max(0, look.waveFront), on: canvas, details: true)
            drawBody(shape, palette: look.previous, from: max(0, look.waveFront + 0.07), on: canvas, details: true)
        }
        let eyePalette = look.waveFront > 0.06 ? look.palette : look.previous
        for (i, e) in shape.eyes.enumerated() {
            drawEye(e, direction: look.eyeDirections[min(i, look.eyeDirections.count - 1)], heading: pose.heading,
                    palette: eyePalette, on: canvas)
        }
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
        let pad = 0.03 * pose.length + 3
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
        func outline(from: Double) -> GPath {
            let part = samples.filter { $0.t >= from - 1e-9 }
            guard part.count > 2 else { return GPath() }
            var pts: [Vec2] = []
            if from <= 0 {
                pts.append(snout)
            }
            for s in part.dropLast() { pts.append(s.point + s.normal * s.halfWidth) }
            pts.append(part.last!.point)
            for s in part.dropLast().reversed() { pts.append(s.point - s.normal * s.halfWidth) }
            if from > 0 {
                // The wave front: a soft curve bulging toward the tail.
                let f = part[0]
                let fwd = f.normal.rotated(by: -.pi / 2)
                pts.append(f.point - fwd * (0.25 * f.halfWidth))
            }
            return .smoothClosed(pts)
        }

        func sample(near t: Double) -> Sample {
            samples.min { abs($0.t - t) < abs($1.t - t) }!
        }
    }

    // MARK: Parts

    private func drawShadow(_ shape: Shape, on canvas: GeckoCanvas) {
        let L = shape.L
        let offset = PetPaint.shadowOffset(L)
        let shade = RGBA(0, 0, 0, shadowOpacity)
        var limbs = GPath()
        for leg in shape.legs { limbs = limbs.appending(.polyline([leg.attach, leg.knee, leg.foot])) }
        canvas.stroke(limbs.translated(by: offset), color: shade, width: 0.05 * L)
        var body = shape.outline(from: 0)
        for e in shape.eyes { body = body.appending(.circle(e.center, e.radius * 1.06)) }
        canvas.fill(body.translated(by: offset), color: shade)
    }

    private func drawTongue(_ shape: Shape, look: ChameleonLook, on canvas: GeckoCanvas) {
        guard let target = look.tongueTip, look.tongueOut > 0.01 else { return }
        let L = shape.L
        let root = shape.snout - shape.forward * (0.02 * L)
        let tip = Vec2.lerp(root, target, look.tongueOut)
        canvas.stroke(.polyline([root, tip]), color: tongue, width: 0.022 * L)
        canvas.fill(.circle(tip, 0.026 * L), color: tongueTip)
    }

    /// A tiny fly in the same flat style: a dark body and two pale, beating wings.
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

    /// Legs, body and markings in one palette, from fraction `from` down.
    private func drawBody(_ shape: Shape, palette: ChameleonPalette, from: Double, on canvas: GeckoCanvas, details: Bool) {
        let L = shape.L
        for leg in shape.legs {
            let t = leg.id.isFront ? BodyPlan.shoulderT : BodyPlan.hipT
            guard t >= from else { continue }
            canvas.stroke(.polyline([leg.attach, leg.knee, leg.foot]), color: palette.body, width: 0.04 * L)
            drawFoot(leg, L: L, palette: palette, on: canvas, details: details)
        }
        canvas.fill(shape.outline(from: from), color: palette.body)
        guard details else { return }
        // Casque: a raised plate between the eyes, pointing back over the neck.
        if from <= 0 {
            let a = shape.sample(near: 0.05), b = shape.sample(near: 0.085), tip = shape.sample(near: 0.15)
            let casque = GPath.smoothClosed([
                a.point + a.normal * (a.halfWidth * 0.28),
                b.point + b.normal * (b.halfWidth * 0.42),
                tip.point,
                b.point - b.normal * (b.halfWidth * 0.42),
                a.point - a.normal * (a.halfWidth * 0.28),
            ])
            canvas.fill(casque, color: palette.light)
        }
        // Soft cross-bands: three on the trunk, three on the tail.
        for (t, size) in [(0.23, 1.0), (0.30, 1.0), (0.37, 0.95), (0.56, 0.8), (0.68, 0.75), (0.80, 0.7)] where t >= from {
            let b = shape.sample(near: t)
            let along = b.normal.rotated(by: -.pi / 2).angle
            canvas.fill(.ellipse(center: b.point, rx: 0.013 * L * size, ry: b.halfWidth * 0.62, angle: along),
                        color: palette.markings)
        }
    }

    /// Two-lobed "mitten" feet, the way chameleons grip twigs.
    private func drawFoot(_ leg: GeckoPose.LegPose, L: Double, palette: ChameleonPalette, on canvas: GeckoCanvas, details: Bool) {
        let scale = 1 + 0.22 * leg.lift
        let spread = 0.62 - 0.25 * leg.lift
        for side in [-1.0, 1.0] {
            let dir = leg.toeDirection.rotated(by: side * spread)
            let c = leg.foot + dir * (0.014 * L * scale)
            canvas.fill(.ellipse(center: c, rx: 0.02 * L * scale, ry: 0.0115 * L * scale, angle: dir.angle), color: palette.body)
            if details {
                canvas.fill(.circle(leg.foot + dir * (0.03 * L * scale), 0.0065 * L * scale), color: palette.light)
            }
        }
    }

    /// A turret eye: a big lidded cone with one small amber opening that can
    /// point anywhere, independently of the other eye.
    private func drawEye(_ e: Eye, direction: Vec2, heading: Vec2, palette: ChameleonPalette, on canvas: GeckoCanvas) {
        let r = e.radius
        canvas.fill(.circle(e.center, r * 1.06), color: palette.ring)
        canvas.fill(.circle(e.center, r), color: palette.body)
        // One concentric fold of skin, the turret's only detail.
        canvas.fill(.circle(e.center + direction * (0.18 * r), r * 0.66), color: palette.markings)
        canvas.fill(.circle(e.center + direction * (0.24 * r), r * 0.56), color: palette.body)
        let open = GMath.clamp(e.openness, 0, 1)
        let c = e.center + direction * (0.34 * r)
        let ra = r * 0.36
        canvas.fill(.circle(c, ra * 1.12), color: palette.ring)
        if open > 0.12 {
            canvas.fill(.circle(c, ra * (0.35 + 0.65 * open)), color: iris)
            let pr = ra * GMath.clamp(0.5 * e.pupilScale, 0.28, 0.75) * (0.4 + 0.6 * open)
            canvas.fill(.circle(c + direction * (0.12 * ra), pr), color: pupil)
            if open > 0.55 {
                canvas.fill(.circle(c + Vec2(-0.32, 0.34) * ra, ra * 0.24), color: highlight)
            }
        }
    }
}
