import Foundation

/// Leo, the corgi. A calm little herding dog with short bursts of play.
///
/// What he does comes from how he feels (`Needs`: energy, thirst, boredom,
/// curiosity, and heat after running), not from dice alone:
/// - sniffing walks, a few body lengths at a time, stopping to put his nose
///   down and sweep it about;
/// - standing and looking around; sitting to watch you when the pointer
///   stops nearby, with a puzzled head tilt now and then;
/// - herding: a pointer that moves about near him gets circled at a trot,
///   with the odd quick dash at it (a nip at its heels) — for a while, then
///   he has had enough;
/// - following the pointer when it settles far away (he likes to be near);
/// - splooting (lying flat, legs out) to cool down after running, or when
///   bored and ignored; short naps, flat or curled up (circling first);
/// - getting up with a play-bow stretch and a shake-off;
/// - rare zoomies when he's full of beans and bored;
/// - at home in the notch: laps from his water bowl when thirsty (the level
///   drops), nudges his rope toy or brings it to the front and waits;
///   asleep, his paws twitch and he snores (`snores`; the app plays a very
///   quiet sound).
///
/// His body: a short-legged waddle, the rump swinging with each step at a
/// walk and steadier at a trot or a gallop; real breathing (slower asleep,
/// a pant after a run); the head turning within the neck's reach. Standing,
/// sitting, lying and curling up are movements (`CorgiPosture`); while he is
/// down he stays put, and he gets up before he goes anywhere.
///
/// It runs on `GeckoSimulation` for walking about, windows and trips home,
/// but makes its own decisions: the simulation only gets told where to go.
public final class CorgiPet: SimulatedPet {
    public struct Tuning: Sendable {
        /// Snout-to-rump length relative to the size setting.
        public var lengthFactor = 0.82
        /// Movement speed relative to the gecko's.
        public var speedFactor = 0.72
        /// Travel per step cycle (both pairs of legs), body lengths.
        public var cycle = 0.3
        /// Rump wiggle at a walk (radians each side).
        public var wiggle = 0.13
        /// How far the back bends at most (radians, neck to rump).
        public var maxBend = 0.4
        /// How far the head turns from the body (radians).
        public var headLimit = 0.6
        /// Paces, body lengths a second (before the speed setting).
        public var walkPace = 1.25, trotPace = 1.9, runPace = 2.9
        /// Seconds between zoomies at the most.
        public var zoomiesEvery = (240.0, 540.0)
        public init() {}
    }

    /// How he feels, each 0 … 1.
    public struct Needs: Sendable, Equatable {
        /// Full of beans (1) … worn out (0).
        public var energy = 0.75
        public var thirst = 0.1
        /// Nothing happening for a while.
        public var boredom = 0.3
        /// Wants to sniff about.
        public var curiosity = 0.5
        /// Warm from running (lies flat to cool down).
        public var heat = 0.0
        public init() {}
    }

    /// What he is doing.
    public enum Activity: String, Sendable {
        case idle, sniff, watch, herd, follow, sploot, nap, settle, zoomies, errand, trip, sent
    }

    /// The water bowl and the toy in his den (positions in the den's space).
    public struct Den: Sendable, Equatable {
        public var bowl: Vec2
        public var bowlRadius: Double
        public var toy: Vec2
        public var toyVelocity = Vec2.zero
        public var toyAngle = 0.3
        /// 0 empty … 1 full.
        public var water: Double
        public var toyHeld = false
    }

    /// What he is up to in the den.
    public enum Errand: Equatable, Sendable {
        case none
        case toBowl
        case lapping(Double)
        case toToy(carry: Bool)
        case nudging(Double)
        case carrying(Vec2)
        /// Brought the toy to the front of the den and waits, sitting.
        case presenting(Double)
    }

    public let simulation: GeckoSimulation
    public let kind = PetKind.corgi
    public let habitat = Habitat.freeRoam
    public var tuning = Tuning()
    /// The painted look (nil: a simple drawn corgi). New corgis start with
    /// `CorgiPet.paintedRig`, set by the app.
    public var meshPainter: MammalMeshPainter?
    nonisolated(unsafe) public static var paintedRig: MammalRig?
    public private(set) var look = MammalLook()
    public private(set) var mammalPose: MammalPose
    public private(set) var den: Den?
    public private(set) var errand = Errand.none
    public private(set) var posture = CorgiPosture()
    public var needs = Needs()
    public private(set) var activityNow = Activity.idle
    /// Wants a drink: laps from the bowl at the next chance (den only).
    public var thirsty = false
    /// Counts snoring breaths (asleep in the den); the app plays a sound per change.
    public private(set) var snores = 0
    /// Counts water-bowl laps (the app may play a tiny sound).
    public private(set) var laps = 0
    /// True while zoomies are on.
    public var zooming: Bool { activityNow == .zoomies }

    private var windowsOn = false
    private var frame = 0
    private var rng: SeededRandom
    private var time = 0.0
    private var userPaused = false
    private var followPointer = true

    // Mind.
    private var actTime = 0.0
    private var actLength = 3.0
    private var goal: Vec2?
    private var goalPace = 1.25
    private var goalRun = false
    private var goalPending = false
    private var goalIssued = false
    private var goalRefresh = 0.0
    private var goalAge = 0.0
    private var sniffLegs = 0
    private var sniffStop = 0.0
    private var sniffNext = 0.0
    private var herdAngle = 0.0
    private var herdSide = 1.0
    private var nipTimer = 0.0
    private var nipping = false
    private var herdCooldown = 2.0
    private var followCooldown = 10.0
    private var zoomCooldown: Double
    private var zoomLap = false
    private var watchSeated = false
    private var watchMisaligned = 0.0
    private var napCurled = false
    private var turnCooldown = 0.0
    private var settleTurns: [Vec2] = []

    // Senses.
    private var pointer: Vec2?
    private var pointerInput: CursorInput?
    private var pointerWasMoving = false
    private var attendPoint: Vec2?
    private var tiltTime = 0.0
    private var tiltSide = 1.0

    // Body.
    private var stepPhase = 0.0
    private var stepAmount = 0.0
    private var wiggleAmount = 0.0
    private var breathPhase = 0.0
    private var breathPeriod = 3.2
    private var breathDepth = 0.03
    private var headAngle = 0.0
    /// The body's direction and bend, smoothed: the simulation's spine
    /// sways like a lizard's when it runs; a dog's back doesn't.
    private var bodyAngle: Double?
    private var bendSmooth = 0.0
    private var headWant = 0.0
    private var bounceAmount = 0.0
    private var bow = 0.0
    private var bowHold = 0.0
    private var stretchTime: Double?
    private var shakeTime: Double?
    private var pendingFlourishes: [Flourish] = []
    private var twitchTimer = 4.0
    private var twitchLeft = 0.0
    private var twitchLegs: [Double] = [0, 0, 0, 0]
    private var toyTimer = 14.0
    private var lastBreathSign = 1.0
    private var lapTick = 0.0

