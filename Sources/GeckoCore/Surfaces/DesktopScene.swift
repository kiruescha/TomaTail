import Foundation

/// One on-screen application window, in world coordinates (AppKit global, y up).
public struct SceneWindow: Sendable, Equatable {
    /// Window server id, stable while the window exists.
    public var id: UInt32
    public var frame: Rect
    public init(id: UInt32, frame: Rect) { self.id = id; self.frame = frame }
}

/// What a pet can stand on: the desktop (the wall behind everything) or a window.
public enum Surface: Hashable, Sendable {
    case desktop
    case window(UInt32)
}

/// The windows on screen, **front to back**. Species-agnostic: it only
/// answers geometric questions about layers, edges and occlusion.
///
/// Model: the desktop is a wall and windows are plates stacked on it. A pet
/// lives on one surface and is drawn just above it, so windows in front of
/// that surface hide it (it can walk "behind" a window and peek out).
public struct DesktopScene: Sendable, Equatable {
    public var windows: [SceneWindow]
    /// Windows that fill a whole display ("walls", see `withWalls`). They are
    /// in `windows` like any other, but nothing can be behind them: a pet
    /// they cover is on them.
    public var walls: Set<UInt32>
    public init(windows: [SceneWindow] = [], walls: Set<UInt32> = []) { self.windows = windows; self.walls = walls }

    public static let empty = DesktopScene()

    public func index(of id: UInt32) -> Int? { windows.firstIndex { $0.id == id } }
    public func window(_ id: UInt32) -> SceneWindow? { windows.first { $0.id == id } }
    public func contains(_ s: Surface) -> Bool {
        if case .window(let id) = s { return index(of: id) != nil }
        return true
    }

    /// 0 = frontmost window; the desktop is behind every window.
    public func depth(of s: Surface) -> Int {
        switch s {
        case .desktop: return windows.count
        case .window(let id): return index(of: id) ?? windows.count
        }
    }

    public func frame(of s: Surface) -> Rect? {
        if case .window(let id) = s { return window(id)?.frame }
        return nil
    }

    /// The frontmost surface at `p`, considering only layers behind `depth`
    /// (pass nil for all of them).
    public func frontmost(at p: Vec2, behind depth: Int? = nil) -> Surface {
        let start = depth.map { $0 + 1 } ?? 0
        guard start < windows.count else { return .desktop }
        for w in windows[start...] where w.frame.contains(p) { return .window(w.id) }
        return .desktop
    }

    /// Windows in front of `s` (what hides a pet standing on it).
    public func occluders(of s: Surface) -> [Rect] {
        windows.prefix(depth(of: s)).map(\.frame)
    }

    /// True when `p` on surface `s` can be seen (no window in front of `s` covers it).
    public func isVisible(_ p: Vec2, on s: Surface) -> Bool {
        !windows.prefix(depth(of: s)).contains { $0.frame.contains(p) }
    }

    /// Share of `points` on `s` that can be seen.
    public func visibleFraction(_ points: [Vec2], on s: Surface) -> Double {
        guard !points.isEmpty else { return 1 }
        return Double(points.filter { isVisible($0, on: s) }.count) / Double(points.count)
    }

    /// A nearby spot on `s` that can be seen: just outside the edges of the
    /// windows covering `p`, within `maxDistance`. Nil if there's none.
    public func nearestVisiblePoint(to p: Vec2, on s: Surface, margin: Double, maxDistance: Double,
                                    inside world: World) -> Vec2? {
        let front = windows.prefix(depth(of: s)).filter { $0.frame.contains(p) }
        var best: Vec2?, bestD = maxDistance
        for w in front {
            let f = w.frame
            for c in [Vec2(f.minX - margin, p.y), Vec2(f.maxX + margin, p.y),
                      Vec2(p.x, f.minY - margin), Vec2(p.x, f.maxY + margin)] {
                let d = c.distance(to: p)
                guard d < bestD, isVisible(c, on: s), world.contains(c, margin: margin * 0.5) else { continue }
                if case .window(let id) = s, let own = window(id), !own.frame.insetBy(margin * 0.5).contains(c) { continue }
                best = c; bestD = d
            }
        }
        return best
    }

    /// Same window ids in the same order (only frames may have changed).
    public func hasSameWindows(as o: DesktopScene) -> Bool {
        windows.count == o.windows.count && zip(windows, o.windows).allSatisfy { $0.id == $1.id }
    }
}

