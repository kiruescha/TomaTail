import Foundation

/// What the spider is doing.
public enum SpiderState: String, CaseIterable, Sendable {
    /// Just arrived: walking to the corner it picked.
    case walkToCorner
    /// Laying the web: frame, spokes, then the spiral, from the outside in.
    case building
    /// Sitting in the hub, legs drawn in, half-lidded. The default.
    case waiting
    /// Walking out to fix broken strands (or just checking a spoke).
    case maintenance
    /// Its web got torn: freezes, drops on a dragline, dangles, climbs back.
    case sulk
    /// The pointer lingers at the hub: front legs up, then off to the edge.
    case threat
    /// Its web was wrecked too often (or its window went away): moving house.
    case relocate
}

/// The spider: a patient, slightly grumpy homebody. It picks a corner (a
/// free screen corner, or the top corner of a big window), builds an orb web
/// there in the order real spiders do, then sits in the hub. Once the web is
/// up it only walks along its strands (path following over the strand graph).
///
/// Layers: the spider (moving) in front of its web (fixed, redrawn only when
/// the web changes), plus any old web still fading away.
public final class SpiderPet: Pet {
    public struct Tuning: Sendable {
        /// Speeds in body lengths per second.
        public var walkSpeed = 3.0
        public var travelSpeed = 2.2
        public var laySpeed = 1.3
        public var retreatSpeed = 3.4
        /// Web size: hub to open edge, in body lengths.
        public var webRadius = 4.2
        /// The pointer this close to the waiting spider (body lengths) for
        /// `threatDwell` seconds makes it raise its front legs.
        public var threatRadius = 1.5
        public var threatDwell = 0.45
        /// Webs destroyed this many times within `relocateWindow` seconds: it moves house.
        public var relocateAfter = 3
        public var relocateWindow = 120.0
        /// This many strands broken at once (or the strand it stands on): it sulks.
        public var sulkBreaks = 5
        public init() {}
    }

    public let kind = PetKind.spider
    public let habitat = Habitat.corners
    public var isPaused = false
    public var followsCursor = true
    public var tuning = Tuning()
    /// Multiplies building and repair speed (`--fast-build`, previews).
    public var buildSpeed: Double
    public var painter = SpiderPainter()
    public private(set) var bodyLength: Double
    private var speedMultiplier: Double
    private var displays: [Rect]
    private var rng: SeededRandom
    private var scene: DesktopScene?
    private var windowsOn = false
    public private(set) var time = 0.0

    public private(set) var state: SpiderState = .walkToCorner
    public private(set) var web: WebSimulation?
    public private(set) var site: WebSite?
    private var oldWebs: [(web: WebSimulation, id: String)] = []
    private var webID = "web-0"
    private var webSerial = 0
    private var previousSiteKey: String?

    // Body and movement.
    public private(set) var position: Vec2
    public private(set) var heading = -Double.pi / 2
    private var angularVelocity = 0.0
    public private(set) var speed = 0.0
    private var walkVelocity = Vec2.zero
    public private(set) var gait: SpiderGait
    private struct Spot { var from: Int; var to: Int; var t: Double; var laying: Int? }
    private enum Step { case walk(Int), lay(Int), toNode(Int), pause(Double) }
    private var spot: Spot?
    private var plan: [Step] = []
    private var cruise = 2.2
    private var faceTarget: Vec2?
    private var faceTime = 0.0

    // Animation.
    private var legExtend = 1.0
    private var legRaise = 0.0
    private var breathPhase = 0.0
    private var blinkTimer = 3.0
    private var blinkProgress: Double?
    private var twitchTimer = 4.0
    private var settleTimer = 0.0
    private var gaze = Vec2.zero
    private var openness = 1.0
    private var dangle: (top: Vec2, thread: Bool)?

    // Behaviour bookkeeping.
    private var stateTime = 0.0
    private var phase = 0
    private var phaseTime = 0.0
    private var phaseLength = 1.0
    private var nextMaintenance = 30.0
    private var destructions: [Double] = []
    private var cursor: CursorInput?
    private var lastCursor: Vec2?
    private var cursorDwell = 0.0
    private var cursorAway = 0.0
    private var relocateAfterSulk = false
    private var pose: SpiderPose!
    private var frame = 0

    // Diagnostics (self-test, preview).
    public private(set) var entries: [SpiderState: Int] = [:]
    public private(set) var websBuilt = 0
    public private(set) var lastBuildDuration: Double?
    private var buildStarted: Double?