    private enum Flourish { case stretch, shake }

    public init(simulation: GeckoSimulation, seed: UInt64 = 0xD06) {
        self.simulation = simulation
        rng = SeededRandom(seed: seed ^ 0xC0461)
        meshPainter = Self.paintedRig.map { MammalMeshPainter(rig: $0) }
        zoomCooldown = 120 + Double(seed % 120)
        posture.leftFirst = seed % 2 == 0
        // A dog: no sliding down the screen or lizard crawling; it makes its
        // own decisions (the simulation doesn't chase the pointer itself).
        simulation.speciesTweaks(restFactor: 2.2, excluded: [.fall, .climb])
        simulation.followsCursor = false
        simulation.setSettings(.init(length: simulation.settings.length * tuning.lengthFactor,
                                     speedMultiplier: simulation.settings.speedMultiplier * tuning.speedFactor))
        mammalPose = MammalPose(length: simulation.settings.length, centre: [], headDirection: Vec2(0, 1), look: MammalLook())
        simulation.rest(1e5)
        mammalPose = makePose()
    }

    // MARK: Pet

    public func update(dt rawDt: Double, context: PetContext) {
        let dt = min(rawDt, 0.1)
        if !userPaused {
            time += dt
            sense(context.cursor, dt)
            think(dt)
            posture.update(dt: dt)
            updateFlourishes(dt)
            if goalPending, canMove { issueGoal() }
        }
        simulation.isPaused = userPaused || (simulation.homeTrip == .none && !canMove)
        simulation.step(dt: rawDt, cursor: nil, scene: context.scene)
        windowsOn = context.scene != nil
        frame &+= 1
        if !userPaused {
            checkArrival()
            updateBody(dt)
            updateDen(dt)
        }
        mammalPose = makePose()
    }

    public var layers: [PetLayer] {
        guard simulation.homeTrip != .home else { return [] }
        let pose = mammalPose, den = den, mesh = meshPainter
        let drawLayer: DrawLayer = simulation.homeTrip.isInDoorway ? .menuBar : (windowsOn ? simulation.drawLayer : .top)
        var bounds = mesh?.bounds(pose) ?? Self.drawnBounds(pose)
        let snout = mesh?.snout(pose) ?? pose.frame(at: 0).point
        if let den {
            let r = den.bowlRadius * 1.3
            bounds = bounds.union(Rect(x: den.bowl.x - r, y: den.bowl.y - r, width: 2 * r, height: 2 * r))
            let tr = 0.3 * pose.length
            let toy = den.toyHeld ? snout : den.toy
            bounds = bounds.union(Rect(x: toy.x - tr, y: toy.y - tr, width: 2 * tr, height: 2 * tr))
        }
        return [PetLayer(id: "corgi", kind: .moving, bounds: bounds, drawLayer: drawLayer, version: frame, paint: { canvas in
            if let den { Self.paintBowl(den, L: pose.length, on: canvas) }
            if let den, !den.toyHeld { Self.paintToy(at: den.toy, angle: den.toyAngle, L: pose.length, on: canvas) }
            if let mesh { mesh.paint(pose, on: canvas) } else { Self.paintDrawn(pose, on: canvas) }
            if let den, den.toyHeld {
                Self.paintToy(at: snout + pose.headDirection * (0.02 * pose.length), angle: pose.headDirection.angle + .pi / 2,
                              L: pose.length, on: canvas)
            }
        })]
    }

    public var focus: Vec2 { simulation.locomotion.position }
    public var head: Vec2 { mammalPose.frame(at: 0.1).point }
    /// The middle of the back (where the tray rides).
    public var back: (point: Vec2, angle: Double) {
        let (p, left) = mammalPose.frame(at: 0.5)
        return (p, left.rotated(by: -.pi / 2).angle)
    }

    public var activity: PetActivity {
        let moving = simulation.locomotion.speed > 0.02 * simulation.settings.length
        let shaping = !posture.isSettled(in: posture.to) || abs(posture.shape.restFront - posture.shape.restRear) > 0.01
        if moving || shaping || goal != nil || zooming || errand != .none || twitchLeft > 0 || bow > 0.01
            || stretchTime != nil || shakeTime != nil || tiltTime > 0 || abs(headAngle - headWant) > 0.015
            || den?.toyVelocity.length ?? 0 > 0.5 {
            return .active
        }
        if let p = pointerInput, p.isMoving, pointer != nil, activityNow != .nap { return .active }
        return .calm
    }

    public var isPaused: Bool {
        get { userPaused }
        set { userPaused = newValue; simulation.isPaused = newValue || !canMove }
    }
    /// The "follow the pointer" setting: off, he ignores it.
    public var followsCursor: Bool {
        get { followPointer }
        set { followPointer = newValue }
    }

    public func configure(length: Double, speedMultiplier: Double) {
        simulation.setSettings(.init(length: length * tuning.lengthFactor, speedMultiplier: speedMultiplier * tuning.speedFactor))
        mammalPose = makePose()
    }

    public func setDisplays(_ areas: [Rect]) { simulation.setWorld(World(areas: areas)) }

    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool {
        leaveForTrip()
        simulation.walkIn(to: area, fromRight: fromRight)
        return true
    }

    public var statusLabel: String {
        switch errand {
        case .lapping: return "lapping"
        case .toBowl: return "to bowl"
        case .toToy, .nudging, .carrying, .presenting: return "toy"
        case .none: break
        }
        switch activityNow {
        case .herd: return nipping ? "herding (nip)" : "herding"
        case .sniff: return sniffStop > 0 ? "sniffing" : "sniffing walk"
        case .nap: return napCurled ? "nap (curled)" : "nap"
        case .watch: return watchSeated ? "sitting, watching" : "watching"
        case .trip: return simulation.state.rawValue
        default: return activityNow.rawValue
        }
    }

    public var homeTrip: HomeTrip { simulation.homeTrip }
    public func goHome(door: Vec2) -> Bool {
        leaveForTrip()
        simulation.goHome(door: door)
        return true
    }
    public func comeOut(door: Vec2, clearance: Double, celebrating: Bool) {
        leaveForTrip()
        simulation.comeOut(door: door, clearance: clearance, celebrating: celebrating)
    }
    public func settleAtHome(door: Vec2) { simulation.settleAtHome(door: door) }
    public func peek(door: Vec2) {
        leaveForTrip()
        simulation.peek(door: door)
    }

    @discardableResult
    public func attend(to point: Vec2?, turning: Bool) -> Bool {
        attendPoint = point
        if let point, turning, posture.isStanding, goal == nil, simulation.homeTrip == .none {
            simulation.rest(1e5, facing: (point - simulation.locomotion.position).angle)
        }
        return true
    }

    // MARK: Den

    /// Puts a water bowl and a toy in his den (the room in the notch).
    public func furnishDen(bowl: Vec2, toy: Vec2, water: Double = 1) {
        let L = simulation.settings.length
        den = Den(bowl: bowl, bowlRadius: 0.13 * L, toy: toy, water: GMath.clamp(water, 0, 1))
    }

