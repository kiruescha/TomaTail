import Foundation

/// A place for a web: a corner of a display, or a top corner of a big window.
public struct WebSite: Sendable, Equatable {
    public var base: WebBase
    /// The corner point when chosen.
    public var origin: Vec2
    /// Tells sites apart (so a spider moving house picks a different one).
    public var key: String
}

/// Picking where to build. Species-agnostic geometry on top of `DesktopScene`.
public enum CornerFinder {
    /// The square a web of `radius` takes up next to its corner.
    public static func footprint(origin: Vec2, inward: Vec2, radius R: Double) -> Rect {
        let s = 1.08 * R
        return Rect(x: inward.x > 0 ? origin.x : origin.x - s, y: inward.y > 0 ? origin.y : origin.y - s, width: s, height: s)
    }

    /// Candidate sites, best first:
    /// 1. free screen corners (no window over the web's footprint), top corners first, nearer ones first;
    /// 2. top corners of big windows (visible, nothing in front over the footprint), front windows first;
    /// 3. any screen corner (the web will be behind windows).
    public static func sites(displays: [Rect], scene: DesktopScene?, radius R: Double, near p: Vec2,
                             excluding: Set<String> = [], rng: inout SeededRandom) -> [WebSite] {
        let windows = scene?.windows ?? []
        var free: [(WebSite, Double)] = [], covered: [(WebSite, Double)] = []
        for d in displays where d.width > 2.2 * R && d.height > 2.0 * R {
            let corners: [(Vec2, Vec2)] = [
                (Vec2(d.minX, d.maxY), Vec2(1, -1)), (Vec2(d.maxX, d.maxY), Vec2(-1, -1)),
                (Vec2(d.minX, d.minY), Vec2(1, 1)), (Vec2(d.maxX, d.minY), Vec2(-1, 1)),
            ]
            for (c, inward) in corners {
                let key = "screen \(Int(c.x)),\(Int(c.y))"
                guard !excluding.contains(key) else { continue }
                let box = footprint(origin: c, inward: inward, radius: R)
                // Top corners first (webs hang), then nearer ones, with a little randomness.
                let score = (inward.y < 0 ? 0 : 1.2) + c.distance(to: p) / max(d.width, d.height) + rng.range(0, 0.5)
                let site = WebSite(base: WebBase(.screen(corner: c), inward: inward), origin: c, key: key)
                // A maximised window (a wall) counts as the desktop: the web goes on it.
                if windows.contains(where: { !(scene?.walls.contains($0.id) ?? false) && $0.frame.intersection(box) != nil }) {
                    covered.append((site, score))
                } else {
                    free.append((site, score))
                }
            }
        }
        var inWindows: [(WebSite, Double)] = []
        for (i, w) in windows.enumerated() where w.frame.width > 1.6 * R && w.frame.height > 1.4 * R + WebBase.titleBar {
            for inward in [Vec2(1, -1), Vec2(-1, -1)] {
                let key = "window \(w.id) \(inward.x > 0 ? "left" : "right")"
                guard !excluding.contains(key) else { continue }
                let c = WebBase.corner(of: w.frame, inward: inward)
                let box = footprint(origin: c, inward: inward, radius: R)
                // Must be on a display and not hidden by a window in front.
                guard displays.contains(where: { $0.insetBy(-2).containsRect(box) }),
                      !windows.prefix(i).contains(where: { $0.frame.intersection(box) != nil }) else { continue }
                let site = WebSite(base: WebBase(.window(w.id), inward: inward), origin: c, key: key)
                inWindows.append((site, Double(i) + c.distance(to: p) / 2000 + rng.range(0, 0.3)))
            }
        }
        func ordered(_ a: [(WebSite, Double)]) -> [WebSite] { a.sorted { $0.1 < $1.1 }.map(\.0) }
        return ordered(free) + ordered(inWindows) + ordered(covered)
    }
}
