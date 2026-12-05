import Foundation

/// Restrained palette: a warm orange body (like the painted gecko), one
/// darker tone for markings, golden eyes.
public struct GeckoPalette: Sendable {
    public var body = RGBA(0.91, 0.56, 0.25)
    public var markings = RGBA(0.79, 0.43, 0.17)
    public var toePads = RGBA(0.97, 0.72, 0.46)
    public var eyeRing = RGBA(0.60, 0.32, 0.13)
    public var iris = RGBA(0.98, 0.84, 0.42)
    public var pupil = RGBA(0.11, 0.12, 0.10)
    public var highlight = RGBA(1, 1, 1, 0.9)
    public var shadow = RGBA(0, 0, 0)
    public var shadowOpacity = 0.16
    public init() {}
}

/// Turns a `GeckoPose` into vector shapes. Stateless.
public struct GeckoPainter {
    public enum Style { case full, silhouette(RGBA) }

    public var palette = GeckoPalette()
    public init() {}

    public func paint(_ pose: GeckoPose, on canvas: GeckoCanvas, style: Style = .full) {
        let L = pose.length
        switch style {
        case .silhouette(let c):
            drawShape(pose, on: canvas, color: c, offset: .zero)
            for e in pose.eyes { canvas.fill(.circle(e.center, e.radius * 1.12), color: c) }
        case .full:
            // Flat drop shadow (no blur): lifts the gecko off any wallpaper.
            let offset = PetPaint.shadowOffset(L)
            drawShadow(pose, offset: offset, on: canvas)
            drawShape(pose, on: canvas, color: palette.body, offset: .zero, toePads: palette.toePads)
            drawMarkings(pose, on: canvas)
            for e in pose.eyes { drawEye(e, heading: pose.heading, lid: palette.body, on: canvas) }
        }
    }

    // MARK: Parts

    /// The flat shadow, drawn translucent in two calls without an offscreen
    /// layer (which tripled the cost of a frame): all limbs as one stroke and
    /// body plus eyes as one fill. Within one call overlaps don't darken;
    /// the two calls overlap only where the legs leave the body.
    private func drawShadow(_ pose: GeckoPose, offset: Vec2, on canvas: GeckoCanvas) {
        let L = pose.length
        let shade = palette.shadow.withAlpha(palette.shadowOpacity)
        var limbs = GPath()
        for leg in pose.legs { limbs = limbs.appending(.polyline([leg.attach, leg.knee, leg.foot])) }
        // Round caps stand in for the feet; toe detail is invisible at this offset.
        canvas.stroke(limbs.translated(by: offset), color: shade, width: 0.04 * L)
        var body = outline(pose)  // counter-clockwise, like the eye circles: they merge
        for e in pose.eyes { body = body.appending(.circle(e.center, e.radius * 1.12)) }
        canvas.fill(body.translated(by: offset), color: shade)
    }

    private func drawShape(_ pose: GeckoPose, on canvas: GeckoCanvas, color: RGBA, offset: Vec2, toePads: RGBA? = nil) {
        let L = pose.length
        // Legs first so the body covers the shoulders and hips.
        for leg in pose.legs {
            let limb = GPath.polyline([leg.attach, leg.knee, leg.foot]).translated(by: offset)
            canvas.stroke(limb, color: color, width: 0.034 * L)
            drawFoot(leg, pose: pose, on: canvas, color: color, pads: toePads ?? color, offset: offset)
        }
        canvas.fill(outline(pose).translated(by: offset), color: color)
    }

    private func drawFoot(_ leg: GeckoPose.LegPose, pose: GeckoPose, on canvas: GeckoCanvas,
                          color: RGBA, pads: RGBA, offset: Vec2) {
        let L = pose.length
        // A lifted foot looks slightly bigger and its toes close up; a planted
        // foot splays its toes and presses its pads when gripping.
        let scale = 1 + 0.22 * leg.lift
        let grip = 1 - leg.lift
        let spread = GMath.lerp(0.3, 0.56, pose.toeSpread) * (1 - 0.35 * leg.lift)
        let reach = 1 + 0.08 * pose.toeSpread * grip
        let pad = 0.0105 * L * scale * GMath.lerp(1, pose.padScale, grip)
        let foot = leg.foot + offset
        canvas.fill(.circle(foot, 0.017 * L * scale), color: color)
        for j in -2...2 {
            let dir = leg.toeDirection.rotated(by: Double(j) * spread)
            let tip = foot + dir * (BodyPlan.toeLength * L * scale * reach * (j == 0 ? 1.08 : 1))
            canvas.stroke(.polyline([foot, tip]), color: color, width: 0.012 * L)
            // Adhesive toe pads: the part that "sticks" to surfaces.
            canvas.fill(.circle(tip, pad), color: pads)
        }
    }

    /// Closed body outline: snout, left flank, tail tip, right flank.
    private func outline(_ pose: GeckoPose) -> GPath {
        let s = pose.body
        guard let first = s.first, let last = s.last else { return GPath() }
        var pts: [Vec2] = []
        let forward = first.normal.rotated(by: -.pi / 2)
        pts.append(first.point + forward * (first.halfWidth * 0.9))
        for b in s.dropLast() { pts.append(b.point + b.normal * b.halfWidth) }
        pts.append(last.point)
        for b in s.dropLast().reversed() { pts.append(b.point - b.normal * b.halfWidth) }
        return .smoothClosed(pts)
    }

    /// Soft cross-bands along back and tail: the only surface detail.
    private func drawMarkings(_ pose: GeckoPose, on canvas: GeckoCanvas) {
        let L = pose.length
        for t in [0.235, 0.305, 0.375, 0.52, 0.61, 0.70, 0.79, 0.87] {
            guard let b = pose.body.min(by: { abs($0.t - t) < abs($1.t - t) }) else { continue }
            let along = b.normal.rotated(by: -.pi / 2).angle
            canvas.fill(.ellipse(center: b.point, rx: 0.011 * L, ry: b.halfWidth * 0.58, angle: along),
                        color: palette.markings)
        }
    }

    private func drawEye(_ e: GeckoPose.EyePose, heading: Vec2, lid: RGBA, on canvas: GeckoCanvas) {
        PetPaint.eye(e, heading: heading, colors: .init(ring: palette.eyeRing, iris: palette.iris, pupil: palette.pupil,
                                                        highlight: palette.highlight, lid: lid), on: canvas)
    }
}