    /// Fills the bowl to `level` (0 … 1).
    public func fillBowl(_ level: Double) { den?.water = GMath.clamp(level, 0, 1) }

    /// Starts a drink now if he can (previews; the den does it when `thirsty`).
    public func drinkNow() {
        thirsty = true
        if case .lapping = errand { return }
        errand = .none
        startDrink()
    }

    /// Puts him to sleep now, lying flat (previews, tests, a nap during focus).
    public func sleepNow() {
        endGoal()
        endErrand()
        posture.snap(to: .sploot)
        napCurled = false
        setActivity(.nap, length: den == nil ? rng.range(40, 90) : rng.range(90, 240))
        mammalPose = makePose()
    }

    /// Curls up to sleep now (previews).
    public func curlUpNow() {
        endGoal()
        posture.curlSide = rng.sign()
        posture.snap(to: .curl)
        napCurled = true
        setActivity(.nap, length: 120)
        mammalPose = makePose()
    }

    /// Goes round in a little circle and curls up to sleep (previews).
    public func napCurledNow() {
        posture.snap(to: .stand)
        startNap(curled: true)
    }

    /// Sits down to watch the pointer (previews).
    public func watchNow() { start(.watch) }

    /// Lies down flat now, with the whole movement (previews, tests).
    public func lieDownNow() { start(.sploot) }

    /// Gets up (with the movement) and stands looking about (previews, tests).
    public func getUpNow() { start(.idle) }

    /// Walks (or trots, or runs) to `point` and stands there (previews, tests).
    public func goTo(_ point: Vec2, pace: Double? = nil, run: Bool = false) {
        setActivity(.sent, length: 60)
        let L = simulation.settings.length
        let area = simulation.world.areas.first(where: { $0.contains(point) }) ?? simulation.world.areas.first
        go(to: area.map { $0.insetBy(min(0.6 * L, $0.width / 3, $0.height / 3)).clamp(point) } ?? point,
           pace: pace ?? tuning.walkPace, run: run)
    }

    /// Starts zoomies now (previews, tests).
    public func zoomiesNow() {
        posture.snap(to: .stand)
        start(.zoomies)
    }

    // MARK: Senses

    /// The pointer, smoothed (he doesn't react to every jitter), while the
    /// "follow the pointer" setting is on and it is on his display.
    private func sense(_ input: CursorInput?, _ dt: Double) {
        let usable = followPointer && simulation.homeTrip == .none && (input?.onSameDisplay ?? false)
        guard usable, let c = input else {
            pointer = nil
            pointerInput = nil
            return
        }
        pointer = pointer.map { GMath.damp($0, c.position, rate: 4, dt: dt) } ?? c.position
        pointerInput = c
        // The pointer stopping after moving about: sometimes a puzzled tilt.
        if pointerWasMoving, !c.isMoving, [.watch, .idle].contains(activityNow), tiltTime <= 0,
           pointer!.distance(to: head) < 6 * simulation.settings.length, rng.chance(0.45) {
            tiltTime = 1.4
            tiltSide = rng.sign()
        }
        pointerWasMoving = c.isMoving
    }

    // MARK: Mind

    private var canMove: Bool { posture.isStanding && stretchTime == nil && shakeTime == nil && bowHold <= 0 }

    private func setActivity(_ a: Activity, length: Double) {
        activityNow = a
        actTime = 0
        actLength = length
    }

    private func think(_ dt: Double) {
        updateNeeds(dt)
        herdCooldown -= dt
        followCooldown -= dt
        zoomCooldown -= dt
        turnCooldown -= dt
        tiltTime = max(0, tiltTime - dt)
        actTime += dt

        guard simulation.homeTrip == .none else {
            activityNow = .trip
            return
        }
        if activityNow == .trip {
            // Back from a trip (or walked in on a new desktop): a look round.
            stopHere()
            setActivity(.idle, length: rng.range(1.5, 3))
            return
        }
        if errand != .none {
            activityNow = .errand
            return
        }
        // The simulation wandering off on its own (looking about like a
        // lizard, a stroll it picked): he decides that, not it.
        if goal == nil, !goalPending, activityNow != .zoomies,
           [BehaviourState.look, .walk, .run, .curious, .sleep, .waking].contains(simulation.state) {
            simulation.rest(1e5)
        }
        if activityNow != .sent { reactToPointer(dt) }

        let L = simulation.settings.length
        switch activityNow {
        case .idle:
            if actTime > actLength { decide() }
        case .sniff:
            if sniffStop > 0 {
                sniffStop -= dt
                if sniffStop <= 0 { nextSniffLeg() }
            } else if goal == nil, !goalPending {
                sniffLegs -= 1
                if sniffLegs <= 0 { setActivity(.idle, length: rng.range(1.5, 3.5)) } else { sniffStop = rng.range(1.2, 2.6) }
            } else if goalIssued {
                sniffNext -= dt
                if sniffNext <= 0 {
                    stopHere()
                    sniffStop = rng.range(1.0, 2.4)
                    sniffLegs += 1  // the stop doesn't count as a leg
                }
            }
        case .watch:
            updateWatch(dt)
        case .herd:
            updateHerd(dt)
        case .follow:
            if goal == nil, !goalPending { start(.watch) }
            if let p = pointer, let g = goal, p.distance(to: g) > 2.5 * L { follow(p) }
        case .sploot:
            if actTime > actLength {
                if needs.energy < 0.45 || rng.chance(0.25) { start(.nap) } else { decide() }
            }
        case .nap:
            if actTime > actLength { wakeUp() }
        case .settle:
            if goal == nil, !goalPending {
                if let next = settleTurns.first {
                    settleTurns.removeFirst()
                    go(to: next, pace: 0.7 * tuning.walkPace)
                } else {
                    posture.request(.curl)
                    napCurled = true
                    setActivity(.nap, length: den == nil ? rng.range(30, 100) : rng.range(80, 240))
                }
            }
        case .zoomies:
            if !zoomLap, canMove, actTime > 0.75 {
                zoomLap = true
                runZoomiesLap()
            } else if zoomLap, actTime > 1.5, !simulation.isRunningLap, simulation.state != .run {
                needs.heat = 1
                needs.boredom = 0
                stopHere()
                start(.sploot)
            }
        case .sent:
            if goal == nil, !goalPending { setActivity(.idle, length: rng.range(2, 4)) }
        case .errand, .trip:
            setActivity(.idle, length: 1)
        }
    }

