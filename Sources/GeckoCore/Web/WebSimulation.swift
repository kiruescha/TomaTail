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

/// A corner web as a soft body: particles joined by strands, solved with
/// XPBD (extended position-based dynamics) at a fixed 120 Hz, drawn from
/// positions interpolated between steps so motion never depends on the
/// frame rate. Pure Swift, no AppKit.
///
/// - Strands are distance constraints with very low compliance (spokes and
///   edge threads stiffer than capture threads), so silk never stretches
///   like rubber.
/// - An intact web keeps its built shape (its pre-tension): every particle is
///   drawn back to its designed spot by a soft, near critically damped pull.
///   A poke ripples and settles in well under a second without buzzing, a
///   window web trails its window with a damped lag, and a web left alone is
///   pixel-still (it snaps to rest and sleeps). Gravity acts only on damaged
///   or loose silk, so the scallops' sag is the built shape, not droop.
/// - A strand snaps when a fast pointer crosses it, or when it would have to
///   correct too much in one step (a window yanked away). Broken ends recoil
///   a little, then hang and swing gently; pieces cut off from every anchor
///   fall and fade.
/// - Anchors (the corner, the edge threads) are pinned to the base and follow
///   it, interpolated across the frame. When the base window goes away they
///   let go and the web falls and fades.
///
/// While the spider is building, the web is `held`: every particle sits at
/// its designed spot (moving rigidly with the base). It is released when the
/// build is done, or when anything tears it.
public final class WebSimulation {
    public struct Tuning: Sendable {
        /// Fixed simulation step.
        public var stepRate = 120.0
        public var iterations = 12
        /// XPBD compliance (m/N-like units, scaled to points): stiff spokes, softer capture threads.
        public var spokeCompliance = 2e-7
        public var captureCompliance = 2e-5
        /// Time constant of the pull back to the built shape (s), and velocity
        /// damping per second, together close to critical damping.
        public var shapeTime = 0.11
        public var damping = 16.0
        /// Damping and gravity for damaged or loose silk (it swings, then hangs).
        public var looseDamping = 1.6
        public var gravity = 320.0
        /// A strand snaps when stretched this much past its length (fraction)…
        public var maxStrain = 0.6
        /// …or when one step has to pull its ends together by more than this (body lengths).
        public var breakCorrection = 0.3
        /// Pointer speed that cuts strands (body lengths per second).
        public var cutSpeed = 16.0
        /// Slower pointers push particles within this radius (body lengths).
        public var pushRadius = 0.5
        /// Speed broken ends spring back at (body lengths per second).
        public var recoil = 1.2
        /// How fast silk is reeled in or pulled back into shape (body lengths per second).
        public var reelSpeed = 2.5
        /// Seconds for a loose particle to fade away.
        public var fadeTime = 1.8
        /// Below this speed (points/s) for `sleepAfter` seconds, the web snaps to rest and sleeps.
        public var sleepSpeed = 0.6
        public var sleepAfter = 0.4
        /// A window must be missing this long before its anchors let go.
        public var missingGrace = 0.75
        public init() {}
    }

    public struct Particle: Sendable {
        public var position: Vec2
        /// Position at the previous fixed step (drawing interpolates between the two).
        public var previous: Vec2
        public var velocity = Vec2.zero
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
        /// No longer attached to any anchor: falling and fading.
        public var loose: Bool
        /// Next to a broken strand (or loose): hangs under gravity instead of keeping its shape.
        public var damaged = false
    }

    public struct Strand: Sendable {
        public var a: Int
        public var b: Int
        /// Current rest length: a re-laid strand starts as long as the gap it
        /// spans and is reeled in to `designRest`.
        public var rest: Double
        public var designRest: Double
        public var kind: StrandKind
        public var built = false
        public var broken = false
        public var isIntact: Bool { built && !broken }
        var lambda = 0.0
    }

    /// Why strands broke in a step.
    public enum BreakCause: Sendable, Equatable { case cut, strain, window, faded }

