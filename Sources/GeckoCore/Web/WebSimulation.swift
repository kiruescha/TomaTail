import Foundation

/// What a web hangs from: a screen corner, or a corner of a window (which
/// moves with the window and disappears with it).
public struct WebBase: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A corner of a display's usable area. Never moves.
        case screen(corner: Vec2)
        /// A top corner of a window, just below its title bar.
        case window(UInt32)
    }

    public var kind: Kind
    /// (±1, ±1): which way is into the web from the corner (top-left: (+1, -1)).
    public var inward: Vec2

    public init(_ kind: Kind, inward: Vec2) {
        self.kind = kind
        self.inward = inward
    }

    /// Room left for a window's title bar above a web in its top corner.
    public static let titleBar = 30.0

    /// The corner point a window-based web is built in.
    public static func corner(of frame: Rect, inward: Vec2) -> Vec2 {
        Vec2(inward.x > 0 ? frame.minX : frame.maxX,
             inward.y < 0 ? frame.maxY - titleBar : frame.minY)
    }

    /// Where the corner is now; nil when its window isn't in the scene.
    public func origin(in scene: DesktopScene?) -> Vec2? {
        switch kind {
        case .screen(let c): return c
        case .window(let id): return scene?.window(id).map { Self.corner(of: $0.frame, inward: inward) }
        }
    }

    public var windowID: UInt32? {
        if case .window(let id) = kind { return id }
        return nil
    }
}

/// A pointer movement over one frame, for tearing and pushing the web.
public struct CursorSweep: Sendable, Equatable {
    public var from: Vec2
    public var to: Vec2
    /// Seconds the movement took (the frame time).
    public var dt: Double
    public init(from: Vec2, to: Vec2, dt: Double) { self.from = from; self.to = to; self.dt = dt }
    public var speed: Double { dt > 0 ? from.distance(to: to) / dt : 0 }
}

/// An orb web as a Verlet cloth: particles joined by distance constraints
/// (strands). Pure Swift, no AppKit.
///
/// x_new = x + (x − x_prev)·d + g·dt², then a few relaxation passes pull
/// every intact strand back toward its rest length. A strand snaps when it
/// is stretched past `maxStrain`, or when a fast pointer cuts across it.
/// Particles left without strands fade out; pieces no longer attached to any
/// anchor fall and fade. Anchors are pinned to the base (a screen corner or
/// a window corner) and follow it every step; when the window goes away they
/// let go and the web collapses.
///
/// While the spider is building, the web is `held`: every particle sits at
/// its designed spot (moving rigidly with the base), so a half-built web
/// doesn't sag. It is released when the build is done, or when anything tears it.
public final class WebSimulation {
    public struct Tuning: Sendable {
        /// Velocity kept per step (the d in the Verlet update).
        public var damping = 0.98
        /// Downward pull, points/s². Small: a web is light.
        public var gravity = 140.0
        public var relaxationPasses = 4
        /// A strand snaps when stretched this much past its rest length (fraction).
        public var maxStrain = 0.6
        /// How hard a compressed strand pushes back (0: rope, 1: rod).
        public var compressionStiffness = 0.5
        /// Pointer speed that cuts strands, in body lengths of the spider per second.
        public var cutSpeed = 10.0
        /// Slower pointers push particles within this radius (body lengths).
        public var pushRadius = 0.35
        /// Fraction of a base's movement applied to the whole web at once; the
        /// rest it catches up with through the strands (a wobble).
        public var carryFraction = 0.85
        /// Seconds for a loose particle to fade away.
        public var fadeTime = 1.8
        /// Seconds of no movement before the simulation sleeps.
        public var sleepAfter = 2.0
        /// A window must be missing this long before its anchors let go (a
        /// desktop switch or a slow scan can hide it for a moment).
        public var missingGrace = 0.75
        public init() {}
    }

