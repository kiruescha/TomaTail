import Foundation

/// Leo, the corgi: playful but not a pest. A short-legged waddle with a
/// clear rump wiggle in time with quick little steps, real breathing (slower
/// and deeper asleep), a head that follows the pointer within the neck's
/// reach, now and then a bouncy trot, a play bow or a burst of zoomies, and
/// long calm rests flat on his belly ("frog" pose) in between.
///
/// At home in the notch (`furnishDen`) he has a water bowl he laps from
/// after a trip out (the water level drops) and a rope toy he nudges or
/// carries about; asleep there his paws twitch (dreams) and he snores
/// (`snores` counts the breaths; the app plays a very quiet sound).
///
/// Like the chameleon, it runs on `GeckoSimulation` (behaviour, windows,
/// pointer, home trips) and adds its own body on top: the simulated spine,
/// straightened (a dog's back is stiff), carries the painted body from the
/// snout (t = 0) to the rump (t = 1).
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
        /// How straight the back is held (0: bends like a lizard, 1: rigid).
        public var stiffness = 0.6
        /// Seconds between zoomies (then a coin flip), scaled by the speed setting.
        public var zoomiesEvery = (240.0, 540.0)
        /// Chance that a walk is a bouncy trot.
        public var bouncyChance = 0.22
        /// Lies down after standing still this long (s).
        public var lieDownAfter = 1.6
        public init() {}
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

    /// What he is up to in the den, on top of the behaviour.
    public enum Errand: Equatable, Sendable {
        case none
        case toBowl
        case lapping(Double)
        case toToy(carry: Bool)
        case nudging(Double)
        case carrying(Vec2)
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
    /// Wants a drink: laps from the bowl at the next chance (den only).
    public var thirsty = false
    /// Counts snoring breaths (asleep in the den); the app plays a sound per change.
    public private(set) var snores = 0
    /// Counts water-bowl laps (the app may play a tiny sound).
    public private(set) var laps = 0
    /// True while zoomies are on.
    public private(set) var zooming = false

    private var windowsOn = false
    private var frame = 0
    private var rng: SeededRandom
    private var time = 0.0
    private var userPaused = false
    private var gettingUp = false
    private var restLinear = 0.0
    private var still = 0.0
    private var stepPhase = 0.0
    private var stepAmount = 0.0
    private var wiggleAmount = 0.0
    private var breathPhase = 0.0
    private var breathPeriod = 3.2
    private var breathDepth = 0.03
    private var pant = 0.0
    private var headAngle = 0.0
    private var bouncy = false
    private var bounceAmount = 0.0
    private var bow = 0.0
    private var bowHold = 0.0
    private var stretchTime: Double?
    private var lastState = BehaviourState.idle
    private var zoomTimer: Double
    private var zoomPending = false
    private var twitchTimer = 4.0
    private var twitchLeft = 0.0
    private var twitchLegs: [Double] = [0, 0, 0, 0]
    private var toyTimer = 14.0
    private var lastBreathSign = 1.0
    private var lapTick = 0.0

    public init(simulation: GeckoSimulation, seed: UInt64 = 0xD06) {
        self.simulation = simulation
        rng = SeededRandom(seed: seed ^ 0xC0461)
        meshPainter = Self.paintedRig.map { MammalMeshPainter(rig: $0) }
        zoomTimer = 90 + Double(seed % 120)
        // A dog: no sliding down the screen or lizard crawling, and longer rests.
        simulation.speciesTweaks(restFactor: 2.2, excluded: [.fall, .climb])
        simulation.setSettings(.init(length: simulation.settings.length * tuning.lengthFactor,
                                     speedMultiplier: simulation.settings.speedMultiplier * tuning.speedFactor))
        mammalPose = MammalPose(length: simulation.settings.length, centre: [], headDirection: Vec2(0, 1), look: MammalLook())
        mammalPose = makePose()
    }

    // MARK: Pet

    public func update(dt: Double, context: PetContext) {
        simulation.isPaused = userPaused || gettingUp
        simulation.step(dt: dt, cursor: context.cursor, scene: context.scene)
        windowsOn = context.scene != nil
        frame &+= 1
        let dt = min(dt, 0.1)
        if !userPaused {
            time += dt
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
        let a = simulation.activity
        if gettingUp || zooming || errand != .none || twitchLeft > 0 || abs(look.rest - (restLinear > 0.5 ? 1 : 0)) > 0.01
            || bow > 0.01 || stretchTime != nil || den?.toyVelocity.length ?? 0 > 0.5 { return .active }
        return meshPainter != nil && a == .gentle ? .active : a
    }

    public var isPaused: Bool {
        get { userPaused }
        set { userPaused = newValue; simulation.isPaused = newValue || gettingUp }
    }
    public var followsCursor: Bool {
        get { simulation.followsCursor }
        set { simulation.followsCursor = newValue }
    }

    public func configure(length: Double, speedMultiplier: Double) {
        simulation.setSettings(.init(length: length * tuning.lengthFactor, speedMultiplier: speedMultiplier * tuning.speedFactor))
        mammalPose = makePose()
    }

    public func setDisplays(_ areas: [Rect]) { simulation.setWorld(World(areas: areas)) }

    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool {
        standUpNow()
        simulation.walkIn(to: area, fromRight: fromRight)
        return true
    }

    public var statusLabel: String {
        if zooming { return "zoomies" }
        switch errand {
        case .lapping: return "lapping"
        case .toBowl: return "to bowl"
        case .toToy, .nudging, .carrying: return "toy"
        case .none: break
        }
        let s = simulation.state.rawValue
        return look.rest > 0.5 ? s + " (lying)" : (bouncy && simulation.state == .walk ? "bouncy trot" : s)
    }

    public var homeTrip: HomeTrip { simulation.homeTrip }
    public func goHome(door: Vec2) -> Bool {
        standUpNow()
        endErrand()
        simulation.goHome(door: door)
        return true
    }
    public func comeOut(door: Vec2, clearance: Double, celebrating: Bool) {
        standUpNow()
        simulation.comeOut(door: door, clearance: clearance, celebrating: celebrating)
    }
    public func settleAtHome(door: Vec2) { simulation.settleAtHome(door: door) }
    public func peek(door: Vec2) {
        standUpNow()
        simulation.peek(door: door)
    }

    @discardableResult
    public func attend(to point: Vec2?, turning: Bool) -> Bool {
        if point != nil { standUpNow() }
        simulation.attend(point, turns: turning)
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
        standUpNow()
        errand = .none
        startDrink()
    }

    /// Puts him to sleep now, lying down (previews, tests).
    public func sleepNow() {
        simulation.force(.sleep)
        restLinear = 1
        look.rest = 1
        still = 10
        mammalPose = makePose()
    }

    /// Starts zoomies now (previews, tests).
    public func zoomiesNow() {
        standUpNow()
        startZoomies()
    }

    // MARK: Body

    private static let moving: Set<BehaviourState> = [.walk, .run, .follow, .approach, .startle, .climb, .hide]

    private var wantsToMove: Bool {
        simulation.behaviour.target != nil || Self.moving.contains(simulation.state) || simulation.homeTrip.isInDoorway
            || simulation.homeTrip == .toDoor || simulation.isRunningLap
    }

    private func standUpNow() {
        restLinear = 0
        look.rest = 0
        gettingUp = false
        simulation.isPaused = userPaused
    }

    private func updateBody(_ dt: Double) {
        let sim = simulation
        let L = sim.settings.length
        let state = sim.state
        let speed = sim.locomotion.speed
        let movingNow = speed > 0.05 * L
        still = movingNow ? 0 : still + dt

        if state != lastState {
            if state == .walk { bouncy = rng.chance(tuning.bouncyChance) }
            if lastState == .sleep || lastState == .waking, !Self.moving.contains(state) || state == .walk {
                if rng.chance(0.7) { stretchTime = 0 }
            }
            if lastState == .run || zooming { pant = 1 }
            lastState = state
        }
        if zooming, !sim.isRunningLap, state != .run {
            zooming = false
            pant = 1
            if rng.chance(0.5) { bowHold = 0.8 }  // and one more bow: again?
        }

        // Lying down when resting for a while (always to sleep), getting up
        // before walking off (the simulation waits for it).
        let doorway = sim.homeTrip != .none
        let lie = !doorway && errand == .none && !zooming && (state == .sleep
            || (state == .idle && still > tuning.lieDownAfter && sim.behaviour.attendPoint == nil))
        let wantRest = lie && meshPainter?.rig.rest != nil || (lie && meshPainter == nil)
        if wantRest && !wantsToMove {
            restLinear = min(1, restLinear + dt / 0.95)
        } else {
            let quick = state == .startle || state == .notice ? 3.5 : 1.25
            restLinear = max(0, restLinear - dt * quick)
            if restLinear == 0, look.rest > 0, wantsToMove == false, rng.chance(0.4) { stretchTime = 0 }
        }
        let holding = restLinear > 0.06 && wantsToMove
        if holding != gettingUp {
            gettingUp = holding
            sim.isPaused = userPaused || gettingUp
        }
        look.rest = GMath.easeInOut(restLinear)

        // Steps: quick little ones, phase from the distance covered, so the
        // feet never slide.
        let run = state == .run || zooming
        let cycle = tuning.cycle * (run ? 1.7 : 1) * L
        stepPhase += 2 * .pi * speed * dt / cycle
        let wantSteps = GMath.smoothstep(0.02 * L, 0.25 * L, speed) * (1 - look.rest)
        stepAmount = GMath.damp(stepAmount, wantSteps, rate: 8, dt: dt)
        look.stride = run ? 0.13 : 0.085
        for leg in LegID.allCases {
            // Trot: diagonal pairs together; the hind pair a touch behind.
            let off = (leg.diagonalGroup == 0 ? 0 : Double.pi) + (leg.isFront ? 0 : 0.35)
            let phase = stepPhase + off
            look.legSwing[leg.rawValue] = sin(phase) * stepAmount
            look.legLift[leg.rawValue] = max(0, cos(phase)) * stepAmount
        }
        // The waddle: the rump swings to the side of the hind leg that is
        // planted, once per step cycle; a run has less of it.
        let wantWiggle = (run ? 0.45 : 1) * GMath.smoothstep(0.02 * L, 0.2 * L, speed) * (1 - look.rest)
        wiggleAmount = GMath.damp(wiggleAmount, wantWiggle, rate: 6, dt: dt)
        // Bounce: a bouncy trot or a gallop.
        let wantBounce = ((bouncy && state == .walk) || run) && movingNow ? 1.0 : 0.0
        bounceAmount = GMath.damp(bounceAmount, wantBounce, rate: 5, dt: dt)
        look.bounce = bounceAmount * abs(sin(stepPhase)) * (run ? 1 : 0.8)

        // Breathing: slow and deep asleep, quicker on the move, a pant after
        // a run.
        pant = max(0, pant - dt / 9)
        let (period, depth): (Double, Double) = switch state {
        case .sleep: (4.6, 0.055)
        case .idle, .watch, .look, .attend: (3.1, 0.032)
        case .walk, .follow, .approach: (1.7, 0.03)
        case .run, .startle, .pounce: (0.9, 0.028)
        default: (2.4, 0.03)
        }
        breathPeriod = GMath.damp(breathPeriod, pant > 0.2 ? 0.45 : period, rate: 1.5, dt: dt)
        breathDepth = GMath.damp(breathDepth, pant > 0.2 ? 0.026 : depth, rate: 1.5, dt: dt)
        breathPhase += 2 * .pi * dt / breathPeriod
        // A breath fills quicker than it empties.
        let s = sin(breathPhase)
        look.breath = s > 0 ? pow(s, 0.8) : -pow(-s, 1.25)
        look.breathDepth = breathDepth
        if state == .sleep, look.rest > 0.9, den != nil {
            if s > 0.3, lastBreathSign < 0 { snores &+= 1 }
            lastBreathSign = s > 0.3 ? 1 : (s < -0.3 ? -1 : lastBreathSign)
        }

        // The head follows where the simulation looks (the pointer, things
        // of interest), smoothly and within the neck's reach; lying down it
        // rests along the body.
        let neck = sim.spine.sample(at: 0.2).point
        let dir = (neck - sim.spine.sample(at: 0.6).point).normalized(or: sim.locomotion.forward)
        let looking = Vec2.fromAngle(sim.locomotion.heading + sim.headTurn)
        var want = dir.signedAngle(to: looking)
        if case .lapping = errand, let d = den { want = dir.signedAngle(to: d.bowl - neck) }
        want = GMath.clamp(want, -0.6, 0.6) * (1 - 0.6 * look.rest)
        headAngle += (want - headAngle) * (1 - exp(-dt * 9))

        // Play bow: before a pounce at the pointer (the crouch), and before zoomies.
        bowHold = max(0, bowHold - dt)
        let wantBow = max(sim.behaviour.pounceWiggle > 0.05 ? 1 : 0, bowHold > 0 ? 1 : 0) * (1 - look.rest)
        bow = GMath.damp(bow, wantBow, rate: 7, dt: dt)
        look.bow = bow

        // A long stretch after getting up.
        if let t = stretchTime {
            let u = t / 1.6
            look.stretch = u < 1 ? sin(.pi * u) : 0
            stretchTime = u < 1 ? t + dt : nil
        } else {
            look.stretch = GMath.damp(look.stretch, 0, rate: 6, dt: dt)
        }

        // Dreams: now and then the paws twitch in his sleep.
        if state == .sleep, look.rest > 0.9 {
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

        // Zoomies, now and then, out on the desktop when nothing else is on.
        if den == nil, sim.homeTrip == .none, !zooming {
            zoomTimer -= dt * sim.settings.speedMultiplier / tuning.speedFactor
            if zoomTimer <= 0 {
                zoomTimer = rng.range(tuning.zoomiesEvery.0, tuning.zoomiesEvery.1)
                zoomPending = rng.chance(0.55)
            }
            if zoomPending, [.idle, .look].contains(state), !sim.behaviour.attention.isEngaged, look.rest < 0.05 {
                zoomPending = false
                startZoomies()
            }
        }
    }

    private func startZoomies() {
        let sim = simulation
        let L = sim.settings.length
        let c = sim.locomotion.position, a0 = sim.locomotion.heading
        // A figure of eight beside where it stands.
        let r = rng.range(1.3, 2.0) * L
        let side = rng.sign()
        var pts: [Vec2] = []
        for loop in [side, -side] {
            let centre = c + Vec2.fromAngle(a0 + loop * .pi / 2) * r
            let start = a0 - loop * .pi / 2
            for i in 1...6 { pts.append(centre + Vec2.fromAngle(start + loop * Double(i) * (2 * .pi / 6)) * r) }
        }
        bowHold = 0.7
        zooming = true
        sim.runLap(pts)
    }

    // MARK: The den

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

        let state = sim.state
        let snout = meshPainter?.snout(mammalPose) ?? mammalPose.frame(at: 0).point
        switch errand {
        case .none:
            guard sim.homeTrip == .none, state != .sleep, state != .waking else { return }
            if thirsty, d.water > 0.05, [.idle, .look, .walk, .curious].contains(state) {
                standUpNow()
                startDrink()
                return
            }
            toyTimer -= dt
            if toyTimer <= 0, [.idle, .look].contains(state) {
                toyTimer = rng.range(18, 45)
                guard rng.chance(0.6) else { return }
                standUpNow()
                errand = .toToy(carry: rng.chance(0.45))
                sim.errand(to: d.toy - (d.toy - sim.locomotion.position).normalized() * (0.1 * L))
            }
        case .toBowl:
            if snout.distance(to: d.bowl) < d.bowlRadius * 0.4 || (sim.behaviour.target == nil && sim.locomotion.speed < 0.05 * L) {
                sim.rest(30, facing: (d.bowl - sim.locomotion.position).angle)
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
                endErrand()
                sim.rest(rng.range(1.5, 3))
            }
        case .toToy(let carry):
            if snout.distance(to: d.toy) < 0.12 * L || sim.behaviour.target == nil {
                if carry {
                    den?.toyHeld = true
                    let world = sim.world.areas.first ?? Rect(x: 0, y: 0, width: 4 * L, height: 3 * L)
                    let spot = world.insetBy(0.6 * L).clamp(sim.locomotion.position
                        + Vec2.fromAngle(rng.range(0, 2 * .pi)) * (rng.range(1.2, 2.2) * L))
                    errand = .carrying(spot)
                    sim.errand(to: spot)
                } else {
                    sim.rest(1.2, facing: (d.toy - sim.locomotion.position).angle)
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
            if t > 1.0 { endErrand() }
        case .carrying(let spot):
            if sim.locomotion.position.distance(to: spot) < 0.2 * L || sim.behaviour.target == nil {
                den?.toyHeld = false
                den?.toy = snout + mammalPose.headDirection * (0.06 * L)
                endErrand()
                sim.rest(rng.range(1.5, 3))
            }
        }
        if case .lapping = errand {} else if case .nudging = errand {} else {
            look.headDrop = GMath.damp(look.headDrop, 0, rate: 6, dt: dt)
            look.tongue = GMath.damp(look.tongue, 0, rate: 10, dt: dt)
        }
    }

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
        simulation.errand(to: spot)
    }

    private func endErrand() {
        if den?.toyHeld == true {
            den?.toyHeld = false
            den?.toy = (meshPainter?.snout(mammalPose) ?? mammalPose.frame(at: 0).point)
        }
        errand = .none
        simulation.endErrand()
    }

    // MARK: Pose

    private static let centreTs: [Double] = stride(from: 0.0, through: 1.0, by: 0.05).map { $0 }

    /// The simulated spine, straightened and wiggled into a dog's back.
    private func makePose() -> MammalPose {
        let sim = simulation
        let L = sim.settings.length
        let spine = sim.spine
        let neckT = 0.2
        let neck = spine.sample(at: neckT).point
        let dir = (neck - spine.sample(at: 0.6).point).normalized(or: sim.locomotion.forward)
        let pivot = neck - dir * (0.25 * L)
        // Lying flat (the frog pose) the back is straight, whatever the
        // simulation's curled-up spine says.
        let stiffness = tuning.stiffness + (1 - tuning.stiffness) * 0.9 * look.rest
        let wiggle = tuning.wiggle * wiggleAmount * sin(stepPhase + 0.35)
        var centre: [(t: Double, point: Vec2)] = Self.centreTs.map { t in
            let line = neck + dir * ((neckT - t) * L)
            let bent = t <= neckT ? line : Vec2.lerp(spine.sample(at: t).point, line, stiffness)
            return (t, bent)
        }
        // The rump swings about the middle of the back; the shoulders give
        // a little the other way.
        if abs(wiggle) > 1e-5 {
            centre = centre.map { c in
                let w = GMath.smoothstep(0.35, 0.95, c.t) - 0.25 * (1 - GMath.smoothstep(0.1, 0.45, c.t))
                return (c.t, pivot + (c.point - pivot).rotated(by: wiggle * w))
            }
        }
        return MammalPose(length: L, centre: centre, headDirection: dir.rotated(by: headAngle), look: look)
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
