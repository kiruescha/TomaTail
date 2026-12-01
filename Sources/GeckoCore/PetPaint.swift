import Foundation

/// Drawing pieces shared by every pet, so they all look like one family:
/// flat fills, no outlines or gradients, the same cartoon eye.
public enum PetPaint {
    public struct EyeColors: Sendable {
        public var ring, iris, pupil, highlight, lid: RGBA
        public init(ring: RGBA, iris: RGBA, pupil: RGBA, highlight: RGBA, lid: RGBA) {
            self.ring = ring; self.iris = iris; self.pupil = pupil; self.highlight = highlight; self.lid = lid
        }
    }

    /// Offset of the flat drop shadow for a body of length `L` (no blur).
    public static func shadowOffset(_ L: Double) -> Vec2 { Vec2(0.012 * L, -0.02 * L) }

    /// The cartoon eye: a dark ring, amber iris, a pupil that follows the gaze,
    /// a highlight, and lids in body colour that close across the heading.
    public static func eye(_ e: GeckoPose.EyePose, heading: Vec2, colors: EyeColors, on canvas: GeckoCanvas) {
        let lid = colors.lid
        // Lids close from the snout side and the tail side (top and bottom
        // when the gecko faces up), the way cartoon eyes read best.
        let across = heading.angle + .pi / 2
        let r = e.radius
        let open = GMath.clamp(e.openness, 0, 1)
        // The ring around the eye shrinks a little as the lids close.
        canvas.fill(.circle(e.center, r * (1.06 + 0.08 * open)), color: colors.ring)
        if open > 0.04 {
            canvas.fill(.circle(e.center, r), color: colors.iris)
            // Pupil: follows the gaze but stays inside the iris.
            let pr = r * GMath.clamp(0.56 * e.pupilScale, 0.3, 0.82)
            var off = e.pupilOffset
            if off.length > r - pr { off = off.normalized() * (r - pr) }
            canvas.fill(.circle(e.center + off, pr), color: colors.pupil)
            if open > 0.55 {
                canvas.fill(.circle(e.center + off + Vec2(-0.3, 0.32) * r, r * 0.2), color: colors.highlight)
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
                canvas.stroke(seam, color: colors.ring, width: r * 0.2)
            }
        }
    }
}