    public struct Particle: Sendable {
        public var position: Vec2
        public var previous: Vec2
        /// Designed position relative to the base corner.
        public var design: Vec2
        /// Designed as a wall anchor.
        public var isAnchor: Bool
        /// Held in place by the base right now.
        public var pinned: Bool
        /// Part of the web (built, not yet faded away).
        public var alive: Bool
        /// 1 normally, falls to 0 as a loose particle fades.
        public var opacity: Double
        /// No longer attached to any anchor (or to any strand): fading.
        public var loose: Bool
    }

    public struct Strand: Sendable {
        public var a: Int
        public var b: Int
        /// Current rest length. A freshly laid strand starts as long as the
        /// gap it spans and tightens to `designRest` (the spider reels it in).
        public var rest: Double
        public var designRest: Double
        public var kind: StrandKind
        public var built = false
        public var broken = false
        public var isIntact: Bool { built && !broken }
    }

    /// Why strands broke in a step.
    public enum BreakCause: Sendable, Equatable { case cut, strain, window, faded }

    public let base: WebBase
    public var tuning: Tuning
    /// Spider body length: the pointer speeds and radii scale with it.
    public let scale: Double
    public let hub: Int
    public let layout: WebLayout
    public private(set) var particles: [Particle] = []
    public private(set) var strands: [Strand] = []
    /// Built strands that hold each particle (intact or not).
    public private(set) var neighbours: [[Int]] = []
    /// See the type comment.
    public private(set) var held = true
    public private(set) var isAsleep = false
    /// Bumped whenever the drawing changes.
    public private(set) var version = 0
    /// The base's corner as last seen.
    public private(set) var origin: Vec2
    /// The base window is gone: everything has let go.
    public private(set) var isUnpinned = false
    /// Strands broken in the last step, and why.
    public private(set) var lastBreaks: [(strand: Int, cause: BreakCause)] = []
    /// Totals (self-test).
    public private(set) var totalBreaks = 0

    private var stillTime = 0.0
    private var pendingBreaks: [(strand: Int, cause: BreakCause)] = []
    /// Largest particle move in the last step (diagnostics).
    public private(set) var lastMaxMove = 0.0
    private var accumulator = 0.0
    private var missingTime = 0.0
    private var lastWindows: [UInt32: Rect] = [:]
    private static let fixedDt = 1.0 / 60.0

    public init(layout: WebLayout, base: WebBase, origin: Vec2, scale: Double, tuning: Tuning = Tuning()) {
        self.layout = layout
        self.base = base
        self.origin = origin
        self.scale = scale
        self.tuning = tuning
        hub = layout.hub
        particles = layout.design.indices.map { i in
            let p = origin + layout.design[i]
            return Particle(position: p, previous: p, design: layout.design[i], isAnchor: layout.isAnchor[i],
                            pinned: layout.isAnchor[i], alive: false, opacity: 1, loose: false)
        }
        strands = layout.strands.map { s in
            // A touch shorter than designed, so the finished web is taut.
            let rest = layout.design[s.a].distance(to: layout.design[s.b]) * 0.995
            return Strand(a: s.a, b: s.b, rest: rest, designRest: rest, kind: s.kind)
        }
        neighbours = Array(repeating: [], count: particles.count)
        for (i, s) in strands.enumerated() {
            neighbours[s.a].append(i)
            neighbours[s.b].append(i)
        }
    }

    // MARK: Queries

    /// Where particle `i` is, or would be if it were (re)built.
    public func position(_ i: Int) -> Vec2 {
        particles[i].alive ? particles[i].position : origin + particles[i].design
    }

    public var builtCount: Int { strands.reduce(0) { $0 + ($1.built ? 1 : 0) } }
    public var intactCount: Int { strands.reduce(0) { $0 + ($1.isIntact ? 1 : 0) } }
    /// Every strand is built and none is broken.
    public var isComplete: Bool { strands.allSatisfy(\.isIntact) }
    /// Built strands that are broken (damage to repair).
    public var damaged: [Int] { strands.indices.filter { strands[$0].built && strands[$0].broken } }
    /// Strands still to lay, in build order: never built, or broken.
    public var toDo: [Int] { strands.indices.filter { !strands[$0].isIntact } }

