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

    /// Candidate sites, best first: screen corners (of the visible frame,
    /// right under the menu bar), the top-left one first, then top-right,
    /// bottom-left, bottom-right; the display under `near` before the others.
    /// The web is drawn over whatever window covers its corner, so covered
    /// corners are fine. `scene` is only used to skip nothing for now; kept
    /// for window corners (`windowSites`).
    public static func sites(displays: [Rect], scene: DesktopScene?, radius R: Double, near p: Vec2,
                             excluding: Set<String> = [], rng: inout SeededRandom) -> [WebSite] {
        var out: [(WebSite, Double)] = []
        for d in displays where d.width > 1.2 * R && d.height > 1.2 * R {
            let corners: [(Vec2, Vec2, Double)] = [
                (Vec2(d.minX, d.maxY), Vec2(1, -1), 0), (Vec2(d.maxX, d.maxY), Vec2(-1, -1), 1),
                (Vec2(d.minX, d.minY), Vec2(1, 1), 2), (Vec2(d.maxX, d.minY), Vec2(-1, 1), 3),
            ]
            let here = d.contains(p) ? 0.0 : 10.0
            for (c, inward, rank) in corners {
                let key = "screen \(Int(c.x)),\(Int(c.y))"
                guard !excluding.contains(key) else { continue }
                out.append((WebSite(base: WebBase(.screen(corner: c), inward: inward), origin: c, key: key), here + rank))
            }
        }
        if out.isEmpty, let s = windowSites(scene: scene, displays: displays, radius: R, excluding: excluding).first {
            return [s]
        }
        return out.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Top corners of big windows, front windows first (unused by default).
    public static func windowSites(scene: DesktopScene?, displays: [Rect], radius R: Double, excluding: Set<String>) -> [WebSite] {
        let windows = scene?.windows ?? []
        var out: [WebSite] = []
        for (i, w) in windows.enumerated() where w.frame.width > 1.6 * R && w.frame.height > 1.4 * R + WebBase.titleBar {
            for inward in [Vec2(1, -1), Vec2(-1, -1)] {
                let key = "window \(w.id) \(inward.x > 0 ? "left" : "right")"
                guard !excluding.contains(key) else { continue }
                let c = WebBase.corner(of: w.frame, inward: inward)
                let box = footprint(origin: c, inward: inward, radius: R)
                guard displays.contains(where: { $0.insetBy(-2).containsRect(box) }),
                      !windows.prefix(i).contains(where: { $0.frame.intersection(box) != nil }) else { continue }
                out.append(WebSite(base: WebBase(.window(w.id), inward: inward), origin: c, key: key))
            }
        }
        return out
    }
}