    public init(length: Double, speedMultiplier: Double = 1, displays: [Rect], start: Vec2?, seed: UInt64 = 1,
                buildSpeed: Double = 1) {
        bodyLength = SpiderPlan.lengthFraction * length
        self.speedMultiplier = speedMultiplier
        self.displays = displays.isEmpty ? [Rect(x: 0, y: 0, width: 1440, height: 900)] : displays
        self.buildSpeed = buildSpeed
        rng = SeededRandom(seed: seed)
        position = start ?? self.displays[0].center
        gait = SpiderGait(feet: Array(repeating: start ?? .zero, count: 8))
        gait = SpiderGait(feet: idealFeet())
        entries[.walkToCorner] = 1
        pose = makePose()
    }

    // MARK: Pet

    public var focus: Vec2 { position }
    public var currentPose: SpiderPose { pose }
    public var statusLabel: String { state.rawValue }

    public func configure(length: Double, speedMultiplier: Double) {
        self.speedMultiplier = speedMultiplier
        let L = SpiderPlan.lengthFraction * length
        guard abs(L - bodyLength) > 0.01 else { return }
        bodyLength = L
        gait = SpiderGait(feet: idealFeet())
        // A web made for the old size doesn't fit: build a new one in the same place.
        if let site, web != nil { moveHouse(to: site) }
        pose = makePose()
    }

    public func setDisplays(_ areas: [Rect]) {
        guard !areas.isEmpty else { return }
        displays = areas
        if case .screen(let c)? = site?.base.kind, !areas.contains(where: { $0.insetBy(-2).contains(c) }) {
            startRelocate()
        }
        if !areas.contains(where: { $0.contains(position) }) {
            position = World(areas: areas).nearestValidPoint(to: position, margin: bodyLength)
            gait = SpiderGait(feet: idealFeet())
        }
    }

    /// A homebody: it stays on its own desktop with its web.
    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool { false }

    public var activity: PetActivity {
        let L = bodyLength
        // 60 fps for quick moves, a wobbling or falling web, dangling and the
        // threat display; 30 fps for the slow, steady walk of laying silk.
        let webMoving = (web.map { !$0.isAsleep && !$0.held && $0.lastMaxMove > 0.05 } ?? false) || !oldWebs.isEmpty
        if speed > 1.6 * L || dangle != nil || webMoving || abs(angularVelocity) > 2 || (state == .threat && phase == 0) {
            return .active
        }
        if speed > 0.02 * L || gait.legs.contains(where: { !$0.isPlanted }) || abs(angularVelocity) > 0.02
            || !plan.isEmpty || state == .threat || blinkProgress != nil || legRaise > 0.01 {
            return .gentle
        }
        return .calm
    }

    public var layers: [PetLayer] {
        let pose = pose!, painter = painter
        var out = [PetLayer(id: "spider", kind: .moving, bounds: pose.bounds, drawLayer: spiderLayer, version: frame,
                            paint: { painter.paint(pose, on: $0) })]
        for (w, id) in [(web, webID)] + oldWebs.map({ ($0.web as WebSimulation?, $0.id) }) {
            guard let w, let b = w.bounds else { continue }
            out.append(PetLayer(id: id, kind: .fixed, bounds: b, drawLayer: drawLayer(for: w.base), version: w.version,
                                paint: { WebPainter.paint(w, on: $0) }))
        }
        return out
    }

    /// The window the web hangs in (the window tracker re-reads it every frame while it moves).
    public var homeSurface: Surface {
        if let id = site?.base.windowID { return .window(id) }
        return .desktop
    }

    public var webBounds: Rect? { web?.bounds }
    public var webComplete: Bool { web.map { $0.isComplete && !$0.held } ?? false }
    public var hubPosition: Vec2? { web.map { $0.position($0.hub) } }

    public var selfTestReport: String {
        let w = web
        let entries = SpiderState.allCases.map { "\($0.rawValue) \(self.entries[$0] ?? 0)" }.joined(separator: ", ")
        return String(format: "spider: L %.0f pt, webs built %d, last build %@, web %d/%d strands intact, %d particles, breaks %d, asleep %@\n",
                      bodyLength, websBuilt, lastBuildDuration.map { String(format: "%.0f s", $0) } ?? "-",
                      w?.intactCount ?? 0, w?.strands.count ?? 0, w?.particles.count ?? 0, w?.totalBreaks ?? 0,
                      (w?.isAsleep ?? false) ? "yes" : "no")
            + "spider entries: " + entries + (site.map { "\nhome: \($0.key)" } ?? "")
    }