    /// Can the spider walk along this strand?
    public func isWalkable(_ s: Int) -> Bool {
        let st = strands[s]
        return st.isIntact && particles[st.a].alive && particles[st.b].alive
            && !particles[st.a].loose && !particles[st.b].loose
    }

    /// The other end of strand `s` from particle `i`.
    public func other(_ s: Int, from i: Int) -> Int { strands[s].a == i ? strands[s].b : strands[s].a }

    /// Particles still attached to an anchor through intact strands.
    public func attached(_ i: Int) -> Bool { particles[i].alive && !particles[i].loose }

    /// Most of the web is gone: the hub has come loose, or under half of what was built is left.
    public var isDestroyed: Bool {
        let built = builtCount
        guard built > 0 else { return false }
        return !attached(hub) || Double(intactCount) < 0.55 * Double(built)
    }

    /// The area the web covers, padded for its shadow; nil when nothing is built.
    public var bounds: Rect? {
        let pts = particles.filter(\.alive).map(\.position)
        guard let b = Rect.bounding(pts) else { return nil }
        let pad = 0.03 * scale + 4
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }

    /// The designed area (finished web), relative to the current origin.
    public var designBounds: Rect {
        Rect.bounding(particles.map { origin + $0.design }) ?? Rect(x: origin.x, y: origin.y, width: 1, height: 1)
    }

    /// Strands to draw: both ends alive. Opacity is the fainter end's.
    public func visibleStrands() -> [(a: Vec2, b: Vec2, opacity: Double)] {
        var out: [(Vec2, Vec2, Double)] = []
        out.reserveCapacity(strands.count)
        for s in strands where s.isIntact && particles[s.a].alive && particles[s.b].alive {
            out.append((particles[s.a].position, particles[s.b].position, min(particles[s.a].opacity, particles[s.b].opacity)))
        }
        return out
    }