    private func updateNeeds(_ dt: Double) {
        let L = simulation.settings.length
        let pace = simulation.locomotion.speed / max(L * simulation.settings.speedMultiplier, 1e-6)
        let down = posture.shape.restFront > 0.5 || abs(posture.shape.curl) > 0.5
        let asleep = activityNow == .nap && down
        var n = needs
        if asleep { n.energy += 0.012 * dt } else if down { n.energy += 0.006 * dt } else if pace < 0.1 { n.energy += 0.0015 * dt } else {
            n.energy -= (0.003 + 0.005 * pace) * dt
        }
        n.heat += (pace > 2.3 ? 0.08 : pace > 1.6 ? 0.025 : 0) * dt - (down ? 0.05 : 0.012) * dt
        n.thirst += (0.0015 + 0.004 * n.heat) * dt
        switch activityNow {
        case .herd, .zoomies, .follow: n.boredom -= 0.06 * dt
        case .sniff: n.boredom -= 0.02 * dt; n.curiosity -= 0.035 * dt
        case .errand: n.boredom -= 0.04 * dt
        case .nap: n.boredom -= 0.01 * dt
        default: n.boredom += (pointerInput?.isMoving == true ? -0.01 : 0.008) * dt
        }
        if activityNow != .sniff { n.curiosity += (asleep ? 0.002 : 0.006) * dt }
        n.energy = GMath.clamp(n.energy, 0, 1)
        n.heat = GMath.clamp(n.heat, 0, 1)
        n.thirst = GMath.clamp(n.thirst, 0, 1)
        n.boredom = GMath.clamp(n.boredom, 0, 1)
        n.curiosity = GMath.clamp(n.curiosity, 0, 1)
        needs = n
    }

    /// Picks what to do next from how he feels.
    private func decide() {
        let n = needs
        if den != nil, (thirsty || n.thirst > 0.6), (den?.water ?? 0) > 0.05 {
            startDrink()
            return
        }
        var options: [(Activity, Double)] = [
            (.idle, 0.3),
            (.sniff, 0.15 + n.curiosity * 1.1 * (0.3 + n.energy)),
            (.sploot, 0.12 + n.heat * 1.6 + n.boredom * 0.5 + (1 - n.energy) * 0.4),
            (.nap, pow(1 - n.energy, 2) * 2.4 + (den != nil ? 0.25 : 0)),
        ]
        if den == nil, zoomCooldown <= 0, n.energy > 0.7, n.boredom > 0.45, posture.isStanding { options.append((.zoomies, 1.3)) }
        if den != nil { options.append((.errand, 0.1 + n.boredom * n.energy * 1.4)) }
        if let p = pointer, p.distance(to: head) < 7 * simulation.settings.length { options.append((.watch, 0.35 + 0.3 * n.boredom)) }
        let weights = options.map { pow(max($0.1, 0), 1.5) }
        var pick = rng.range(0, weights.reduce(0, +))
        for (i, w) in weights.enumerated() {
            pick -= w
            if pick <= 0 || i == weights.count - 1 {
                if options[i].0 == .errand { startToy() } else { start(options[i].0) }
                return
            }
        }
    }

    private func start(_ a: Activity) {
        let L = simulation.settings.length
        switch a {
        case .idle:
            standUp()
            stopHere()
            setActivity(.idle, length: rng.range(2, 5))
        case .sniff:
            standUp()
            sniffLegs = Int(rng.range(1, 3.99))
            setActivity(.sniff, length: 60)
            nextSniffLeg()
        case .watch:
            standUp()
            stopHere()
            watchSeated = false
            watchMisaligned = 0
            setActivity(.watch, length: rng.range(10, 24))
        case .herd:
            standUp()
            herdSide = rng.sign()
            if let p = pointer { herdAngle = (simulation.locomotion.position - p).angle }
            nipTimer = rng.range(2.5, 4.5)
            nipping = false
            goalRefresh = 0
            setActivity(.herd, length: rng.range(7, 15))
        case .follow:
            if let p = pointer { standUp(); setActivity(.follow, length: 30); follow(p) }
        case .sploot:
            endGoal()
            simulation.rest(1e5)
            posture.request(.sploot)
            setActivity(.sploot, length: rng.range(12, 35) * (1 + needs.heat))
        case .nap:
            startNap(curled: posture.to == .stand && rng.chance(0.35))
        case .zoomies:
            standUp()
            endGoal()
            simulation.rest(1e5)
            zoomLap = false
            bowHold = 0.7
            zoomCooldown = rng.range(tuning.zoomiesEvery.0, tuning.zoomiesEvery.1)
            setActivity(.zoomies, length: 30)
        case .settle, .errand, .trip, .sent:
            setActivity(a, length: 5)
        }
    }


    private func startNap(curled: Bool) {
        let L = simulation.settings.length
        endGoal()
        if curled {
            // Curled up: round in a little circle first (a dog settling in).
            let c = simulation.locomotion.position, a0 = simulation.locomotion.heading, side = rng.sign()
            let r = 0.3 * L
            let centre = c + Vec2.fromAngle(a0 + side * .pi / 2) * r
            settleTurns = (1...4).map { i in centre + Vec2.fromAngle(a0 - side * .pi / 2 + side * Double(i) * .pi / 2) * r }
            posture.curlSide = -side
            setActivity(.settle, length: 20)
        } else {
            simulation.rest(1e5)
            posture.request(.sploot)
            napCurled = false
            setActivity(.nap, length: den == nil ? rng.range(25, 90) : rng.range(80, 240))
        }
    }

    private func wakeUp() {
        standUp()
        if rng.chance(0.7) { pendingFlourishes.append(.stretch) }
        if rng.chance(0.55) { pendingFlourishes.append(.shake) }
        stopHere()
        setActivity(.idle, length: rng.range(1.5, 3))
    }

    private func standUp() {
        if posture.to != .stand { posture.request(.stand) }
    }

    /// The pointer: herd it when it moves about near him, go after it when it
    /// settles far away; a moving pointer close by may wake him.
    private func reactToPointer(_ dt: Double) {
        guard let p = pointer, let input = pointerInput else { return }
        let L = simulation.settings.length
        let d = p.distance(to: head)
        let lively = input.speed > 0.7 * L
        switch activityNow {
        case .nap:
            if lively, d < 1.6 * L, rng.chance(dt * 0.4) { wakeUp() }
        case .idle, .watch, .sniff, .sploot:
            let keen = (0.2 + 0.6 * needs.boredom + 0.5 * needs.energy) * (activityNow == .sploot ? 0.35 : 1)
            if lively, d < 6 * L, herdCooldown <= 0, needs.energy > 0.3, rng.chance(dt * keen) {
                start(.herd)
            } else if !lively, input.stillTime > 1.2, d > 4.5 * L, d < 30 * L, followCooldown <= 0,
                      activityNow != .sploot || needs.boredom > 0.5, rng.chance(dt * 0.35) {
                followCooldown = rng.range(15, 40)
                start(.follow)
            }
        default:
            break
        }
    }

    private func follow(_ p: Vec2) {
        let L = simulation.settings.length
        let from = simulation.locomotion.position
        let far = from.distance(to: p) > 8 * L
        go(to: p + (from - p).normalized(or: Vec2(0, -1)) * (1.4 * L), pace: far ? tuning.trotPace : tuning.walkPace)
    }

