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
        public var retreatSpeed = 2.8
        /// Web size: the longer edge thread, in body lengths.
        public var webRadius = 5.6
        /// How far below its resting spot it hangs on its dragline (body lengths).
        public var hangDepth = 1.7
        /// Its body keeps this far from the walls (body lengths), so it stays on screen.
        public var wallClearance = 0.55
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
    /// Heading and speed come from the gecko's `Locomotion` (eased
    /// acceleration and braking, a critically damped turn), steered toward a
    /// point a little ahead along the path, so corners between strands are
    /// rounded off instead of taken with a stop and a snap.
    private var loco: Locomotion
    public private(set) var heading: Double {
        get { loco.heading }
        set { loco.heading = newValue }
    }
    public var speed: Double { loco.speed }
    private var angularVelocity: Double { loco.angularVelocity }
    /// The abdomen trails the body's turns a little.
    private var abdomenHeading = -Double.pi / 2
    private var walkVelocity = Vec2.zero
    /// Seconds with nothing moving but breathing and blinking.
    private var calmTime = 0.0

    public private(set) var gait: SpiderGait
    private struct Spot { var from: Int; var to: Int; var t: Double; var laying: Int? }
    private enum Step { case walk(Int), lay(Int), toNode(Int), toPoint(Vec2), pause(Double) }
    private var spot: Spot?
    private var plan: [Step] = []
    private var cruise = 2.2
    private var faceTarget: Vec2?
    private var faceTime = 0.0

    // Animation.
    private var legExtend = 1.0
    private var legExtendTarget = 1.0
    private var legRaise = 0.0
    private var breathPhase = 0.0
    private var blinkTimer = 3.0
    private var blinkProgress: Double?
    private var twitchTimer = 4.0
    private var settleTimer = 0.0
    private var gaze = Vec2.zero
    private var openness = 1.0
    private var dangle: (top: Vec2, thread: Bool)?
    private var climbFrom = Vec2.zero
    private var dropFrom = Vec2.zero
    /// Hanging on a dragline below a node of its web: (node, current depth).
    private var hang: (node: Int, depth: Double)?
    /// Climbing back up that dragline.
    private var climbing = false
    private var frameMove = 0.0
    private var framePosition = Vec2.zero
    private var swayPhase = 0.0
    /// Which side each knee bends to (kept until the leg clearly calls for the other).
    private var kneeSide = Array(repeating: 1.0, count: 8)
    private var silkBounds: Rect?

    // Behaviour bookkeeping.
    private var stateTime = 0.0
    private var phase = 0
    private var phaseTime = 0.0
    private var phaseLength = 1.0
    private var nextMaintenance = 30.0
    private var destructions: [Double] = []
    private var recentBreaks: [Double] = []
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
        loco = Locomotion(position: start ?? self.displays[0].center, heading: -.pi / 2)
        gait = SpiderGait(feet: Array(repeating: start ?? .zero, count: 8))
        gait = SpiderGait(feet: idealFeet())
        entries[.walkToCorner] = 1
        blinkTimer = rng.range(1.5, 5)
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

    /// It follows you to the new desktop, like the gecko: the old web stays
    /// behind (its window slides away with the old desktop), the spider walks
    /// in from the side the old desktop left by, picks a corner and builds anew.
    public func desktopSwitched(to area: Rect, fromRight preferRight: Bool) -> Bool {
        let L = bodyLength
        hang = nil
        climbing = false
        web = nil
        oldWebs = []
        site = nil
        spot = nil
        dangle = nil
        relocateAfterSulk = false
        destructions = []
        let y = GMath.clamp(position.y, area.minY + 1.2 * L, max(area.minY + 1.2 * L, area.maxY - 1.2 * L))
        let world = World(areas: displays)
        func blocked(_ right: Bool) -> Bool { world.contains(Vec2(right ? area.maxX + 0.6 * L : area.minX - 0.6 * L, y)) }
        let fromRight = blocked(preferRight) && !blocked(!preferRight) ? !preferRight : preferRight
        let x = fromRight ? area.maxX + 0.3 * L : area.minX - 0.3 * L
        position = Vec2(x, y)
        loco = Locomotion(position: position, heading: fromRight ? .pi : 0)
        abdomenHeading = heading
        gait = SpiderGait(feet: idealFeet())
        enter(.walkToCorner)
        plan = [.toPoint(Vec2(x + (fromRight ? -2 : 2) * L, y))]
        pose = makePose()
        return true
    }

    /// Same pacing as the gecko: 60 fps whenever anything moves (walking,
    /// laying silk, a stepping or twitching leg, a turn, a wobbling web);
    /// 20 fps once only breathing and blinking are left for 2 s.
    public var activity: PetActivity {
        calmTime > 2 ? .calm : .active
    }

    private var isStill: Bool {
        let L = bodyLength
        let webMoving = (web.map { !$0.isAsleep && !$0.held } ?? false) || !oldWebs.isEmpty
        return plan.isEmpty && dangle == nil && !climbing && frameMove < 0.01 && !webMoving && speed < 0.01 * L && abs(angularVelocity) < 0.05
            && gait.legs.allSatisfy(\.isPlanted) && abs(legRaise) < 0.01 && abs(legExtend - legExtendTarget) < 0.01
            && abs(GMath.wrapAngle(abdomenHeading - heading)) < 0.01 && settleTimer <= 0
    }

    public var layers: [PetLayer] {
        let pose = pose!, painter = painter
        var out = [PetLayer(id: "spider", kind: .moving, bounds: pose.bounds, drawLayer: spiderLayer, version: frame,
                            paint: { painter.paint(pose, on: $0) })]
        if let w = web {
            // The silk being laid gets a small layer of its own, between the
            // spider and the web, so the web's (bigger) window isn't redrawn
            // every frame while the spider walks.
            // The silk layer stays while the web exists (no window created
            // and destroyed for every strand), empty while nothing is laid.
            let t = layingThread
            let tb = t.flatMap { Rect.bounding([$0.0, $0.1])?.insetBy(-3) } ?? silkBounds
                ?? Rect(x: position.x, y: position.y, width: 2, height: 2)
            let L = bodyLength
            out.append(PetLayer(id: "silk", kind: .moving, bounds: tb, drawLayer: drawLayer(for: w.base), version: frame,
                                paint: { c in if let t { WebPainter.thread(t.0, t.1, length: L, on: c) } }))
            if let b = w.bounds {
                out.append(PetLayer(id: webID, kind: .fixed, bounds: b, drawLayer: drawLayer(for: w.base), version: w.version,
                                    paint: { WebPainter.paint(w, on: $0) }))
            }
        }
        for (w, id) in oldWebs {
            guard let b = w.bounds else { continue }
            out.append(PetLayer(id: id, kind: .fixed, bounds: b, drawLayer: drawLayer(for: w.base), version: w.version,
                                paint: { WebPainter.paint(w, on: $0) }))
        }
        return out
    }

    /// On a dragline (hanging below its web, or dropped in a sulk).
    public var isOnDragline: Bool { hang != nil || dangle != nil }

    /// Paying out silk for a new strand right now.
    public var isLayingSilk: Bool { spot?.laying != nil }

    /// From the strand's start to the spinnerets while laying silk.
    private var layingThread: (Vec2, Vec2)? {
        guard let s = spot, s.laying != nil, let web else { return nil }
        return (web.position(s.from), spinnerets)
    }

    private var spinnerets: Vec2 {
        position + Vec2.fromAngle(abdomenHeading) * ((SpiderPlan.abdomenCenter - SpiderPlan.abdomenRx * 0.92) * bodyLength)
    }

    /// The window the web hangs in (the window tracker re-reads it every frame while it moves).
    public var homeSurface: Surface {
        if let id = site?.base.windowID { return .window(id) }
        return .desktop
    }

    public var webBounds: Rect? { web?.bounds }
    public var webComplete: Bool { web.map { $0.isComplete && !$0.held } ?? false }
    /// Where it rests: near the outer end of a middle spoke (it hangs below it).
    public var hubPosition: Vec2? { web.map { $0.position(restNode($0)) } }

    /// Room below a point on its display (for hanging and dropping).
    private func roomBelow(_ p: Vec2) -> Double {
        let bottom = displays.first { $0.contains(p) }?.minY ?? (p.y - 10 * bodyLength)
        return p.y - bottom
    }

    private func restNode(_ web: WebSimulation) -> Int {
        let nodes = web.layout.spokeNodes[web.layout.spokes / 2]
        return nodes[max(0, nodes.count - 3)]
    }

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
            if let t = layingThread { silkBounds = Rect.bounding([t.0, t.1])?.insetBy(-3) }
            frameMove = position.distance(to: framePosition)
            framePosition = position
            calmTime = isStill ? calmTime + dt : 0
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
        // One flick breaks strands over a few frames: count the last half second.
        recentBreaks += breaks.map { _ in time }
        recentBreaks.removeAll { time - $0 > 0.5 }
        if destroyed || recentBreaks.count >= tuning.sulkBreaks || standingOnBrokenStrand() {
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
        if var h = hang {
            let L = bodyLength
            if climbing {
                h.depth = max(0, h.depth - 1.6 * L * dt)
                if h.depth <= 0 {
                    hang = nil
                    climbing = false
                    spot = Spot(from: h.node, to: h.node, t: 0, laying: nil)
                } else {
                    hang = h
                }
            } else {
                let target = min(tuning.hangDepth * L, roomBelow(web?.position(h.node) ?? position) - 0.6 * L)
                h.depth = min(max(target, 0), h.depth + 1.4 * L * dt)
                hang = h
            }
        }
        switch state {
        case .walkToCorner, .relocate:
            if web == nil, plan.isEmpty { pickSite() }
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
            if let here, here == st.a || here == st.b {
                plan = [.lay(s)]
                appendChain(after: s, from: here)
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
            appendChain(after: s, from: target)
            // A short breather before each new spoke.
            if st.kind == .radial, target == web.hub, state == .building, plan.count > 1 {
                plan.insert(.pause(rng.range(0.2, 0.6) / buildSpeed), at: 0)
            }
            return
        }
        if web.held {
            web.release()
            websBuilt += 1
            lastBuildDuration = buildStarted.map { time - $0 }
        }
        if currentNode() == restNode(web) {
            enter(.waiting)
            nextMaintenance = time + rng.range(20, 45)
        } else {
            cruise = tuning.travelSpeed
            plan = travel(to: restNode(web))
        }
    }

    /// Queues the strands that continue on from strand `s` (the rest of a
    /// spoke, an arc, the frame), so the spider lays them in one smooth walk
    /// instead of stopping at every junction.
    private func appendChain(after s: Int, from start: Int) {
        guard let web else { return }
        let todo = web.toDo
        guard var i = todo.firstIndex(of: s) else { return }
        var end = web.other(s, from: start)
        while i + 1 < todo.count, plan.count < 14 {
            let next = todo[i + 1], st = web.strands[next]
            guard st.a == end || st.b == end else { break }
            plan.append(.lay(next))
            end = web.other(next, from: end)
            i += 1
        }
    }

    private func waitStep() {
        guard let web else { return }
        guard plan.isEmpty, !climbing else { return }
        if hang == nil, currentNode() != restNode(web) {
            cruise = tuning.travelSpeed
            plan = travel(to: restNode(web))
            return
        }
        if cursorDwell > tuning.threatDwell {
            enter(.threat)
            setPhase(0, length: rng.range(1.1, 1.6))
            if let c = cursor { face(c.position, for: 3) }
            return
        }
        if time >= nextMaintenance {
            // Climbs back up before going anywhere.
            if hang != nil { climbing = true; return }
            nextMaintenance = time + rng.range(25, 60)
            if !web.toDo.isEmpty {
                enter(.maintenance)
                return
            }
            if rng.chance(0.55) {
                // Checks on a spoke: out toward its tip and back.
                let ends = web.layout.spokeNodes.dropFirst().dropLast().compactMap { $0.last }.filter { web.attached($0) }
                if let end = ends.randomElement(using: &rng) {
                    cruise = tuning.travelSpeed
                    plan = travel(to: end) + [.pause(rng.range(0.8, 2.0))]
                    return
                }
            }
        }
        // Lowers itself on a dragline and hangs below its resting spot.
        if hang == nil, roomBelow(web.position(restNode(web))) > 0.8 * bodyLength {
            hang = (restNode(web), 0)
            swayPhase = 0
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
            if near, hang != nil {
                climbing = true  // up the dragline first, then away
                return
            }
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
                plan = travel(to: restNode(web))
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
        if let h = hang, let web {
            // Already on a dragline: it just drops further.
            let top = web.position(h.node)
            hang = nil
            climbing = false
            spot = nil
            enter(.sulk)
            dangle = (top, !relocateAfterSulk)
            setPhase(1, length: 1.0)
            dropFrom = position
            plan = []
            return
        }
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
            dropFrom = position
            setPhase(1, length: relocateAfterSulk ? 0.8 : 1.3)
        case 1:  // drop on a dragline (or just fall, if its window went away)
            guard let d = dangle else { return }
            let bottom = (displays.first { $0.contains(d.top) }?.minY ?? -1e9) + 0.8 * L
            let depth = min(2.4 * L, max(0, d.top.y - bottom))
            let low = Vec2(d.top.x, d.top.y - depth)
            position = Vec2.lerp(dropFrom, low, GMath.easeInOut(min(1, phaseTime / phaseLength)))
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
                climbFrom = position
                setPhase(3, length: 1.2)
            }
        case 3:  // climb back up
            guard let d = dangle else { return }
            let u = GMath.easeInOut(min(1, phaseTime / phaseLength))
            position = Vec2.lerp(climbFrom, d.top, u)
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
        hang = nil
        climbing = false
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
        hang = nil
        climbing = false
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
        Vec2.lerp(nodePoint(s.from), nodePoint(s.to), s.t)
    }

    /// Where the spider's body goes for a node of its web: on the node, but
    /// kept a little off the walls so the whole body stays on screen while it
    /// walks along the edge threads or sits in the corner.
    private func nodePoint(_ i: Int) -> Vec2 {
        guard let web else { return position }
        var p = web.position(i)
        let o = web.origin, n = web.base.inward, c = tuning.wallClearance * bodyLength
        let dx = (p.x - o.x) * n.x, dy = (p.y - o.y) * n.y
        if dx < c, dy > -c { p.x += n.x * (c - dx) }
        if dy < c, dx > -c { p.y += n.y * (c - dy) }
        return p
    }

    /// Where the spider faces when it has nowhere to go: a disturbance it
    /// is watching, or (in the hub) out over its web.
    private var restHeading: Double? {
        if faceTime > 0, let f = faceTarget, f.distance(to: position) > 1 { return (f - position).angle }
        if dangle != nil { return -.pi / 2 }
        if state == .waiting, let site { return site.base.inward.angle }
        return nil
    }

    /// The points ahead along the plan, up to the next pause or the end.
    private func upcoming() -> [Vec2] {
        guard let web else {
            if case .toPoint(let p)? = plan.first { return [p] }
            return []
        }
        var pts: [Vec2] = []
        if let s = spot, s.from != s.to { pts.append(nodePoint(s.to)) }
        var node = spot.map { $0.from == $0.to ? $0.from : $0.to }
        for (i, step) in plan.enumerated() {
            switch step {
            case .walk(let n):
                if i == 0, let s = spot, s.from != s.to, s.to == n { continue }
                pts.append(nodePoint(n)); node = n
            case .lay(let st):
                if i == 0, let s = spot, s.laying == st { continue }
                guard let here = node, web.strands[st].a == here || web.strands[st].b == here else { return pts }
                let n = web.other(st, from: here)
                pts.append(nodePoint(n)); node = n
            case .toNode(let n):
                if pts.isEmpty { pts.append(nodePoint(n)) }
                return pts
            case .toPoint(let p):
                if pts.isEmpty { pts.append(p) }
                return pts
            case .pause:
                return pts
            }
            if pts.count > 6 { break }
        }
        return pts
    }

    /// A point `distance` ahead along the polyline from the current position.
    private func carrot(_ pts: [Vec2], distance: Double) -> Vec2? {
        guard !pts.isEmpty else { return nil }
        var from = position, left = distance
        for p in pts {
            let d = from.distance(to: p)
            if d >= left { return Vec2.lerp(from, p, left / max(d, 1e-9)) }
            left -= d
            from = p
        }
        return pts.last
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
        defer {
            walkVelocity = (position - carried) / h
            loco.position = position
        }
        loco.position = position
        if let hg = hang, let web {
            // Hanging head-up below its node, swaying a little as the web moves.
            loco.update(dt: h, target: nil, cruiseSpeed: 0, length: L, face: .pi / 2, waveGain: 0)
            swayPhase += h
            let anchor = web.position(hg.node)
            let sway = sin(swayPhase * 1.7) * 0.06 * L * min(1, hg.depth / L) * exp(-0.35 * swayPhase)
            spot = nil
            position = Vec2(GMath.damp(position.x, anchor.x + sway, rate: 6, dt: h),
                            anchor.y - hg.depth - 0.2 * L * min(1, hg.depth / L))
            return
        }
        if dangle != nil {
            loco.update(dt: h, target: nil, cruiseSpeed: 0, length: L, face: -.pi / 2, waveGain: 0)
            return
        }
        // Steering: the gecko's locomotion, aimed at a point ahead on the path.
        let ahead = upcoming()
        let cruiseNow: Double
        switch plan.first {
        case .lay?: cruiseNow = tuning.laySpeed * buildSpeed
        case .toNode?, .toPoint?: cruiseNow = state == .walkToCorner || state == .relocate ? tuning.walkSpeed : cruise
        default: cruiseNow = cruise
        }
        // Steer at the carrot, but brake for the real end of the path: the
        // target handed to locomotion lies in the carrot's direction, as far
        // away as the path still goes.
        var target: Vec2?
        var remaining = 0.0
        if let c = carrot(ahead, distance: 0.45 * L) {
            var from = position
            for p in ahead { remaining += from.distance(to: p); from = p }
            let d = c - position
            target = d.length > 1e-6 ? position + d.normalized() * remaining : c
        }
        loco.update(dt: h, target: target, cruiseSpeed: cruiseNow * speedMultiplier * L, length: L,
                    face: target == nil ? restHeading : nil, waveGain: 0, maxTurnRate: 2.5)
        guard target != nil else {
            if case .pause(let d)? = plan.first {
                if d - h <= 0 { plan.removeFirst() } else { plan[0] = .pause(d - h) }
            }
            return
        }
        // Move along the path by the distance locomotion allows this step,
        // straight through nodes without stopping.
        var budget = loco.speed * h
        // Arrival at the very end: locomotion stops just short of it.
        // Locomotion stops just short of the end: creep the last bit (and
        // through junctions that coincide, near a wall).
        if remaining < 0.08 * L {
            budget = max(budget, min(remaining, 0.8 * L * h) + 1e-6)
        }
        // The first pass runs even with no distance to spend, so a step that
        // is already complete (standing at its end) finishes.
        var guardCount = 0
        while let step = plan.first, guardCount < 12, guardCount == 0 || budget > 1e-9 {
            guardCount += 1
            switch step {
            case .pause:
                budget = 0
            case .walk(let n):
                guard let web else { plan.removeAll(); return }
                guard var s = spot else { plan[0] = .toNode(n); continue }
                if s.from == s.to {
                    if s.from == n { plan.removeFirst(); continue }
                    s = Spot(from: s.from, to: n, t: 0, laying: nil)
                } else if s.to != n {
                    plan[0] = .walk(s.to)
                    plan.insert(.walk(n), at: 1)
                    continue
                }
                spot = s
                if alongEdge(&budget) {
                    spot = Spot(from: n, to: n, t: 0, laying: nil)
                    plan.removeFirst()
                }
                _ = web
            case .lay(let st):
                guard let web else { plan.removeAll(); return }
                if spot?.laying != st {
                    guard let here = currentNode(), web.strands[st].a == here || web.strands[st].b == here else {
                        plan.removeFirst()
                        continue
                    }
                    spot = Spot(from: here, to: web.other(st, from: here), t: 0, laying: st)
                }
                if alongEdge(&budget) {
                    let to = spot!.to
                    web.lay(st)
                    spot = Spot(from: to, to: to, t: 0, laying: nil)
                    plan.removeFirst()
                    // A new strand can change the speed (laying vs walking): re-steer next step.
                    budget = 0
                }
            case .toNode(let n):
                guard let web else { plan.removeAll(); return }
                spot = nil
                if straight(toward: nodePoint(n), &budget) {
                    spot = Spot(from: n, to: n, t: 0, laying: nil)
                    plan.removeFirst()
                }
            case .toPoint(let p):
                spot = nil
                if straight(toward: p, &budget) { plan.removeFirst() }
            }
        }
    }

    /// Moves along the current strand, using up `budget`. True on arrival.
    private func alongEdge(_ budget: inout Double) -> Bool {
        guard var s = spot else { return true }
        let a = spotPointEnd(s.from), b = spotPointEnd(s.to)
        let len = a.distance(to: b)
        if len < 0.05 {
            s.t = 1
            spot = s
            position = b
            return true
        }
        let left = (1 - s.t) * len
        if budget >= left - 1e-4 {
            budget -= left
            s.t = 1
            spot = s
            position = b
            return true
        }
        s.t += budget / len
        budget = 0
        spot = s
        position = Vec2.lerp(a, b, s.t)
        return false
    }

    private func spotPointEnd(_ i: Int) -> Vec2 { nodePoint(i) }

    /// Walks straight toward `target` (off the web), using up `budget`. True on arrival.
    private func straight(toward target: Vec2, _ budget: inout Double) -> Bool {
        let d = target - position
        let dist = d.length
        if dist <= budget || dist < 0.05 {
            budget -= min(budget, dist)
            position = target
            return true
        }
        position += d / dist * budget
        budget = 0
        return false
    }

    // MARK: Animation

    private func animate(_ dt: Double) {
        let L = bodyLength
        let resting = (state == .waiting || (state == .threat && phase == 2)) && plan.isEmpty && speed < 0.05 * L
        legExtendTarget = hang != nil ? 0.92 : (dangle != nil ? 0.78 : (resting ? 0.8 : 1.0))
        legExtend = GMath.damp(legExtend, legExtendTarget, rate: 4, dt: dt)
        // The abdomen follows the body's turns with a little lag.
        abdomenHeading = GMath.wrapAngle(abdomenHeading + GMath.wrapAngle(heading - abdomenHeading) * (1 - exp(-9 * dt)))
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
                twitchTimer = rng.range(7, 16)
                settleTimer = rng.range(0.6, 1.4)
            }
        }
        if settleTimer > 0 {
            settleTimer -= dt
            if settleTimer <= 0 { gait.settle() }
        }

        if dangle != nil || hang != nil {
            gait.hold(feet: idealFeet(), dt: dt)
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
        let abdomen = position + Vec2.fromAngle(abdomenHeading) * ((SpiderPlan.abdomenCenter - 0.012 * sin(breathPhase)) * L)
        let legs = gait.legs.map { leg -> SpiderPose.LegPose in
            let i = leg.index, k = leg.pair
            let a = attachPoint(i)
            // Knees bend up and outward, away from the body. Seen from above
            // a raised knee is foreshortened: it shows only part of its
            // sideways offset, so the legs radiate cleanly instead of crossing.
            // The knee bends to one side of the hip-to-foot line: toward the
            // front for the front pairs, toward the back for the back pairs.
            // The side only changes when the leg clearly calls for it, so a
            // knee never flips back and forth (the old "glitch").
            let side = i < 4 ? 1.0 : -1.0
            let d = (leg.foot - a).normalized(or: h)
            let prefer = h * [1.0, 0.7, -0.7, -1.0][k] + h.perpendicular * (0.25 * side)
            let v = d.perpendicular.dot(prefer)
            if abs(v) > 0.3 { kneeSide[i] = v > 0 ? 1 : -1 }
            let hint = d.perpendicular * kneeSide[i]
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
        var threads: [(Vec2, Vec2)] = []
        if let d = dangle, d.thread { threads.append((d.top, spinnerets)) }
        if let hg = hang, hg.depth > 0.05 * L, let web {
            threads.append((web.position(hg.node), c + h * (SpiderPlan.cephRx * L * 0.8)))
        }
        return SpiderPose(length: L, position: position, heading: h, cephCenter: c,
                          cephRadii: Vec2(SpiderPlan.cephRx * L, SpiderPlan.cephRy * L),
                          abdomenCenter: abdomen, abdomenAxis: Vec2.fromAngle(abdomenHeading),
                          abdomenRadii: Vec2(SpiderPlan.abdomenRx * L * (1 + breathe), SpiderPlan.abdomenRy * L * (1 + breathe)),
                          legs: legs, eyes: eyes, threads: threads)
    }

    // MARK: Layers

    /// The web (and the spider on it) hang in their screen corner over
    /// whatever window covers that corner, so they are always visible there:
    /// drawn directly above the frontmost window at the corner (a maximised
    /// window included), behind any window in front of that one.
    private func drawLayer(for base: WebBase) -> DrawLayer {
        guard windowsOn, let scene else { return .top }
        switch base.kind {
        case .screen(let c):
            return layer(above: c + base.inward * 4, scene)
        case .window(let id):
            guard let i = scene.index(of: id) else { return .desktop }
            return i == 0 ? .top : .above(id)
        }
    }

    private func layer(above p: Vec2, _ scene: DesktopScene) -> DrawLayer {
        guard let w = scene.windows.first(where: { $0.frame.contains(p) }), let i = scene.index(of: w.id) else {
            return scene.windows.isEmpty ? .top : .desktop
        }
        return i == 0 ? .top : .above(w.id)
    }

    /// Once it has picked its corner, the spider shares the web's place in
    /// the window stack (no flipping between layers on the way there).
    private var spiderLayer: DrawLayer {
        guard windowsOn, let scene else { return .top }
        if let site { return drawLayer(for: site.base) }
        return layer(above: position, scene)
    }

    // MARK: Tools

    /// One line of internals, for debugging.
    public var debugSummary: String {
        let st = spot.map { "spot \($0.from)->\($0.to) t \(String(format: "%.2f", $0.t)) laying \(String(describing: $0.laying))" } ?? "free"
        return "\(state.rawValue) phase \(phase) plan \(plan.count) first \(String(describing: plan.first)) \(st) "
            + String(format: "pos (%.1f, %.1f) speed %.1f heading %.2f todo %d", position.x, position.y, speed, heading, web?.toDo.count ?? -1)
    }

    /// Finishes the current web at once and sits in the hub (previews, tests).
    public func finishWebInstantly() {
        if web == nil { pickSite() }
        guard let web else { return }
        for s in web.toDo { web.lay(s) }
        web.release()
        websBuilt += 1
        plan = []
        let rest = restNode(web)
        spot = Spot(from: rest, to: rest, t: 0, laying: nil)
        position = nodePoint(rest)
        heading = -.pi / 2
        gait = SpiderGait(feet: idealFeet())
        enter(.waiting)
        nextMaintenance = time + 30
        pose = makePose()
    }
}
