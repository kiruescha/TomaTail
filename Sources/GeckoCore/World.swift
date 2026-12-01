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