    private func updateWatch(_ dt: Double) {
        guard let p = pointer else {
            if actTime > 3 { decide() }
            return
        }
        let from = simulation.locomotion.position
        let dir = bodyDirection
        let off = abs(dir.signedAngle(to: p - from))
        if !watchSeated {
            if posture.isStanding {
                if off > 0.3, turnCooldown <= 0 {
                    simulation.rest(1e5, facing: (p - from).angle)
                    turnCooldown = 0.9
                } else if off <= 0.3 || actTime > 1.5 {
                    posture.request(.sit)
                    watchSeated = true
                }
            }
        } else {
            // Turned well away from him for a while: up, turn round, sit again.
            watchMisaligned = off > 1.0 ? watchMisaligned + dt : 0
            if watchMisaligned > 1.2 {
                posture.request(.stand)
                watchSeated = false
                watchMisaligned = 0
                actTime = min(actTime, 2)
            }
        }
        // Nothing happening: bored, he lies down.
        if let input = pointerInput, input.stillTime > actLength {
            needs.boredom = min(1, needs.boredom + 0.2)
            start(.sploot)
        }
    }

    private func updateHerd(_ dt: Double) {
        guard let p = pointer, let input = pointerInput else {
            start(.idle)
            return
        }
        let L = simulation.settings.length
        if input.stillTime > 1.4 || actTime > actLength {
            herdCooldown = rng.range(20, 60) * (1.4 - needs.energy)
            start(.watch)
            return
        }
        herdAngle += herdSide * 0.85 * dt
        if nipping {
            if goal == nil, !goalPending {
                nipping = false
                bowHold = rng.chance(0.4) ? 0.45 : 0
            }
            return
        }
        nipTimer -= dt
        let from = simulation.locomotion.position
        if nipTimer <= 0 {
            // A quick dash at its heels, then back to circling.
            nipTimer = rng.range(3, 6)
            nipping = true
            go(to: p + (from - p).normalized(or: Vec2(1, 0)) * (0.35 * L), pace: tuning.runPace, run: true)
            return
        }
        goalRefresh -= dt
        if goalRefresh <= 0 {
            goalRefresh = 0.35
            let target = p + Vec2.fromAngle(herdAngle) * (1.5 * L)
            if goal.map({ $0.distance(to: target) > 0.3 * L }) ?? true {
                go(to: target, pace: tuning.trotPace)
            }
        }
    }

    private func nextSniffLeg() {
        let L = simulation.settings.length
        let from = simulation.locomotion.position
        let a = simulation.locomotion.heading + rng.range(-1.1, 1.1)
        var to = from + Vec2.fromAngle(a) * (rng.range(1.5, 4) * L)
        if let area = simulation.world.areas.first(where: { $0.contains(from) }) ?? simulation.world.areas.first {
            to = area.insetBy(min(0.8 * L, area.width / 3, area.height / 3)).clamp(to)
        }
        sniffNext = rng.range(1.2, 2.8)
        go(to: to, pace: 0.85 * tuning.walkPace)
    }

    private func runZoomiesLap() {
        let sim = simulation
        let L = sim.settings.length
        let c = sim.locomotion.position, a0 = sim.locomotion.heading
        // A figure of eight beside where he stood.
        let r = rng.range(1.3, 2.0) * L
        let side = rng.sign()
        var pts: [Vec2] = []
        for loop in [side, -side] {
            let centre = c + Vec2.fromAngle(a0 + loop * .pi / 2) * r
            let start = a0 - loop * .pi / 2
            for i in 1...6 { pts.append(centre + Vec2.fromAngle(start + loop * Double(i) * (2 * .pi / 6)) * r) }
        }
        sim.runLap(pts)
    }

    // MARK: Moving

    private func go(to target: Vec2, pace: Double, run: Bool = false) {
        // Somewhere he can stand (a point off the edge would end the walk at once).
        let L = simulation.settings.length
        let from = simulation.locomotion.position
        var p = target
        if let area = simulation.world.areas.first(where: { $0.contains(target) })
            ?? simulation.world.areas.first(where: { $0.contains(from) }) ?? simulation.world.areas.first {
            p = area.insetBy(min(0.35 * L, area.width / 4, area.height / 4)).clamp(target)
        }
        goal = p
        goalPace = pace
        goalRun = run
        goalIssued = false
        goalPending = true
        if canMove { issueGoal() } else { standUp() }
    }

    private func issueGoal() {
        guard let g = goal else { goalPending = false; return }
        if !goalIssued || ![BehaviourState.walk, .run].contains(simulation.state) { goalAge = 0 }
        simulation.errand(to: g, run: goalRun, pace: goalPace)
        goalPending = false
        goalIssued = true
    }

    private func endGoal() {
        goal = nil
        goalPending = false
        goalIssued = false
        simulation.endErrand()
    }

    /// Stops where he is, facing `heading` (or as he is).
    private func stopHere(facing heading: Double? = nil) {
        endGoal()
        if simulation.homeTrip == .none { simulation.rest(1e5, facing: heading) }
    }

    private func checkArrival() {
        guard goalIssued, let g = goal, simulation.homeTrip == .none else { return }
        let L = simulation.settings.length
        goalAge += 1.0 / 60
        let walking = [BehaviourState.walk, .run, .grip].contains(simulation.state) || goalAge < 0.4
        if simulation.locomotion.position.distance(to: g) < 0.25 * L || !walking {
            stopHere()
        }
    }

    private func leaveForTrip() {
        endGoal()
        endErrand()
        posture.snap(to: .stand)
        stretchTime = nil
        shakeTime = nil
        pendingFlourishes = []
        bowHold = 0
        activityNow = .trip
        simulation.isPaused = userPaused
    }

    private func updateFlourishes(_ dt: Double) {
        if stretchTime == nil, shakeTime == nil, posture.isStanding, !pendingFlourishes.isEmpty {
            switch pendingFlourishes.removeFirst() {
            case .stretch: stretchTime = 0
            case .shake: shakeTime = 0
            }
        }
        if let t = stretchTime { stretchTime = t + dt < 1.7 ? t + dt : nil }
        if let t = shakeTime { shakeTime = t + dt < 0.95 ? t + dt : nil }
    }

    // MARK: Body

    /// Which way the body points (neck ahead of the middle), smoothed.
    private var bodyDirection: Vec2 { Vec2.fromAngle(bodyAngle ?? rawBody().angle) }

    /// The simulation's body direction and how much its back bends (limited).
    private func rawBody() -> (angle: Double, bend: Double) {
        let spine = simulation.spine
        let neck = spine.sample(at: 0.2).point, mid = spine.sample(at: 0.55).point
        let dir = (neck - mid).normalized(or: simulation.locomotion.forward)
        let back = (mid - spine.sample(at: 0.95).point).normalized(or: dir)
        return (dir.angle, GMath.clamp(back.signedAngle(to: dir), -tuning.maxBend, tuning.maxBend))
    }