    // MARK: Frame

    public func update(dt rawDt: Double, context: PetContext) {
        let dt = min(max(rawDt, 0), 0.1)
        if !context.displays.isEmpty { displays = context.displays }
        scene = context.scene
        windowsOn = context.scene != nil
        cursor = followsCursor ? context.cursor : nil
        var sweep: CursorSweep?
        if let c = cursor, dt > 0 {
            if let last = lastCursor { sweep = CursorSweep(from: last, to: c.position, dt: dt) }
            lastCursor = c.position
        } else {
            lastCursor = nil
        }
        web?.step(dt: dt, scene: scene, cursor: isPaused ? nil : sweep)
        for o in oldWebs { o.web.step(dt: dt, scene: scene) }
        oldWebs.removeAll { $0.web.bounds == nil }
        defer {
            pose = makePose()
            frame &+= 1
        }
        guard !isPaused, dt > 0 else { return }
        time += dt
        react()
        think(dt)
        var remaining = dt
        while remaining > 1e-6 {
            let h = min(remaining, 1.0 / 60)
            move(h)
            remaining -= h
        }
        animate(dt)
    }

    // MARK: Behaviour

    private func enter(_ s: SpiderState) {
        state = s
        stateTime = 0
        phase = 0
        phaseTime = 0
        entries[s, default: 0] += 1
    }

    private func setPhase(_ p: Int, length: Double = 1) {
        phase = p
        phaseTime = 0
        phaseLength = length
    }

    private func face(_ p: Vec2, for seconds: Double) {
        faceTarget = p
        faceTime = seconds
    }

    /// Responds to strands that broke this frame.
    private func react() {
        guard let web else { return }
        if web.isUnpinned {
            homeLost()
            return
        }
        let breaks = web.lastBreaks.filter { $0.cause != .faded }
        guard let first = breaks.first else { return }
        let s = web.strands[first.strand]
        face((web.particles[s.a].position + web.particles[s.b].position) / 2, for: 2.5)
        guard [.building, .waiting, .maintenance, .threat].contains(state) else { return }
        let destroyed = web.isDestroyed
        if destroyed { destructions.append(time) }
        if destroyed || breaks.count >= tuning.sulkBreaks || standingOnBrokenStrand() {
            startSulk()
        } else if state == .waiting || state == .threat {
            nextMaintenance = min(nextMaintenance, time + rng.range(2, 5))
        }
    }

    /// The strand under the spider broke, or the piece it is on came loose.
    private func standingOnBrokenStrand() -> Bool {
        guard let s = spot, let web else { return false }
        if web.particles[s.from].alive && !web.attached(s.from) { return true }
        guard s.from != s.to, s.laying == nil else { return false }
        return !web.neighbours[s.from].contains { web.other($0, from: s.from) == s.to && web.strands[$0].isIntact }
    }

    private func think(_ dt: Double) {
        stateTime += dt
        phaseTime += dt
        faceTime -= dt
        senseCursor(dt)
        switch state {
        case .walkToCorner, .relocate:
            if web == nil { pickSite() }
            if plan.isEmpty, web != nil {
                enter(.building)
                buildStarted = time
            }
        case .building, .maintenance:
            buildStep()
        case .waiting:
            waitStep()
        case .threat:
            threatStep()
        case .sulk:
            sulkStep()
        }
    }

    private func senseCursor(_ dt: Double) {
        let L = bodyLength
        guard let c = cursor else { cursorDwell = 0; cursorAway += dt; return }
        let d = c.position.distance(to: position)
        if d < tuning.threatRadius * L && c.speed < 4 * L { cursorDwell += dt } else { cursorDwell = max(0, cursorDwell - 2 * dt) }
        if d > 3 * L { cursorAway += dt } else { cursorAway = 0 }
        // It turns to face a pointer moving close by (when it isn't busy).
        if d < 2.5 * L, c.isMoving, state == .waiting || state == .threat { face(c.position, for: 1.2) }
    }

    /// Picks a corner and plans the web. The walk starts at the first anchor.
    private func pickSite() {
        let R = tuning.webRadius * bodyLength
        var excluding: Set<String> = []
        if state == .relocate, let k = previousSiteKey { excluding.insert(k) }
        let sites = CornerFinder.sites(displays: displays, scene: scene, radius: R, near: position,
                                       excluding: excluding, rng: &rng)
        guard let s = sites.first else { return }
        makeWeb(at: s)
    }