/// Tracks which surface a pet is on as the scene and the pet change.
/// Species-agnostic: the pet reports an anchor point (where it stands, e.g.
/// its head) and a few body points; the tracker reports what happened.
///
/// Rules:
/// - Walking into a window in front of the current surface climbs onto it,
///   unless `sneaking` (then the pet goes behind it).
/// - Walking off the edge of the current window steps down onto whatever is
///   behind at that point.
/// - A window moved or opened over a pet covers it: it stays where it is.
/// - When its window moves, the pet is carried along; when it disappears
///   (closed, minimised) the pet drops onto the surface behind.
/// - A Space switch (most windows replaced at once) re-seats the pet on the
///   frontmost surface without drama.
public struct SurfaceTracker: Sendable {
    public enum Event: Sendable, Equatable {
        /// The pet's window moved: move the pet by `delta`. `speed` in points per second.
        case carried(delta: Vec2, speed: Double)
        /// The pet's window disappeared; it is now on `onto`.
        case dropped(onto: Surface)
        case climbed(onto: Surface)
        case steppedDown(onto: Surface)
        /// Most windows changed at once (Space switch); re-seated on `onto`.
        case reseated(onto: Surface)
    }

    public private(set) var surface: Surface = .desktop
    /// The surface the pet was on just before stepping down, kept while the
    /// body still overlaps it so the part still on it isn't hidden in a snap.
    public private(set) var straddling: Surface?
    public private(set) var scene = DesktopScene.empty
    private var sinceFrameChange = 0.0
    private var hasScene = false

    public init() {}

    /// Layer the pet is drawn at: just above the frontmost surface its body touches.
    public var drawSurface: Surface {
        guard let s = straddling, scene.depth(of: s) < scene.depth(of: surface) else { return surface }
        return s
    }

    /// Windows in front of the pet's drawing layer.
    public var occluders: [Rect] { scene.occluders(of: drawSurface) }

    /// Feeds a new window list. `dt` is the time since the previous call.
    public mutating func update(scene new: DesktopScene, dt: Double, anchor: Vec2) -> [Event] {
        var events = updateLayers(scene: new, dt: dt, anchor: anchor)
        // Nothing is ever behind a wall: one that now lies over the pet (a
        // window maximised over it, a full-screen app) carries it in front.
        let front = scene.frontmost(at: anchor)
        if case .window(let id) = front, scene.walls.contains(id), scene.depth(of: front) < scene.depth(of: surface) {
            surface = front
            straddling = nil
            events.append(.climbed(onto: front))
        }
        return events
    }

    private mutating func updateLayers(scene new: DesktopScene, dt: Double, anchor: Vec2) -> [Event] {
        sinceFrameChange += dt
        let old = scene
        let first = !hasScene
        hasScene = true
        guard new != old || first else { return [] }
        scene = new
        var events: [Event] = []
        if let s = straddling, !new.contains(s) { straddling = nil }

        // Space switch, or the first scene: re-seat without a fall.
        let oldIDs = Set(old.windows.map(\.id)), newIDs = Set(new.windows.map(\.id))
        let kept = oldIDs.intersection(newIDs).count
        if first || (oldIDs.count >= 2 && Double(kept) < 0.5 * Double(oldIDs.count)) {
            surface = new.frontmost(at: anchor)
            straddling = nil
            sinceFrameChange = 0
            if !first { events.append(.reseated(onto: surface)) }
            return events
        }

        guard case .window(let id) = surface else { return events }
        if let before = old.window(id), let now = new.window(id) {
            let delta = now.frame.origin - before.frame.origin
            if delta.lengthSquared > 1e-6 {
                let speed = delta.length / GMath.clamp(sinceFrameChange, 1.0 / 120, 0.1)
                sinceFrameChange = 0
                events.append(.carried(delta: delta, speed: speed))
            }
        } else {
            // Gone: drop onto what was behind it at that point.
            let oldDepth = old.index(of: id) ?? 0
            let behind = old.windows.dropFirst(oldDepth + 1).first { $0.frame.contains(anchor) && new.index(of: $0.id) != nil }
            surface = behind.map { .window($0.id) } ?? .desktop
            straddling = nil
            events.append(.dropped(onto: surface))
        }
        return events
    }