    public let base: WebBase
    public var tuning: Tuning
    /// Spider body length: pointer speeds and radii scale with it.
    public let scale: Double
    public let hub: Int
    public let layout: WebLayout
    public private(set) var particles: [Particle] = []
    public private(set) var strands: [Strand] = []
    /// Strands at each particle.
    public private(set) var neighbours: [[Int]] = []
    public private(set) var held = true
    public private(set) var isAsleep = false
    /// Bumped whenever the drawing changes.
    public private(set) var version = 0
    /// The base's corner as last seen.
    public private(set) var origin: Vec2
    public private(set) var isUnpinned = false
    /// Strands broken in the last step, and why.
    public private(set) var lastBreaks: [(strand: Int, cause: BreakCause)] = []
    public private(set) var totalBreaks = 0
    /// Fastest particle in the last frame (points/s; diagnostics, tests).
    public private(set) var maxSpeed = 0.0
    /// Largest particle move in the last frame (points).
    public private(set) var lastMaxMove = 0.0
    /// Kinetic energy (sum of v², unit masses) after the last frame.
    public private(set) var kineticEnergy = 0.0

    private var stillTime = 0.0
    private var accumulator = 0.0
    private var alpha = 1.0
    private var missingTime = 0.0
    private var lastWindows: [UInt32: Rect] = [:]
    private var pendingBreaks: [(strand: Int, cause: BreakCause)] = []
    private var strandIndex: [Int: Int] = [:]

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
            let d = layout.design[s.a].distance(to: layout.design[s.b])
            return Strand(a: s.a, b: s.b, rest: d, designRest: d, kind: s.kind)
        }
        neighbours = Array(repeating: [], count: particles.count)
        for (i, s) in strands.enumerated() {
            neighbours[s.a].append(i)
            neighbours[s.b].append(i)
            strandIndex[Self.key(s.a, s.b)] = i
        }
    }

    private static func key(_ a: Int, _ b: Int) -> Int { min(a, b) << 20 | max(a, b) }
    /// The strand joining two particles, if any.
    public func strand(between a: Int, _ b: Int) -> Int? { strandIndex[Self.key(a, b)] }

    // MARK: Queries

    /// Where particle `i` is drawn now (interpolated between fixed steps), or
    /// where it would be if it were (re)built.
    public func position(_ i: Int) -> Vec2 {
        let p = particles[i]
        guard p.alive else { return origin + p.design }
        return Vec2.lerp(p.previous, p.position, alpha)
    }

    public var builtCount: Int { strands.reduce(0) { $0 + ($1.built ? 1 : 0) } }
    public var intactCount: Int { strands.reduce(0) { $0 + ($1.isIntact ? 1 : 0) } }
    public var isComplete: Bool { strands.allSatisfy(\.isIntact) }
    public var damaged: [Int] { strands.indices.filter { strands[$0].built && strands[$0].broken } }
    /// Strands still to lay, in build order: never built, or broken.
    public var toDo: [Int] { strands.indices.filter { !strands[$0].isIntact } }

    public func isWalkable(_ s: Int) -> Bool {
        let st = strands[s]
        return st.isIntact && particles[st.a].alive && particles[st.b].alive
            && !particles[st.a].loose && !particles[st.b].loose
    }

    public func other(_ s: Int, from i: Int) -> Int { strands[s].a == i ? strands[s].b : strands[s].a }

    public func attached(_ i: Int) -> Bool { particles[i].alive && !particles[i].loose }

    /// Most of the web is gone: under 55% of what was built is left.
    public var isDestroyed: Bool {
        let built = builtCount
        guard built > 0 else { return false }
        return (particles[hub].alive && particles[hub].loose) || Double(intactCount) < 0.55 * Double(built)
    }

    /// The area the drawing may cover: the finished web's design area (so the
    /// window keeps one size), grown by anything that has fallen outside it.
    public var bounds: Rect? {
        let pts = particles.indices.filter { particles[$0].alive }.map(position)
        guard !pts.isEmpty else { return nil }
        let pad = 0.03 * scale + 4
        let design = designBounds
        let all = Rect.bounding(pts + [design.origin, Vec2(design.maxX, design.maxY)])!
        return Rect(x: all.minX - pad, y: all.minY - pad, width: all.width + 2 * pad, height: all.height + 2 * pad)
    }

    /// The designed area (finished web), relative to the current origin.
    public var designBounds: Rect {
        Rect.bounding(particles.map { origin + $0.design }) ?? Rect(x: origin.x, y: origin.y, width: 1, height: 1)
    }

    /// The silk to draw: runs of intact strands along each chain (a spoke,
    /// an edge thread, a scallop), with the fainter end's opacity.
    public func visibleChains() -> [(points: [Vec2], kind: StrandKind, opacity: Double)] {
        var out: [([Vec2], StrandKind, Double)] = []
        for chain in layout.chains {
            var run: [Int] = []
            var kind = StrandKind.spiral
            func flush() {
                if run.count > 1 {
                    let o = run.map { particles[$0].opacity }.min() ?? 1
                    out.append((run.map(position), kind, o))
                }
                run = []
            }
            for i in 0..<(chain.count - 1) {
                let a = chain[i], b = chain[i + 1]
                if let s = strand(between: a, b), strands[s].isIntact, particles[a].alive, particles[b].alive {
                    kind = strands[s].kind
                    if run.isEmpty { run = [a] }
                    run.append(b)
                } else {
                    flush()
                }
            }
            flush()
        }
        return out
    }

    /// Strands with both ends alive (tests).
    public func visibleStrands() -> [(a: Vec2, b: Vec2, opacity: Double)] {
        strands.filter { $0.isIntact && particles[$0.a].alive && particles[$0.b].alive }
            .map { (position($0.a), position($0.b), min(particles[$0.a].opacity, particles[$0.b].opacity)) }
    }

    public func nearestNode(to p: Vec2) -> Int? {
        var best: Int?, bestD = Double.infinity
        for i in particles.indices where attached(i) && neighbours[i].contains(where: isWalkable) {
            let d = position(i).distance(to: p)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Shortest path along walkable strands (Dijkstra). Includes both ends.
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
            guard u >= 0, u != goal else { break }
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

    /// Lays (or re-lays) strand `s`. Dead ends come back at their designed spot.
    public func lay(_ s: Int) {
        for i in [strands[s].a, strands[s].b] where !particles[i].alive || particles[i].loose {
            if !particles[i].alive || particles[i].opacity < 0.5 {
                let p = origin + particles[i].design
                particles[i].position = p
                particles[i].previous = p
                particles[i].velocity = .zero
            }
            particles[i].alive = true
            particles[i].opacity = 1
            particles[i].loose = false
            particles[i].pinned = particles[i].isAnchor && !isUnpinned
        }
        strands[s].built = true
        strands[s].broken = false
        strands[s].rest = max(strands[s].designRest, particles[strands[s].a].position.distance(to: particles[strands[s].b].position))
        updateConnectivity()
        wake()
    }

    public func release() {
        guard held else { return }
        held = false
        wake()
    }

    /// The spider gives up on this web: everything fades away.
    public func dissolve() {
        for i in particles.indices where particles[i].alive {
            particles[i].loose = true
            particles[i].pinned = false
        }
        held = false
        wake()
    }

    /// Breaks one strand (tests, the preview tool). Reported by the next step.
    public func cut(_ s: Int, cause: BreakCause = .cut) {
        guard strands[s].isIntact else { return }
        snap(s)
        pendingBreaks.append((s, cause))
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
        let from = origin
        updateBase(dt: dt, scene: scene)
        let to = origin
        if from != to {
            if held {
                for i in particles.indices where particles[i].alive {
                    particles[i].position += to - from
                    particles[i].previous += to - from
                }
                origin = to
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
        // Fixed steps; the base moves smoothly across them.
        let h = 1 / tuning.stepRate
        accumulator = min(accumulator + dt, 6 * h)
        var steps = 0
        let total = Int(accumulator / h)
        let before = particles.map(\.position)
        while accumulator >= h {
            accumulator -= h
            steps += 1
            origin = total > 0 ? Vec2.lerp(from, to, Double(steps) / Double(total)) : to
            substep(h)
        }
        origin = to
        alpha = accumulator / h
        if !lastBreaks.isEmpty { updateConnectivity() }
        let fading = fade(dt)
        var move = 0.0, ke = 0.0, vmax = 0.0
        for i in particles.indices where particles[i].alive {
            move = max(move, (particles[i].position - before[i]).lengthSquared)
            let v2 = particles[i].velocity.lengthSquared
            ke += v2
            vmax = max(vmax, v2)
        }
        lastMaxMove = move.squareRoot()
        maxSpeed = vmax.squareRoot()
        kineticEnergy = ke
        if lastMaxMove > 0.01 || !lastBreaks.isEmpty || fading { version &+= 1 }
        stillTime = maxSpeed < tuning.sleepSpeed && !fading ? stillTime + dt : 0
        if stillTime > tuning.sleepAfter { settle() }
    }

    /// Everything is at rest: intact silk snaps exactly to its shape (no
    /// creeping), and the web sleeps until something wakes it.
    private func settle() {
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            if !particles[i].damaged && !particles[i].loose { particles[i].position = origin + particles[i].design }
            particles[i].previous = particles[i].position
            particles[i].velocity = .zero
        }
        alpha = 1
        maxSpeed = 0
        kineticEnergy = 0
        isAsleep = true
        version &+= 1
    }

    private func substep(_ h: Double) {
        // Pinned anchors follow the base.
        for i in particles.indices where particles[i].pinned {
            particles[i].previous = particles[i].position
            particles[i].position = origin + particles[i].design
        }
        // Predict.
        var start = particles.map(\.position)
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            particles[i].previous = particles[i].position
            var v = particles[i].velocity
            if particles[i].damaged || particles[i].loose { v.y -= tuning.gravity * h }
            particles[i].position += v * h
        }
        for s in strands.indices {
            strands[s].lambda = 0
            if strands[s].rest > strands[s].designRest {
                strands[s].rest = max(strands[s].designRest, strands[s].rest - tuning.reelSpeed * scale * h)
            }
        }
        // Solve: strands (XPBD), then the pull back to the built shape.
        let shapePull = 1 - exp(-h / tuning.shapeTime)
        for _ in 0..<tuning.iterations {
            for s in strands.indices where strands[s].isIntact {
                solve(s, h)
            }
        }
        let maxPull = tuning.reelSpeed * scale * h
        for i in particles.indices where particles[i].alive && !particles[i].pinned && !particles[i].damaged && !particles[i].loose {
            let target = origin + particles[i].design
            var pull = (target - particles[i].position) * shapePull
            // A far-off particle (a repaired, drooping piece) is drawn back at a
            // steady pace, not flung.
            if pull.length > maxPull { pull = pull.normalized() * maxPull }
            particles[i].position += pull
        }
        checkStrain()
        // Velocities from the solved positions, then damping.
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            var v = (particles[i].position - start[i]) / h
            let d = particles[i].damaged || particles[i].loose ? tuning.looseDamping : tuning.damping
            v = v * exp(-d * h)
            if !v.x.isFinite || !v.y.isFinite { v = .zero; particles[i].position = start[i] }
            // Safety net: silk never moves faster than this.
            let cap = 30 * scale
            if v.length > cap { v = v.normalized() * cap }
            particles[i].velocity = v
        }
        start.removeAll()
    }

    /// One XPBD distance constraint.
    private func solve(_ s: Int, _ h: Double) {
        let a = strands[s].a, b = strands[s].b
        guard particles[a].alive, particles[b].alive else { return }
        let wa = particles[a].pinned ? 0.0 : 1.0, wb = particles[b].pinned ? 0.0 : 1.0
        guard wa + wb > 0 else { return }
        let delta = particles[b].position - particles[a].position
        let d = delta.length
        guard d > 1e-9 else { return }
        let c = d - strands[s].rest
        let compliance = strands[s].kind == .spiral ? tuning.captureCompliance : tuning.spokeCompliance
        let at = compliance / (h * h)
        let dl = (-c - at * strands[s].lambda) / (wa + wb + at)
        strands[s].lambda += dl
        let n = delta / d
        particles[a].position -= n * (dl * wa)
        particles[b].position += n * (dl * wb)
        if abs(dl) > tuning.breakCorrection * scale {
            breakStrand(s, cause: .strain)
        }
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
        if held {
            for i in particles.indices where particles[i].pinned {
                particles[i].position = origin + particles[i].design
                particles[i].previous = particles[i].position
            }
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

    private func checkStrain() {
        for s in strands.indices where strands[s].isIntact {
            let a = strands[s].a, b = strands[s].b
            guard particles[a].alive, particles[b].alive else { continue }
            let d = particles[a].position.distance(to: particles[b].position)
            // Stretched past its limit, and by a visible amount (tiny strands
            // near the corner reach a high ratio from a point of lag).
            let stretch = d - strands[s].rest
            if stretch / strands[s].rest > tuning.maxStrain && stretch > 0.15 * scale { breakStrand(s, cause: .strain) }
        }
    }

    private func breakStrand(_ s: Int, cause: BreakCause) {
        guard strands[s].isIntact else { return }
        snap(s)
        lastBreaks.append((s, cause))
    }

    /// Breaks the strand; its ends spring back a little (the released tension).
    private func snap(_ s: Int) {
        strands[s].broken = true
        totalBreaks += 1
        let a = strands[s].a, b = strands[s].b
        let dir = (particles[b].position - particles[a].position).normalized(or: Vec2(1, 0))
        let kick = tuning.recoil * scale
        if !particles[a].pinned { particles[a].velocity -= dir * kick }
        if !particles[b].pinned { particles[b].velocity += dir * kick }
        markDamage()
    }

    /// A fast pointer cuts every strand it crosses; a slower one pushes the
    /// silk aside a little (a soft ripple that settles).
    private func interact(_ c: CursorSweep) {
        guard c.from != c.to, let b = bounds, b.insetBy(-tuning.pushRadius * scale).intersects(segment: c.from, c.to) else { return }
        if c.speed > tuning.cutSpeed * scale {
            for s in strands.indices where strands[s].isIntact && particles[strands[s].a].alive && particles[strands[s].b].alive {
                if Geometry.segmentsIntersect(c.from, c.to, position(strands[s].a), position(strands[s].b)) {
                    breakStrand(s, cause: .cut)
                }
            }
            wake()
            return
        }
        guard !held else { return }
        // The pointer brushes the silk: nearby particles pick up some of its
        // velocity (a soft push), and the web springs back.
        let r = tuning.pushRadius * scale
        let v = (c.to - c.from) / max(c.dt, 1e-3)
        var pushed = false
        for i in particles.indices where particles[i].alive && !particles[i].pinned {
            let d = Geometry.distance(from: particles[i].position, toSegment: c.from, c.to)
            guard d < r else { continue }
            let f = 1 - d / r
            particles[i].velocity = Vec2.lerp(particles[i].velocity, v, 0.6 * f)
            pushed = true
        }
        if pushed { wake() }
    }

    /// A window dragged over one of the web's anchors catches the strands its edges cross.
    private func sweepWindows(_ scene: DesktopScene) {
        var now: [UInt32: Rect] = [:]
        for w in scene.windows { now[w.id] = w.frame }
        defer { lastWindows = now }
        guard case .screen = base.kind, builtCount > 0 else { return }
        for w in scene.windows {
            guard let old = lastWindows[w.id], old.origin.distance(to: w.frame.origin) > 0.5 else { continue }
            let f = w.frame
            guard particles.contains(where: { $0.alive && $0.pinned && f.insetBy(-1).contains($0.position) }) else { continue }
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

    /// Particles next to a broken strand hang under gravity instead of holding their shape.
    private func markDamage() {
        for i in particles.indices {
            particles[i].damaged = neighbours[i].contains { strands[$0].built && strands[$0].broken }
        }
    }

    /// Marks particles no longer attached to any anchor as loose: they fall and fade.
    private func updateConnectivity() {
        markDamage()
        var reached = Array(repeating: false, count: particles.count)
        var queue: [Int] = []
        for i in particles.indices where particles[i].alive && particles[i].pinned
            && neighbours[i].contains(where: { strands[$0].isIntact }) {
            reached[i] = true
            queue.append(i)
        }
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