    private func makeWeb(at s: WebSite) {
        let R = tuning.webRadius * bodyLength
        let layout = WebLayout.corner(inward: s.base.inward, radius: R, rng: &rng)
        site = s
        webSerial += 1
        webID = "web-\(webSerial)"
        let w = WebSimulation(layout: layout, base: s.base, origin: s.base.origin(in: scene) ?? s.origin, scale: bodyLength)
        web = w
        spot = nil
        plan = [.toNode(w.strands[0].a)]
        cruise = tuning.walkSpeed
    }

    private func buildStep() {
        guard let web, plan.isEmpty else { return }
        cruise = tuning.travelSpeed * buildSpeed
        if let s = web.toDo.first {
            let st = web.strands[s]
            let here = currentNode()
            if here == st.a || here == st.b {
                plan = [.lay(s)]
                return
            }
            var target = st.a
            if web.attached(st.b) && !web.attached(st.a) {
                target = st.b
            } else if web.attached(st.a) && web.attached(st.b), let h = here {
                let da = web.path(from: h, to: st.a)?.count ?? 999, db = web.path(from: h, to: st.b)?.count ?? 999
                if db < da { target = st.b }
            }
            plan = travel(to: target) + [.lay(s)]
            // A short breather before each new spoke.
            if st.kind == .radial, target == web.hub, state == .building {
                plan.insert(.pause(rng.range(0.2, 0.6) / buildSpeed), at: 0)
            }
            return
        }
        if web.held {
            web.release()
            websBuilt += 1
            lastBuildDuration = buildStarted.map { time - $0 }
        }
        if currentNode() == web.hub {
            enter(.waiting)
            nextMaintenance = time + rng.range(20, 45)
        } else {
            plan = travel(to: web.hub)
        }
    }

    private func waitStep() {
        guard let web else { return }
        guard plan.isEmpty else { return }
        if currentNode() != web.hub {
            plan = travel(to: web.hub)
            return
        }
        if cursorDwell > tuning.threatDwell {
            enter(.threat)
            setPhase(0, length: rng.range(1.1, 1.6))
            if let c = cursor { face(c.position, for: 3) }
            return
        }
        guard time >= nextMaintenance else { return }
        nextMaintenance = time + rng.range(25, 60)
        if !web.toDo.isEmpty {
            enter(.maintenance)
        } else if rng.chance(0.55) {
            // Checks on a spoke: out to the frame and back.
            let ends = web.particles.indices.filter { i in
                web.attached(i) && web.particles[i].design.distance(to: web.particles[web.hub].design) > 0.8 * tuning.webRadius * bodyLength
                    && web.neighbours[i].contains(where: web.isWalkable)
            }
            if let end = ends.randomElement(using: &rng) {
                cruise = tuning.travelSpeed
                plan = travel(to: end) + [.pause(rng.range(0.8, 2.0))]
            }
        }
    }

    private func threatStep() {
        guard let web else { enter(.waiting); return }
        let L = bodyLength
        let near = cursor.map { $0.position.distance(to: position) < 2.2 * L } ?? false
        switch phase {
        case 0:  // front legs up, facing the pointer
            if let c = cursor { face(c.position, for: 0.5) }
            guard phaseTime > phaseLength else { return }
            if near {
                // Off to the edge of the web, as far from the pointer as it can get.
                let from = cursor?.position ?? position
                let ends = web.particles.indices.filter { web.particles[$0].isAnchor && web.attached($0) }
                if let end = ends.max(by: { web.position($0).distance(to: from) < web.position($1).distance(to: from) }) {
                    cruise = tuning.retreatSpeed
                    plan = travel(to: end)
                    setPhase(1)
                } else {
                    setPhase(2)
                }
            } else {
                enter(.waiting)
            }
        case 1:
            if plan.isEmpty { setPhase(2) }
        case 2:  // sulks at the edge until the pointer has been gone a while
            if let c = cursor { face(c.position, for: 0.5) }
            if phaseTime > 3, cursorAway > 2.5 {
                cruise = tuning.travelSpeed
                plan = travel(to: web.hub)
                setPhase(3)
            }
        default:
            if plan.isEmpty {
                enter(.waiting)
                nextMaintenance = time + rng.range(4, 10)
            }
        }
    }