    private func updateBody(_ dt: Double) {
        let sim = simulation
        let L = sim.settings.length
        let speed = sim.locomotion.speed
        let pace = speed / max(L * sim.settings.speedMultiplier, 1e-6)
        let shape = posture.shape
        let (rawAngle, rawBend) = rawBody()
        if let a = bodyAngle {
            bodyAngle = a + GMath.wrapAngle(rawAngle - a) * (1 - exp(-dt * 7))
        } else {
            bodyAngle = rawAngle
        }
        bendSmooth = GMath.damp(bendSmooth, rawBend, rate: 2.5, dt: dt)
        look.restFront = shape.restFront
        look.restRear = shape.restRear
        look.legOut = shape.legOut
        look.sit = shape.sit
        look.curl = shape.curl

        // Steps, phased by the distance covered so the feet never slide. A
        // gallop takes longer strides.
        let galloping = pace > 2.3
        let cycle = tuning.cycle * (galloping ? 1.8 : pace > 1.6 ? 1.3 : 1) * L
        stepPhase += 2 * .pi * speed * dt / cycle
        let wantSteps = GMath.smoothstep(0.02 * L, 0.25 * L, speed) * (1 - look.rest)
        stepAmount = GMath.damp(stepAmount, wantSteps, rate: 8, dt: dt)
        look.stride = galloping ? 0.13 : pace > 1.6 ? 0.1 : 0.085
        for leg in LegID.allCases {
            // Diagonal pairs together; the hind pair a touch behind.
            let off = (leg.diagonalGroup == 0 ? 0 : Double.pi) + (leg.isFront ? 0 : 0.35)
            let phase = stepPhase + off
            look.legSwing[leg.rawValue] = sin(phase) * stepAmount
            look.legLift[leg.rawValue] = max(0, cos(phase)) * stepAmount
        }
        // The waddle is a walk thing: at a trot the back is steadier, at a
        // gallop it hardly swings (he bounds instead).
        let wantWiggle = GMath.smoothstep(0.02 * L, 0.2 * L, speed) * (1 - GMath.smoothstep(1.35, 2.3, pace)) * (1 - look.rest)
        wiggleAmount = GMath.damp(wiggleAmount, max(wantWiggle, galloping ? 0.08 : 0), rate: 4, dt: dt)
        let wantBounce = speed > 0.05 * L ? (galloping ? 1.0 : pace > 1.6 ? 0.45 : 0) : 0
        bounceAmount = GMath.damp(bounceAmount, wantBounce, rate: 5, dt: dt)
        look.bounce = bounceAmount * abs(sin(stepPhase))

        // Breathing: slow and deep asleep, quicker on the move, a pant when warm.
        let asleep = activityNow == .nap && (look.rest > 0.9 || abs(look.curl) > 0.9)
        let (period, depth): (Double, Double) = asleep ? (4.6, 0.055)
            : galloping ? (0.9, 0.028) : pace > 1.6 ? (1.2, 0.028) : speed > 0.05 * L ? (1.7, 0.03) : (3.0, 0.032)
        let panting = needs.heat > 0.4 && !asleep
        breathPeriod = GMath.damp(breathPeriod, panting ? 0.45 : period, rate: 1.5, dt: dt)
        breathDepth = GMath.damp(breathDepth, panting ? 0.026 : depth, rate: 1.5, dt: dt)
        breathPhase += 2 * .pi * dt / breathPeriod
        // A breath fills quicker than it empties.
        let s = sin(breathPhase)
        look.breath = s > 0 ? pow(s, 0.8) : -pow(-s, 1.25)
        look.breathDepth = breathDepth
        if asleep, den != nil {
            if s > 0.3, lastBreathSign < 0 { snores &+= 1 }
            lastBreathSign = s > 0.3 ? 1 : (s < -0.3 ? -1 : lastBreathSign)
        }

        // The head: toward what he is interested in, smoothly and within
        // the neck's reach (less lying down; tucked in curled up). A big
        // turn standing still turns the whole dog instead.
        let neck = sim.spine.sample(at: 0.2).point
        let dir = bodyDirection
        var want = 0.0
        var raw = 0.0
        let sniffing = activityNow == .sniff && sniffStop > 0
        if case .lapping = errand, let d = den {
            want = dir.signedAngle(to: d.bowl - neck)
        } else if sniffing {
            want = 0.35 * sin(time * 2.3)
        } else if let target = attendPoint ?? (activityNow == .nap ? nil : pointer),
                  target.distance(to: neck) < 9 * L || activityNow == .watch || activityNow == .herd {
            raw = dir.signedAngle(to: target - neck)
            want = raw
        }
        if abs(look.curl) > 0.05 { want = -look.curl * 0.9 }
        let lying = look.rest > 0.3
        let limit = abs(look.curl) > 0.05 ? 0.95 : (lying ? 0.32 : tuning.headLimit)
        headWant = GMath.clamp(want, -limit, limit)
        headAngle = GMath.damp(headAngle, headWant, rate: 5, dt: dt)
        if abs(raw) > 0.95, posture.isStanding, goal == nil, turnCooldown <= 0,
           [.idle, .watch].contains(activityNow), let target = attendPoint ?? pointer {
            sim.rest(1e5, facing: (target - sim.locomotion.position).angle)
            turnCooldown = 1.2
        }
        look.headTilt = GMath.damp(look.headTilt, tiltTime > 0.2 ? tiltSide : 0, rate: 7, dt: dt)
        let wantDrop = sniffing ? 0.75 : 0.0
        if errand == .none { look.headDrop = GMath.damp(look.headDrop, wantDrop, rate: 6, dt: dt) }

        // Play bow: before zoomies, after a nip, and the stretch on getting up.
        bowHold = max(0, bowHold - dt)
        var wantBow = bowHold > 0 ? 1.0 : 0.0
        if let t = stretchTime {
            // Front down, rump up, a long reach forward, then up again.
            let u = t / 1.7
            wantBow = sin(.pi * min(1, u * 1.4)) * (u < 0.72 ? 1 : 0)
            look.stretch = u < 1 ? sin(.pi * u) : 0
        } else {
            look.stretch = GMath.damp(look.stretch, 0, rate: 6, dt: dt)
        }
        bow = GMath.damp(bow, wantBow * (1 - look.rest), rate: 7, dt: dt)
        look.bow = bow
        // A shake-off: a quick twist back and forth, dying away.
        if let t = shakeTime {
            let u = t / 0.95
            look.shake = 0.2 * sin(2 * .pi * 6.5 * t) * sin(.pi * u)
        } else {
            look.shake = 0
        }

        // Dreams: now and then the paws twitch in his sleep (lying flat).
        if asleep, look.rest > 0.9 {
            twitchTimer -= dt
            if twitchTimer <= 0, twitchLeft <= 0 {
                twitchLeft = rng.range(0.8, 1.6)
                twitchTimer = rng.range(3, 9)
                twitchLegs = LegID.allCases.map { _ in rng.chance(0.5) ? rng.range(0.6, 1) : 0 }
                if twitchLegs.allSatisfy({ $0 == 0 }) { twitchLegs[rng.chance(0.5) ? 2 : 3] = 1 }
            }
        }
        twitchLeft = max(0, twitchLeft - dt)
        for i in 0..<4 {
            let on = twitchLeft > 0 ? twitchLegs[i] * GMath.smoothstep(0, 0.2, twitchLeft) : 0
            look.twitch[i] = on * 0.2 * sin(time * 2 * .pi * (8 + Double(i)) + Double(i))
        }
    }

