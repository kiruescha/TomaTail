import Foundation

/// The desktop the gecko can walk on: one rectangle per display.
public struct World: Sendable {
    public var areas: [Rect]
    public init(areas: [Rect]) { self.areas = areas.filter { !$0.isEmpty } }

    public func contains(_ p: Vec2, margin: Double = 0) -> Bool {
        areas.contains { $0.insetBy(margin).contains(p) }
    }

    public func area(containing p: Vec2) -> Rect? { areas.first { $0.contains(p) } }

    /// Nearest point that lies inside some area (inset by `margin`).
    public func nearestValidPoint(to p: Vec2, margin: Double) -> Vec2 {
        var best = p, bestD = Double.infinity
        for a in areas {
            let inset = a.insetBy(min(margin, min(a.width, a.height) / 2 - 1))
            let q = inset.clamp(p)
            let d = q.distance(to: p)
            if d < bestD { bestD = d; best = q }
        }
        return best
    }

    /// True when the straight path a→b never leaves the desktop. Needed for
    /// display arrangements with gaps or L-shapes.
    public func pathIsClear(from a: Vec2, to b: Vec2, margin: Double) -> Bool {
        let steps = max(2, Int(a.distance(to: b) / 12))
        for i in 0...steps where !contains(Vec2.lerp(a, b, Double(i) / Double(steps)), margin: margin) {
            return false
        }
        return true
    }
}

// MARK: Keeping a body on screen (species-agnostic)

extension World {
    /// The usable part of a display, for any Mac (AppKit space, y up):
    /// `visible` is `NSScreen.visibleFrame`, which already leaves out the menu
    /// bar (taller on displays with a camera notch) and the Dock wherever it
    /// is (left, bottom or right; an auto-hiding Dock takes no room). The
    /// safe-area insets (top, left, bottom, right: the notch) are applied too,
    /// in case a display reports one the visible frame doesn't cover. Falls
    /// back to the full frame if that would leave nothing.
    public static func usableArea(frame: Rect, visible: Rect,
                                  safeInsets: (top: Double, left: Double, bottom: Double, right: Double)) -> Rect {
        let i = safeInsets
        let safe = Rect(x: frame.minX + i.left, y: frame.minY + i.bottom,
                        width: frame.width - i.left - i.right, height: frame.height - i.top - i.bottom)
        return visible.intersection(safe) ?? visible.intersection(frame) ?? frame
    }

    /// True when the disc of `radius` around `p` lies on the desktop. Unlike
    /// `contains(_:margin:)` this looks at the union of the displays, so a
    /// point near the seam between two side-by-side displays counts as inside,
    /// while one near the dead zone beside a smaller display doesn't.
    public func containsDisc(_ p: Vec2, radius r: Double) -> Bool {
        guard contains(p) else { return false }
        guard r > 0 else { return true }
        let d = r * 0.7071
        for o in [Vec2(r, 0), Vec2(-r, 0), Vec2(0, r), Vec2(0, -r), Vec2(d, d), Vec2(-d, d), Vec2(d, -d), Vec2(-d, -d)]
        where !contains(p + o) {
            return false
        }
        return true
    }

    /// How far to move a body made of `points` (each needing `radius` of room)
    /// so that it is back on the desktop: the push for the point furthest
    /// out, or nil when every point is on the desktop already.
    public func pushInside(_ points: [Vec2], radius: Double) -> Vec2? {
        var worst: Vec2?
        for p in points where !containsDisc(p, radius: radius) {
            let v = nearestValidPoint(to: p, margin: radius) - p
            if v.lengthSquared > (worst?.lengthSquared ?? 0) { worst = v }
        }
        guard let w = worst, w.lengthSquared > 0.01 else { return nil }
        return w
    }
}