    private func startSulk() {
        enter(.sulk)
        setPhase(0, length: relocateAfterSulk ? 0.15 : rng.range(0.6, 1.0))
        plan = []
    }

    private func sulkStep() {
        let L = bodyLength
        switch phase {
        case 0:  // freeze
            guard phaseTime > phaseLength else { return }
            spot = nil
            plan = []
            dangle = (position, !relocateAfterSulk)
            setPhase(1, length: relocateAfterSulk ? 0.6 : 0.9)
        case 1:  // drop on a dragline (or just fall, if its window went away)
            guard let d = dangle else { return }
            let bottom = (displays.first { $0.contains(d.top) }?.minY ?? -1e9) + 0.8 * L
            let depth = min(2.4 * L, max(0, d.top.y - bottom))
            position = Vec2(d.top.x, d.top.y - depth * GMath.easeInOut(min(1, phaseTime / phaseLength)))
            if phaseTime > phaseLength { setPhase(2, length: rng.range(1.5, 2.5)) }
        case 2:  // dangle
            guard let d = dangle else { return }
            let bottomY = position.y
            let sway = sin(phaseTime * 2.3) * 0.12 * L * exp(-0.5 * phaseTime)
            position = Vec2(d.top.x + sway, bottomY)
            guard phaseTime > phaseLength else { return }
            if relocateAfterSulk {
                dangle = nil
                relocateAfterSulk = false
                startRelocate()
            } else {
                setPhase(3, length: 1.2)
            }
        case 3:  // climb back up
            guard let d = dangle else { return }
            let y0 = position.y
            position = Vec2(GMath.lerp(position.x, d.top.x, 0.1), GMath.lerp(y0, d.top.y, min(1, phaseTime / phaseLength)))
            if phaseTime > phaseLength { setPhase(4) }
        default:  // back to work
            dangle = nil
            destructions.removeAll { time - $0 > tuning.relocateWindow }
            if destructions.count >= tuning.relocateAfter {
                startRelocate()
                return
            }
            if let web, let n = web.nearestNode(to: position), web.position(n).distance(to: position) < 1.5 * L {
                plan = [.toNode(n)]
            }
            enter(web?.held == false ? .maintenance : .building)
        }
    }

    /// Its window closed (or was minimised): the web falls, so does the spider, and it moves house.
    private func homeLost() {
        guard state != .sulk || !relocateAfterSulk else { return }
        if state == .walkToCorner || state == .relocate || spot == nil {
            startRelocate()
        } else {
            relocateAfterSulk = true
            startSulk()
        }
    }

    private func startRelocate() {
        previousSiteKey = site?.key
        destructions = []
        if let w = web {
            w.dissolve()
            oldWebs.append((w, webID))
        }
        web = nil
        site = nil
        spot = nil
        plan = []
        dangle = nil
        enter(.relocate)
    }

    /// Builds a new web at `s` (after a size change).
    private func moveHouse(to s: WebSite) {
        if let w = web {
            w.dissolve()
            oldWebs.append((w, webID))
        }
        spot = nil
        dangle = nil
        makeWeb(at: s)
        enter(.walkToCorner)
    }

    // MARK: Moving

    private func currentNode() -> Int? {
        guard let s = spot, s.from == s.to else { return nil }
        return s.from
    }

    /// Steps to node `n`: along walkable strands when there is a path, otherwise straight there.
    private func travel(to n: Int) -> [Step] {
        guard let web else { return [] }
        if let s = spot {
            if s.from == s.to {
                if s.from == n { return [] }
                if let p = web.path(from: s.from, to: n) { return p.dropFirst().map { .walk($0) } }
                return [.toNode(n)]
            }
            // Mid-strand: first to the nearer end (abandoning a strand being laid).
            if s.t < 0.5 { spot = Spot(from: s.to, to: s.from, t: 1 - s.t, laying: nil) } else { spot?.laying = nil }
            let end = spot!.to
            var steps: [Step] = [.walk(end)]
            if end != n {
                if let p = web.path(from: end, to: n) { steps += p.dropFirst().map { .walk($0) } } else { steps.append(.toNode(n)) }
            }
            return steps
        }
        return [.toNode(n)]
    }

    private func spotPoint(_ s: Spot) -> Vec2 {
        guard let web else { return position }
        return Vec2.lerp(web.position(s.from), web.position(s.to), s.t)
    }