    // MARK: The den

    private func startDrink() {
        guard let d = den else { return }
        let L = simulation.settings.length
        let from = simulation.locomotion.position
        // Stand by the bowl, on his side of it, with his muzzle over the water
        // (the simulation steers the head end; the snout is a little ahead).
        let snout = meshPainter?.snout(mammalPose) ?? mammalPose.frame(at: 0).point
        let ahead = GMath.clamp(snout.distance(to: from), 0.04 * L, 0.2 * L)
        let spot = d.bowl + (from - d.bowl).normalized(or: Vec2(-1, 0)) * max(ahead - 0.6 * d.bowlRadius, 0.02 * L)
        errand = .toBowl
        activityNow = .errand
        go(to: spot, pace: tuning.walkPace)
    }

    private func startToy() {
        guard let d = den else { start(.idle); return }
        let L = simulation.settings.length
        errand = .toToy(carry: rng.chance(0.5))
        activityNow = .errand
        go(to: d.toy - (d.toy - simulation.locomotion.position).normalized() * (0.1 * L), pace: tuning.walkPace)
    }

    private func endErrand() {
        if den?.toyHeld == true {
            den?.toyHeld = false
            den?.toy = (meshPainter?.snout(mammalPose) ?? mammalPose.frame(at: 0).point)
        }
        errand = .none
    }

    private func finishErrand(idle seconds: Double) {
        endErrand()
        stopHere()
        setActivity(.idle, length: seconds)
    }

    private func updateDen(_ dt: Double) {
        guard var d = den else { return }
        let sim = simulation
        let L = sim.settings.length
        // The toy rolls to a stop, bouncing off the walls.
        if !d.toyHeld, d.toyVelocity.length > 1e-3 {
            d.toy += d.toyVelocity * dt
            d.toyAngle += d.toyVelocity.length / (0.1 * L) * dt * 0.5
            d.toyVelocity = d.toyVelocity * exp(-2.4 * dt)
            for area in sim.world.areas.prefix(1) {
                let m = 0.12 * L
                if d.toy.x < area.minX + m || d.toy.x > area.maxX - m { d.toyVelocity.x *= -0.6 }
                if d.toy.y < area.minY + m || d.toy.y > area.maxY - m { d.toyVelocity.y *= -0.6 }
                d.toy = area.insetBy(m).clamp(d.toy)
            }
            if d.toyVelocity.length < 0.02 * L { d.toyVelocity = .zero }
        }
        den = d

        let snout = meshPainter?.snout(mammalPose) ?? mammalPose.frame(at: 0).point
        switch errand {
        case .none:
            // Thirsty after a trip out: a drink the next chance he gets.
            if thirsty, d.water > 0.05, sim.homeTrip == .none, [.idle, .sniff, .watch, .sploot].contains(activityNow) {
                startDrink()
            }
        case .toBowl:
            if snout.distance(to: d.bowl) < d.bowlRadius * 0.4 || (goal == nil && !goalPending) {
                stopHere(facing: (d.bowl - sim.locomotion.position).angle)
                errand = .lapping(0)
            }
        case .lapping(var t):
            t += dt
            look.headDrop = GMath.damp(look.headDrop, 1, rate: 6, dt: dt)
            let lapping = t > 0.4 && d.water > 0.02
            // Quick laps, about four a second; each one takes a little water.
            look.tongue = lapping ? max(0, sin(t * 2 * .pi * 3.6)) : GMath.damp(look.tongue, 0, rate: 10, dt: dt)
            if lapping {
                d.water = max(0, d.water - 0.045 * dt)
                lapTick += dt * 3.6
                if lapTick >= 1 { lapTick -= 1; laps &+= 1 }
            }
            den = d
            errand = .lapping(t)
            if t > 6.5 || d.water <= 0.02 {
                thirsty = false
                needs.thirst = 0
                finishErrand(idle: rng.range(1.5, 3))
            }
        case .toToy(let carry):
            if snout.distance(to: d.toy) < 0.12 * L || (goal == nil && !goalPending) {
                if carry {
                    // Brings it to the front of the den, sits and waits.
                    den?.toyHeld = true
                    let world = sim.world.areas.first ?? Rect(x: 0, y: 0, width: 4 * L, height: 3 * L)
                    let spot = world.insetBy(0.6 * L).clamp(Vec2(world.center.x + rng.range(-0.4, 0.4) * L, world.minY + 0.6 * L))
                    errand = .carrying(spot)
                    go(to: spot, pace: tuning.walkPace)
                } else {
                    stopHere(facing: (d.toy - sim.locomotion.position).angle)
                    errand = .nudging(0)
                }
            }
        case .nudging(var t):
            t += dt
            look.headDrop = GMath.damp(look.headDrop, t < 0.5 ? 0.7 : 0, rate: 8, dt: dt)
            if t >= 0.5, t - dt < 0.5 {
                // A push with the nose: it rolls away.
                den?.toyVelocity = sim.locomotion.forward * (rng.range(0.9, 1.5) * L)
            }
            errand = .nudging(t)
            if t > 1.0 {
                needs.boredom = max(0, needs.boredom - 0.3)
                finishErrand(idle: rng.range(1, 2.5))
            }
        case .carrying:
            if goal == nil, !goalPending {
                stopHere(facing: -.pi / 2)
                posture.request(.sit)
                errand = .presenting(0)
            }
        case .presenting(var t):
            t += dt
            errand = .presenting(t)
            look.headDrop = GMath.damp(look.headDrop, 0, rate: 6, dt: dt)
            if t > 4.5 {
                needs.boredom = max(0, needs.boredom - 0.4)
                den?.toyHeld = false
                den?.toy = snout + mammalPose.headDirection * (0.06 * L)
                finishErrand(idle: rng.range(1.5, 3))
            }
        }
        if case .lapping = errand {} else if case .nudging = errand {} else {
            look.tongue = GMath.damp(look.tongue, 0, rate: 10, dt: dt)
        }
    }

    // MARK: Pose

    private static let centreTs: [Double] = stride(from: 0.0, through: 1.0, by: 0.05).map { $0 }