    /// Nearest walkable particle to `p` (nil when nothing can be walked on).
    public func nearestNode(to p: Vec2) -> Int? {
        var best: Int?, bestD = Double.infinity
        for i in particles.indices where attached(i) && neighbours[i].contains(where: isWalkable) {
            let d = particles[i].position.distance(to: p)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Shortest path along walkable strands (Dijkstra; ~150 nodes). Includes
    /// both ends; nil when `goal` can't be reached.
    public func path(from start: Int, to goal: Int) -> [Int]? {
        if start == goal { return [start] }
        let n = particles.count
        var dist = Array(repeating: Double.infinity, count: n)
        var prev = Array(repeating: -1, count: n)
        var done = Array(repeating: false, count: n)
        dist[start] = 0
        for _ in 0..<n {
            var u = -1, best = Double.infinity
            for i in 0..<n where !done[i] && dist[i] < best { best = dist[i]; u = i }
            guard u >= 0 else { break }
            if u == goal { break }
            done[u] = true
            for s in neighbours[u] where isWalkable(s) {
                let v = other(s, from: u)
                let d = dist[u] + particles[u].position.distance(to: particles[v].position)
                if d < dist[v] { dist[v] = d; prev[v] = u }
            }
        }
        guard dist[goal].isFinite else { return nil }
        var path = [goal]
        while path.last! != start { path.append(prev[path.last!]) }
        return path.reversed()
    }

    // MARK: Building and repair

    /// Lays (or re-lays) strand `s`: dead ends come back at their designed
    /// spot, and the strand pulls toward its rest length.
    public func lay(_ s: Int) {
        for i in [strands[s].a, strands[s].b] where !particles[i].alive || particles[i].loose {
            if !particles[i].alive || particles[i].opacity < 0.5 {
                let p = origin + particles[i].design
                particles[i].position = p
                particles[i].previous = p
            }
            particles[i].alive = true
            particles[i].opacity = 1
            particles[i].loose = false
            particles[i].pinned = particles[i].isAnchor && !isUnpinned
        }
        strands[s].built = true
        strands[s].broken = false
        let gap = particles[strands[s].a].position.distance(to: particles[strands[s].b].position)
        strands[s].rest = max(strands[s].designRest, gap)
        updateConnectivity()
        wake()
    }

    /// The finished web hangs free (the spider stops holding it in shape).
    public func release() {
        guard held else { return }
        held = false
        wake()
    }

    /// The spider gives up on this web: everything fades away.
    public func dissolve() {
        for i in particles.indices where particles[i].alive { particles[i].loose = true }
        held = false
        wake()
    }

    /// Breaks one strand (tests, the preview tool).
    public func cut(_ s: Int, cause: BreakCause = .cut) {
        guard strands[s].isIntact else { return }
        strands[s].broken = true
        totalBreaks += 1
        pendingBreaks.append((s, cause))  // reported by the next step
        updateConnectivity()
        wake()
    }

    public func wake() {
        isAsleep = false
        stillTime = 0
        version &+= 1
    }

    // MARK: Simulation

    /// Advances the web. `scene` gives window positions (nil: window
    /// interaction is off; a window base then stays where it was).
    public func step(dt: Double, scene: DesktopScene?, cursor: CursorSweep? = nil) {
        lastBreaks = pendingBreaks
        pendingBreaks = []
        let previousOrigin = origin
        updateBase(dt: dt, scene: scene)
        let moved = origin - previousOrigin
        if moved.lengthSquared > 1e-6 {
            if held {
                for i in particles.indices where particles[i].alive {
                    particles[i].position += moved
                    particles[i].previous += moved
                }
            } else {
                // The web travels with its window, lagging a little behind.
                let carry = moved * tuning.carryFraction
                for i in particles.indices where particles[i].alive && !particles[i].pinned {
                    particles[i].position += carry
                    particles[i].previous += carry
                }
            }
            wake()
        }
        if let scene { sweepWindows(scene) }
        if let cursor { interact(cursor) }
        if !lastBreaks.isEmpty {
            held = false
            updateConnectivity()
        }

        guard !isAsleep else { return }
        if held {
            fade(dt)
            return
        }
        accumulator = min(accumulator + dt, 4 * Self.fixedDt)
        var maxMove = 0.0
        while accumulator >= Self.fixedDt {
            accumulator -= Self.fixedDt
            tighten(Self.fixedDt)
            let before = particles.map(\.position)
            integrate(Self.fixedDt)
            relax()
            checkStrain()
            // Net movement after relaxation (gravity alone moves every
            // particle a little each step before the strands pull it back).
            for i in particles.indices where particles[i].alive {
                maxMove = max(maxMove, (particles[i].position - before[i]).lengthSquared)
            }
        }
        if !lastBreaks.isEmpty { updateConnectivity() }
        let fading = fade(dt)
        lastMaxMove = maxMove.squareRoot()
        // Redraw only for visible movement (a twentieth of a point per step).
        if lastMaxMove > 0.05 || !lastBreaks.isEmpty { version &+= 1 }
        stillTime = lastMaxMove < 0.01 && !fading ? stillTime + dt : 0
        if stillTime > tuning.sleepAfter { isAsleep = true }
    }

    private func updateBase(dt: Double, scene: DesktopScene?) {
        guard !isUnpinned else { return }
        if let o = base.origin(in: scene) {
            missingTime = 0
            origin = o
        } else if scene != nil, base.windowID != nil {
            missingTime += dt
            if missingTime > tuning.missingGrace { unpinAll() }
        }
        for i in particles.indices where particles[i].pinned {
            let p = origin + particles[i].design
            particles[i].previous = p
            particles[i].position = p
        }
    }

    /// The base window is gone: every anchor lets go and the web falls.
    public func unpinAll() {
        isUnpinned = true
        held = false
        for i in particles.indices { particles[i].pinned = false }
        updateConnectivity()
        wake()
    }

    /// Freshly laid strands shorten toward their designed length.
    private func tighten(_ dt: Double) {
        for s in strands.indices where strands[s].isIntact && strands[s].rest > strands[s].designRest {
            strands[s].rest = max(strands[s].designRest, strands[s].rest - max(0.8 * strands[s].designRest, 20) * dt)
            stillTime = 0
        }
    }

    /// Verlet integration of the free particles.
    private func integrate(_ dt: Double) {
        let g = Vec2(0, -tuning.gravity * dt * dt)
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            let p = particles[i]
            let next = p.position + (p.position - p.previous) * tuning.damping + g
            particles[i].previous = p.position
            particles[i].position = next
        }
    }

    /// Pulls every intact strand toward its rest length.
    private func relax() {
        for _ in 0..<tuning.relaxationPasses {
            for s in strands.indices where strands[s].isIntact {
                let a = strands[s].a, b = strands[s].b
                guard particles[a].alive, particles[b].alive else { continue }
                let wa = particles[a].pinned ? 0.0 : 1.0, wb = particles[b].pinned ? 0.0 : 1.0
                guard wa + wb > 0 else { continue }
                let delta = particles[b].position - particles[a].position
                let d = delta.length
                guard d > 1e-9 else { continue }
                var diff = (d - strands[s].rest) / d
                if diff < 0 { diff *= tuning.compressionStiffness }
                let corr = delta * diff
                particles[a].position += corr * (wa / (wa + wb))
                particles[b].position -= corr * (wb / (wa + wb))
            }
        }
    }

    private func checkStrain() {
        for s in strands.indices where strands[s].isIntact {
            let a = strands[s].a, b = strands[s].b
            guard particles[a].alive, particles[b].alive else { continue }
            let d = particles[a].position.distance(to: particles[b].position)
            if (d - strands[s].rest) / strands[s].rest > tuning.maxStrain { breakStrand(s, cause: .strain) }
        }
    }

    private func breakStrand(_ s: Int, cause: BreakCause) {
        strands[s].broken = true
        lastBreaks.append((s, cause))
        totalBreaks += 1
    }

    /// A fast pointer cuts every strand it crosses; a slow one drags the
    /// nearby particles along a little (the web stretches and wobbles).
    private func interact(_ c: CursorSweep) {
        guard c.from != c.to, let b = bounds, b.insetBy(-tuning.pushRadius * scale).intersects(segment: c.from, c.to) else { return }
        if c.speed > tuning.cutSpeed * scale {
            for s in strands.indices where strands[s].isIntact && particles[strands[s].a].alive && particles[strands[s].b].alive {
                if Geometry.segmentsIntersect(c.from, c.to, particles[strands[s].a].position, particles[strands[s].b].position) {
                    breakStrand(s, cause: .cut)
                }
            }
            wake()
            return
        }
        guard !held else { return }
        let r = tuning.pushRadius * scale
        let move = c.to - c.from
        var pushed = false
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            let d = Geometry.distance(from: particles[i].position, toSegment: c.from, c.to)
            guard d < r else { continue }
            // Dragged along a bit less than the pointer moves, so it slips past,
            // and never further than its strands can stretch without snapping.
            var push = move * (0.85 * (1 - d / r))
            for _ in 0..<4 {
                let p = particles[i].position + push
                let worst = neighbours[i].filter { strands[$0].isIntact && particles[other($0, from: i)].alive }.map { s -> Double in
                    (p.distance(to: particles[other(s, from: i)].position) - strands[s].rest) / strands[s].rest
                }.max() ?? 0
                if worst < 0.5 * tuning.maxStrain { break }
                push = push * 0.5
            }
            particles[i].position += push
            pushed = true
        }
        if pushed { wake() }
    }