    private func move(_ h: Double) {
        let L = bodyLength
        // Carried by the web (it wobbles, or its window moves).
        if let s = spot {
            let p0 = spotPoint(s)
            let carry = p0 - position
            if carry.lengthSquared > 0 {
                gait.translate(by: carry)
                position = p0
            }
        }
        let carried = position
        defer { walkVelocity = (position - carried) / h }
        if dangle != nil {
            speed = 0
            turn(toward: -.pi / 2, h)
            return
        }
        guard let step = plan.first else {
            speed = max(0, speed - 14 * L * h)
            let idle = faceTime > 0 ? faceTarget.map { ($0 - position).angle } : (state == .waiting ? -.pi / 2 : nil)
            if let a = idle { turn(toward: a, h) } else { angularVelocity *= max(0, 1 - 10 * h) }
            return
        }
        let mult = speedMultiplier
        switch step {
        case .pause(let d):
            speed = max(0, speed - 14 * L * h)
            angularVelocity *= max(0, 1 - 10 * h)
            if d - h <= 0 { plan.removeFirst() } else { plan[0] = .pause(d - h) }
        case .walk(let n):
            guard web != nil else { plan.removeAll(); return }
            guard var s = spot else { plan[0] = .toNode(n); return }
            if s.from == s.to {
                if s.from == n { plan.removeFirst(); return }
                s = Spot(from: s.from, to: n, t: 0, laying: nil)
            } else if s.to != n {
                plan[0] = .walk(s.to)
                plan.insert(.walk(n), at: 1)
                return
            }
            spot = s
            if advance(h, cruise: cruise * mult) {
                spot = Spot(from: n, to: n, t: 0, laying: nil)
                plan.removeFirst()
            }
        case .lay(let st):
            guard let web else { plan.removeAll(); return }
            if spot?.laying != st {
                guard let here = currentNode(), web.strands[st].a == here || web.strands[st].b == here else {
                    plan.removeFirst()
                    return
                }
                spot = Spot(from: here, to: web.other(st, from: here), t: 0, laying: st)
            }
            if advance(h, cruise: tuning.laySpeed * buildSpeed * mult) {
                let to = spot!.to
                web.lay(st)
                spot = Spot(from: to, to: to, t: 0, laying: nil)
                plan.removeFirst()
            }
        case .toNode(let n):
            guard let web else { plan.removeAll(); return }
            spot = nil
            let speedHere = state == .walkToCorner || state == .relocate ? tuning.walkSpeed : cruise
            if moveFree(toward: web.position(n), cruise: speedHere * mult, h) {
                spot = Spot(from: n, to: n, t: 0, laying: nil)
                plan.removeFirst()
            }
        }
    }

    /// Moves along the current strand. Returns true on arrival.
    private func advance(_ h: Double, cruise: Double) -> Bool {
        guard var s = spot else { return true }
        let a = spotPointEnd(s.from), b = spotPointEnd(s.to)
        let dir = b - a
        let len = max(dir.length, 0.5)
        let alignment = turn(toward: dir.angle, h)
        let target = cruise * bodyLength * alignment
        speed = GMath.clamp(target, speed - 14 * bodyLength * h, speed + 10 * bodyLength * h)
        s.t += speed * h / len
        let arrived = s.t >= 1
        s.t = min(s.t, 1)
        spot = s
        position = Vec2.lerp(a, b, s.t)
        return arrived
    }

    private func spotPointEnd(_ i: Int) -> Vec2 { web?.position(i) ?? position }

    /// Walks straight toward `target` (off the web). Returns true on arrival.
    private func moveFree(toward target: Vec2, cruise: Double, _ h: Double) -> Bool {
        let d = target - position
        let dist = d.length
        if dist < 0.5 { position = target; return true }
        let alignment = turn(toward: d.angle, h)
        let L = bodyLength
        let arrival = GMath.clamp(dist / (0.5 * L), 0.25, 1)
        let goal = cruise * L * alignment * arrival
        speed = GMath.clamp(goal, speed - 14 * L * h, speed + 10 * L * h)
        let stepLen = min(speed * h, dist)
        position += d / dist * stepLen
        return stepLen >= dist - 1e-9
    }