    /// A dog's back from the simulation's path: stiff (it bends evenly and
    /// only so far), straight when lying flat, round when curled up, with
    /// the rump wiggle and a shake-off on top.
    private func makePose() -> MammalPose {
        let sim = simulation
        let L = sim.settings.length
        let spine = sim.spine
        let neckT = 0.2
        let neck = spine.sample(at: neckT).point
        let dir = bodyDirection
        let curl = GMath.clamp(look.curl, -1, 1)
        let bend = bendSmooth * (1 - 0.9 * look.rest) * (1 - abs(curl)) + curl * 2.7
        var centre: [(t: Double, point: Vec2)] = []
        var p = neck, tPrev = neckT
        for t in Self.centreTs {
            if t <= neckT {
                centre.append((t, neck + dir * ((neckT - t) * L)))
            } else {
                let frac = ((tPrev + t) / 2 - neckT) / (1 - neckT)
                p = p - dir.rotated(by: -bend * frac) * ((t - tPrev) * L)
                tPrev = t
                centre.append((t, p))
            }
        }
        // The rump swings about the middle of the back; the shoulders give
        // a little the other way.
        let pivot = neck - dir * (0.25 * L)
        let wiggle = tuning.wiggle * wiggleAmount * sin(stepPhase + 0.35)
        if abs(wiggle) > 1e-5 {
            centre = centre.map { c in
                let w = GMath.smoothstep(0.35, 0.95, c.t) - 0.25 * (1 - GMath.smoothstep(0.1, 0.45, c.t))
                return (c.t, pivot + (c.point - pivot).rotated(by: wiggle * w))
            }
        }
        // A shake-off twists the body about its middle.
        if abs(look.shake) > 1e-5 {
            let middle = neck - dir * (0.35 * L)
            centre = centre.map { c in (c.t, middle + (c.point - middle).rotated(by: look.shake * (c.t - 0.55) * 2.2)) }
        }
        let headDir = dir.rotated(by: headAngle - look.shake * 1.2)
        return MammalPose(length: L, centre: centre, headDirection: headDir, look: look)
    }

    // MARK: Drawn fallback (no painting)

    static func drawnBounds(_ pose: MammalPose) -> Rect {
        let pts = pose.centre.map(\.point)
        let b = Rect.bounding(pts) ?? Rect(x: 0, y: 0, width: 1, height: 1)
        let pad = 0.3 * pose.length
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }

    /// A simple corgi in flat shapes, for when no painting is installed.
    static func paintDrawn(_ pose: MammalPose, on canvas: GeckoCanvas) {
        let L = pose.length, look = pose.look
        let tan = RGBA(0.86, 0.55, 0.27), cream = RGBA(0.98, 0.93, 0.84), dark = RGBA(0.2, 0.14, 0.1)
        let shadow = PetPaint.shadowOffset(L)
        let w = 0.19 * L * (1 + 0.15 * look.rest) * (1 + look.breath * look.breathDepth)
        var outline: [Vec2] = []
        let ts = stride(from: 0.22, through: 1.0, by: 0.06).map { $0 }
        for t in ts { let f = pose.frame(at: t); outline.append(f.point + f.left * (w * (t > 0.85 ? 0.8 : 1))) }
        for t in ts.reversed() { let f = pose.frame(at: t); outline.append(f.point - f.left * (w * (t > 0.85 ? 0.8 : 1))) }
        canvas.fill(GPath.smoothClosed(outline.map { $0 + shadow }), color: RGBA(0, 0, 0, 0.18))
        canvas.fill(GPath.smoothClosed(outline), color: tan)
        canvas.fill(.circle(pose.frame(at: 0.95).point, 0.12 * L), color: cream)
        let neck = pose.frame(at: 0.2).point
        let hc = neck + pose.headDirection * (0.08 * L)
        canvas.fill(.circle(hc + shadow, 0.13 * L), color: RGBA(0, 0, 0, 0.18))
        canvas.fill(.circle(hc, 0.13 * L), color: tan)
        let left = pose.headDirection.perpendicular
        for s in [-1.0, 1.0] {
            canvas.fill(.ellipse(center: hc - pose.headDirection * (0.04 * L) + left * (s * 0.1 * L), rx: 0.05 * L, ry: 0.08 * L,
                                 angle: pose.headDirection.angle + s * 0.4), color: tan)
        }
        canvas.fill(.ellipse(center: hc + pose.headDirection * (0.08 * L), rx: 0.06 * L, ry: 0.045 * L, angle: pose.headDirection.angle),
                    color: cream)
        canvas.fill(.circle(hc + pose.headDirection * (0.13 * L), 0.018 * L), color: dark)
    }

    // MARK: Den props

    /// A steel bowl; the water inside shrinks and darkens as the level drops.
    static func paintBowl(_ d: Den, L: Double, on canvas: GeckoCanvas) {
        let r = d.bowlRadius
        canvas.fill(.circle(d.bowl + PetPaint.shadowOffset(L) * 0.6, r * 1.08), color: RGBA(0, 0, 0, 0.18))
        canvas.fill(.circle(d.bowl, r * 1.08), color: RGBA(0.62, 0.66, 0.7))
        canvas.fill(.circle(d.bowl, r * 0.86), color: RGBA(0.44, 0.47, 0.51))
        canvas.fill(.circle(d.bowl, r * 0.78), color: RGBA(0.55, 0.58, 0.62))
        if d.water > 0.01 {
            let wr = r * (0.36 + 0.42 * d.water)
            canvas.fill(.circle(d.bowl, wr), color: RGBA(0.36 + 0.1 * (1 - d.water), 0.62, 0.86, 0.9))
            canvas.fill(.ellipse(center: d.bowl + Vec2(-0.3 * wr, 0.35 * wr), rx: 0.35 * wr, ry: 0.14 * wr, angle: 0.5),
                        color: RGBA(1, 1, 1, 0.45))
        }
        // The rim's highlight.
        canvas.stroke(.ellipse(center: d.bowl, rx: r * 0.97, ry: r * 0.97), color: RGBA(0.85, 0.88, 0.9, 0.7), width: 0.012 * L)
    }

    /// A rope toy: two knots and a twisted rope between them.
    static func paintToy(at p: Vec2, angle: Double, L: Double, on canvas: GeckoCanvas) {
        let dir = Vec2.fromAngle(angle), half = 0.1 * L
        let a = p - dir * half, b = p + dir * half
        let sh = PetPaint.shadowOffset(L) * 0.5
        canvas.stroke(.polyline([a + sh, b + sh]), color: RGBA(0, 0, 0, 0.16), width: 0.05 * L)
        canvas.stroke(.polyline([a, b]), color: RGBA(0.93, 0.87, 0.74), width: 0.045 * L)
        for i in 0..<4 {
            let u = (Double(i) + 0.5) / 4
            let c = Vec2.lerp(a, b, u)
            canvas.stroke(.polyline([c - dir.perpendicular * (0.02 * L) - dir * (0.012 * L),
                                     c + dir.perpendicular * (0.02 * L) + dir * (0.012 * L)]),
                          color: RGBA(0.85, 0.27, 0.25), width: 0.012 * L)
        }
        for c in [a, b] {
            canvas.fill(.circle(c + sh, 0.045 * L), color: RGBA(0, 0, 0, 0.16))
            canvas.fill(.circle(c, 0.042 * L), color: RGBA(0.86, 0.3, 0.27))
            canvas.fill(.circle(c + Vec2(-0.012, 0.012) * L, 0.016 * L), color: RGBA(1, 0.6, 0.55, 0.6))
        }
    }
}
