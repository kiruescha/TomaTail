import Foundation

/// Restrained palette: a muted sage body, one darker tone for markings,
/// warm amber eyes.
public struct GeckoPalette: Sendable {
    public var body = RGBA(0.56, 0.68, 0.45)
    public var markings = RGBA(0.45, 0.57, 0.36)
    public var toePads = RGBA(0.68, 0.78, 0.56)
    public var eyeRing = RGBA(0.36, 0.46, 0.29)
    public var iris = RGBA(0.94, 0.76, 0.37)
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
            let offset = Vec2(0.012 * L, -0.02 * L)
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
        // Lids close from the snout side and the tail side (top and bottom
        // when the gecko faces up), the way cartoon eyes read best.
        let across = heading.angle + .pi / 2
        let r = e.radius
        let open = GMath.clamp(e.openness, 0, 1)
        // The ring around the eye shrinks a little as the lids close.
        canvas.fill(.circle(e.center, r * (1.06 + 0.08 * open)), color: palette.eyeRing)
        if open > 0.04 {
            canvas.fill(.circle(e.center, r), color: palette.iris)
            // Pupil: follows the gaze but stays inside the iris.
            let pr = r * GMath.clamp(0.56 * e.pupilScale, 0.3, 0.82)
            var off = e.pupilOffset
            if off.length > r - pr { off = off.normalized() * (r - pr) }
            canvas.fill(.circle(e.center + off, pr), color: palette.pupil)
            if open > 0.55 {
                canvas.fill(.circle(e.center + off + Vec2(-0.3, 0.32) * r, r * 0.2), color: palette.highlight)
            }
        }
        if open < 0.98 {
            // Lids in body colour, leaving a lens-shaped opening.
            let rl = r * 1.02
            var lidShape = GPath.circle(e.center, rl)
            if open > 0.04 {
                lidShape = lidShape.appending(.ellipse(center: e.center, rx: rl, ry: rl * open, angle: across, reversed: true))
            }
            canvas.fill(lidShape, color: lid)
            // Nearly shut: the lid seam, a soft arc sagging toward the tail.
            if open < 0.3 {
                let a = Vec2.fromAngle(across) * (r * 0.8)
                let sag = heading * (-r * 0.5 * (1 - open / 0.3 * 0.6))
                var seam = GPath()
                seam.move(e.center - a)
                seam.cubic(e.center - a * 0.45 + sag, e.center + a * 0.45 + sag, e.center + a)
                canvas.stroke(seam, color: palette.eyeRing, width: r * 0.2)
            }
        }
    }
}