    /// Turns toward `angle` (a critically damped spring). Returns how well it
    /// is aligned (0…1): spiders pivot on the spot before they set off.
    @discardableResult
    private func turn(toward angle: Double, _ h: Double) -> Double {
        let err = GMath.wrapAngle(angle - heading)
        let w = 13.0
        angularVelocity += (w * w * err - 2 * w * angularVelocity) * h
        angularVelocity = GMath.clamp(angularVelocity, -9, 9)
        heading = GMath.wrapAngle(heading + angularVelocity * h)
        let c = cos(GMath.wrapAngle(angle - heading))
        return GMath.clamp((c - 0.3) / 0.7, 0, 1)
    }

    // MARK: Animation

    private func animate(_ dt: Double) {
        let L = bodyLength
        let resting = (state == .waiting || (state == .threat && phase == 2)) && plan.isEmpty && speed < 0.05 * L
        let extend = dangle != nil ? 0.62 : (resting ? 0.8 : 1.0)
        legExtend = GMath.damp(legExtend, extend, rate: 4, dt: dt)
        legRaise = GMath.damp(legRaise, state == .threat && phase == 0 ? 1 : 0, rate: 9, dt: dt)
        breathPhase += dt * 2 * .pi * (resting ? 0.28 : 0.5)

        // Half-lidded and grumpy when waiting; wide open when threatened.
        let lids: Double = switch state {
        case .threat: 1
        case .sulk: 0.55
        case .waiting: 0.8
        default: 0.92
        }
        openness = GMath.damp(openness, lids, rate: 5, dt: dt)
        blinkTimer -= dt
        if let b = blinkProgress {
            blinkProgress = b + dt / 0.16
            if blinkProgress! >= 1 { blinkProgress = nil }
        } else if blinkTimer <= 0 {
            blinkProgress = 0
            blinkTimer = rng.range(2.5, 6)
        }
        let look = faceTarget.flatMap { faceTime > 0 ? ($0 - position).normalized() : nil } ?? Vec2.fromAngle(heading) * 0.3
        gaze = GMath.damp(gaze, look, rate: 8, dt: dt)

        // An occasional leg twitch while it waits.
        if resting {
            twitchTimer -= dt
            if twitchTimer <= 0 {
                let i = Int.random(in: 0..<8, using: &rng)
                gait.twitch(i, offset: Vec2.fromAngle(rng.range(0, 2 * .pi)) * (0.09 * L))
                twitchTimer = rng.range(2.5, 7)
                settleTimer = rng.range(0.6, 1.4)
            }
        }
        if settleTimer > 0 {
            settleTimer -= dt
            if settleTimer <= 0 { gait.settle() }
        }

        if dangle != nil {
            gait.hold(feet: idealFeet())
        } else {
            gait.update(dt: dt, ideal: idealFeet(), velocity: walkVelocity, length: L,
                        attach: (0..<8).map(attachPoint), reach: (0..<8).map(legReach))
        }
    }

    // MARK: Pose

    private var forward: Vec2 { Vec2.fromAngle(heading) }
    private var cephCenter: Vec2 { position + forward * (SpiderPlan.cephCenter * bodyLength) }

    private func attachPoint(_ i: Int) -> Vec2 {
        let k = i % 4, side = i < 4 ? 1.0 : -1.0
        let a = side * SpiderPlan.attachAngle[k]
        let rx = SpiderPlan.cephRx * bodyLength, ry = SpiderPlan.cephRy * bodyLength
        let r = rx * ry / ((ry * cos(a)) * (ry * cos(a)) + (rx * sin(a)) * (rx * sin(a))).squareRoot()
        return cephCenter + forward.rotated(by: a) * (0.8 * r)
    }

    private func legReach(_ i: Int) -> Double {
        (SpiderPlan.upper + SpiderPlan.lower) * SpiderPlan.footReach[i % 4] * bodyLength * 0.98
    }

    private func idealFeet() -> [Vec2] {
        let L = bodyLength, h = forward, c = cephCenter
        return (0..<8).map { i in
            let k = i % 4, side = i < 4 ? 1.0 : -1.0
            var foot = c + h.rotated(by: side * SpiderPlan.footAngle[k]) * (SpiderPlan.footReach[k] * L * legExtend)
            if k == 0 && legRaise > 0 {
                // Front legs up and forward: a "stay back" display.
                let up = c + h * (1.0 * L) + h.perpendicular * (side * 0.5 * L)
                foot = Vec2.lerp(foot, up, legRaise)
            } else if k == 1 && legRaise > 0 {
                foot = foot + h * (0.15 * L * legRaise)
            }
            return foot
        }
    }