    /// A window dragged over one of the web's anchors catches the strands its edges cross.
    private func sweepWindows(_ scene: DesktopScene) {
        var now: [UInt32: Rect] = [:]
        for w in scene.windows { now[w.id] = w.frame }
        defer { lastWindows = now }
        guard case .screen = base.kind, !held || builtCount > 0 else { return }
        for w in scene.windows {
            guard let old = lastWindows[w.id], old != w.frame,
                  old.origin.distance(to: w.frame.origin) > 0.5 else { continue }
            let f = w.frame
            let overAnchor = particles.contains { $0.alive && $0.pinned && f.insetBy(-1).contains($0.position) }
            guard overAnchor else { continue }
            let corners = [Vec2(f.minX, f.minY), Vec2(f.maxX, f.minY), Vec2(f.maxX, f.maxY), Vec2(f.minX, f.maxY)]
            for s in strands.indices where strands[s].isIntact && particles[strands[s].a].alive && particles[strands[s].b].alive {
                let p = particles[strands[s].a].position, q = particles[strands[s].b].position
                for e in 0..<4 where Geometry.segmentsIntersect(corners[e], corners[(e + 1) % 4], p, q) {
                    breakStrand(s, cause: .window)
                    break
                }
            }
        }
    }

    /// Marks particles that are no longer attached to any anchor (or that
    /// lost every strand) as loose: they fall and fade.
    private func updateConnectivity() {
        var reached = Array(repeating: false, count: particles.count)
        var queue: [Int] = []
        for i in particles.indices where particles[i].alive && particles[i].pinned
            && neighbours[i].contains(where: { strands[$0].isIntact }) {
            reached[i] = true
            queue.append(i)
        }
        // While held (building), the spider holds the web: the hub counts as attached.
        if held, particles[hub].alive { reached[hub] = true; queue.append(hub) }
        while let u = queue.popLast() {
            for s in neighbours[u] where strands[s].isIntact {
                let v = other(s, from: u)
                if particles[v].alive && !reached[v] { reached[v] = true; queue.append(v) }
            }
        }
        for i in particles.indices where particles[i].alive {
            let loose = !reached[i]
            if loose != particles[i].loose {
                particles[i].loose = loose
                if !loose { particles[i].opacity = 1 }
            }
        }
    }