    /// Call after the pet moved itself from `previous` to `anchor`.
    /// `body` are a few points along the body (for straddling).
    public mutating func moved(from previous: Vec2, to anchor: Vec2, body: [Vec2], sneaking: Bool) -> Event? {
        if let s = straddling, let f = scene.frame(of: s), !body.contains(where: { f.contains($0) }) {
            straddling = nil
        }
        let depth = scene.depth(of: surface)
        // Off the edge of the current window: step down.
        if let f = scene.frame(of: surface), !f.contains(anchor) {
            let was = surface
            surface = scene.frontmost(at: anchor, behind: depth)
            straddling = was
            return .steppedDown(onto: surface)
        }
        // Into a window in front: climb on, unless it was already over us
        // (it moved over the pet) or the pet is sneaking behind it.
        let front = scene.frontmost(at: anchor)
        let wall = { if case .window(let id) = front { return scene.walls.contains(id) } else { return false } }()
        if !sneaking || wall, front != surface, scene.depth(of: front) < depth,
           let f = scene.frame(of: front), !f.contains(previous) || wall {
            surface = front
            return .climbed(onto: front)
        }
        return nil
    }

    /// Window sensing switched off: forget the scene (the next one seats the pet afresh).
    public mutating func reset() {
        self = SurfaceTracker()
    }

    /// Puts the pet on `s` directly (escaping from under a window, tests).
    public mutating func seat(on s: Surface) {
        surface = scene.contains(s) ? s : .desktop
        straddling = nil
    }

    /// Lets go of the current window (shaken off): on to the surface behind.
    public mutating func letGo(anchor: Vec2) -> Surface {
        let was = surface
        surface = scene.frontmost(at: anchor, behind: scene.depth(of: surface))
        straddling = was
        return surface
    }
}

// MARK: Walls and drawing layers (Phase 4 polish)

extension DesktopScene {
    /// The scene for raw windows (front to back), with its "walls" marked.
    ///
    /// A wall is a window that covers a whole display (a full-screen app, or a
    /// window filling the screen). It is a surface like any window (a pet on
    /// it rides it when it is dragged), but nothing can be behind it: a pet it
    /// covers is put on it (`SurfaceTracker.update`), and windows behind it on
    /// its display can't be seen, so they are left out.
    /// - Parameters:
    ///   - displays: the usable area of each display (below the menu bar).
    ///   - tolerance: how much of a display a wall may leave uncovered (points).
    public static func withWalls(_ windows: [SceneWindow], displays: [Rect], tolerance: Double = 2) -> DesktopScene {
        var kept: [SceneWindow] = [], walls: Set<UInt32> = []
        var walled: [Rect] = []  // displays already behind a wall
        for w in windows {
            if walled.contains(where: { w.frame.insetBy(-tolerance).containsRect($0) || $0.insetBy(-tolerance).containsRect(w.frame) }) {
                continue  // behind a wall on its display: invisible
            }
            if let d = displays.first(where: { w.frame.insetBy(-tolerance).containsRect($0.insetBy(tolerance)) }) {
                walls.insert(w.id)
                walled.append(d)
            }
            kept.append(w)
        }
        return DesktopScene(windows: kept, walls: walls)
    }

    /// The same scene with window `id` brought to the front (a click on it
    /// raises it; used to re-layer before the next window list arrives).
    public func raising(_ id: UInt32) -> DesktopScene {
        guard let i = index(of: id), i > 0 else { return self }
        var w = windows
        w.insert(w.remove(at: i), at: 0)
        return DesktopScene(windows: w, walls: walls)
    }
}

/// Where a pet's drawing goes in the window stack, so the window server
/// hides it behind the right windows (pixel-exact, rounded corners and all).
public enum DrawLayer: Hashable, Sendable {
    /// Above every window (it is on the frontmost window, or windows are off).
    case top
    /// Directly above this window: windows in front of it cover the pet.
    case above(UInt32)
    /// On the desktop: behind every window.
    case desktop
    /// Climbing into or out of the notch: above the menu bar, under the notch.
    case menuBar
}

extension SurfaceTracker {
    /// The layer to draw the pet at.
    public var drawLayer: DrawLayer {
        switch drawSurface {
        case .desktop: return scene.windows.isEmpty ? .top : .desktop
        case .window(let id): return scene.index(of: id) == 0 ? .top : .above(id)
        }
    }
}

extension Rect {
    /// True when `o` lies entirely inside this rectangle.
    public func containsRect(_ o: Rect) -> Bool {
        o.minX >= minX && o.maxX <= maxX && o.minY >= minY && o.maxY <= maxY
    }
}

/// Switching desktops (Spaces).
public enum DesktopSwitch {
    /// Which edge a pet walks in from after a desktop switch: the side of the
    /// desktop it just left. A swipe to the next desktop (`direction` +1)
    /// slides the old one out to the left, so it comes in from the left; to
    /// the previous one (-1) from the right. Unknown (0): from the left, as
    /// "next desktop" is the more common swipe.
    public static func entersFromRight(direction: Int) -> Bool { direction < 0 }
}