    private func makePose() -> SpiderPose {
        let L = bodyLength, h = forward, c = cephCenter
        let breathe = 0.025 * sin(breathPhase)
        let abdomen = position - h * ((-SpiderPlan.abdomenCenter + 0.012 * sin(breathPhase)) * L)
        let legs = gait.legs.map { leg -> SpiderPose.LegPose in
            let i = leg.index, k = leg.pair
            let a = attachPoint(i)
            // Knees bend up and outward, away from the body. Seen from above
            // a raised knee is foreshortened: it shows only part of its
            // sideways offset, so the legs radiate cleanly instead of crossing.
            let side = i < 4 ? 1.0 : -1.0
            let hint = (a - c).normalized() + h.perpendicular * (0.5 * side)
            let reach = SpiderPlan.footReach[k] * L
            let full = LimbIK.joint(root: a, end: leg.foot, upper: SpiderPlan.upper * reach, lower: SpiderPlan.lower * reach, bendHint: hint)
            let line = leg.foot - a
            let along = GMath.clamp((full - a).dot(line) / max(line.lengthSquared, 1e-9), 0.2, 0.8)
            let onLine = a + line * along
            let knee = onLine + (full - onLine) * 0.42
            let lift = k == 0 ? max(leg.lift, legRaise) : leg.lift
            return .init(attach: a, knee: knee, foot: leg.foot, lift: lift)
        }
        let blink = blinkProgress.map { 1 - sin(.pi * $0) } ?? 1
        let open = openness * blink
        let wide = 1 + 0.12 * legRaise
        let p = h.perpendicular
        var eyes: [GeckoPose.EyePose] = []
        for side in [1.0, -1.0] {
            let r = SpiderPlan.bigEyeRadius * L * wide
            eyes.append(.init(center: c + h * (0.115 * L) + p * (side * 0.085 * L), radius: r,
                              pupilOffset: gaze * (r * 0.38), openness: open, pupilScale: 1 - 0.3 * legRaise))
        }
        for side in [1.0, -1.0] {
            let r = SpiderPlan.smallEyeRadius * L
            eyes.append(.init(center: c + h * (0.045 * L) + p * (side * 0.172 * L), radius: r,
                              pupilOffset: gaze * (r * 0.3), openness: open, pupilScale: 1))
        }
        let spinnerets = abdomen - h * (SpiderPlan.abdomenRx * L * 0.92)
        var threads: [(Vec2, Vec2)] = []
        if let s = spot, s.laying != nil, let web { threads.append((web.position(s.from), spinnerets)) }
        if let d = dangle, d.thread { threads.append((d.top, spinnerets)) }
        return SpiderPose(length: L, position: position, heading: h, cephCenter: c,
                          cephRadii: Vec2(SpiderPlan.cephRx * L, SpiderPlan.cephRy * L),
                          abdomenCenter: abdomen,
                          abdomenRadii: Vec2(SpiderPlan.abdomenRx * L * (1 + breathe), SpiderPlan.abdomenRy * L * (1 + breathe)),
                          legs: legs, eyes: eyes, threads: threads)
    }

    // MARK: Layers

    private func drawLayer(for base: WebBase) -> DrawLayer {
        guard windowsOn, let scene else { return .top }
        switch base.kind {
        case .screen:
            return scene.windows.isEmpty ? .top : .desktop
        case .window(let id):
            guard let i = scene.index(of: id) else { return .desktop }
            return i == 0 ? .top : .above(id)
        }
    }

    private var spiderLayer: DrawLayer {
        guard windowsOn, let scene else { return .top }
        if let site {
            if let id = site.base.windowID, spot == nil, dangle == nil,
               !(scene.window(id)?.frame.contains(position) ?? false) {
                return scene.windows.isEmpty ? .top : .desktop
            }
            return drawLayer(for: site.base)
        }
        return scene.windows.isEmpty ? .top : .desktop
    }

    // MARK: Tools

    /// Finishes the current web at once and sits in the hub (previews, tests).
    public func finishWebInstantly() {
        if web == nil { pickSite() }
        guard let web else { return }
        for s in web.toDo { web.lay(s) }
        web.release()
        websBuilt += 1
        plan = []
        spot = Spot(from: web.hub, to: web.hub, t: 0, laying: nil)
        position = web.position(web.hub)
        heading = -.pi / 2
        gait = SpiderGait(feet: idealFeet())
        enter(.waiting)
        nextMaintenance = time + 30
        pose = makePose()
    }
}