    /// Fades loose particles; a faded one is gone, with its strands.
    /// Returns true while anything is fading.
    @discardableResult
    private func fade(_ dt: Double) -> Bool {
        var fading = false
        for i in particles.indices where particles[i].alive && particles[i].loose {
            fading = true
            particles[i].opacity -= dt / tuning.fadeTime
            if particles[i].opacity <= 0 {
                particles[i].alive = false
                particles[i].opacity = 0
                for s in neighbours[i] where strands[s].isIntact { strands[s].broken = true }
            }
        }
        if fading { version &+= 1 }
        return fading
    }
}

/// Small 2D geometry helpers.
public enum Geometry {
    /// True when segments p1–p2 and q1–q2 cross (touching counts).
    public static func segmentsIntersect(_ p1: Vec2, _ p2: Vec2, _ q1: Vec2, _ q2: Vec2) -> Bool {
        let r = p2 - p1, s = q2 - q1
        let denom = r.cross(s)
        let qp = q1 - p1
        if abs(denom) < 1e-12 {
            // Parallel: only collinear overlap counts.
            guard abs(qp.cross(r)) < 1e-9 else { return false }
            let rr = r.dot(r)
            guard rr > 1e-12 else { return p1.distance(to: q1) < 1e-9 }
            let t0 = qp.dot(r) / rr, t1 = t0 + s.dot(r) / rr
            return max(t0, t1) >= 0 && min(t0, t1) <= 1
        }
        let t = qp.cross(s) / denom
        let u = qp.cross(r) / denom
        return t >= 0 && t <= 1 && u >= 0 && u <= 1
    }

    public static func distance(from p: Vec2, toSegment a: Vec2, _ b: Vec2) -> Double {
        let ab = b - a
        let l2 = ab.lengthSquared
        guard l2 > 1e-12 else { return p.distance(to: a) }
        let t = GMath.clamp((p - a).dot(ab) / l2, 0, 1)
        return p.distance(to: a + ab * t)
    }
}

extension Rect {
    /// True when the segment a–b touches this rectangle.
    public func intersects(segment a: Vec2, _ b: Vec2) -> Bool {
        if contains(a) || contains(b) { return true }
        let c = [Vec2(minX, minY), Vec2(maxX, minY), Vec2(maxX, maxY), Vec2(minX, maxY)]
        return (0..<4).contains { Geometry.segmentsIntersect(a, b, c[$0], c[($0 + 1) % 4]) }
    }
}
