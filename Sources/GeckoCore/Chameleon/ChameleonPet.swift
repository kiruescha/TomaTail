import Foundation

/// A pet built on the gecko's simulation (behaviour, gait, windows, cursor):
/// the gecko and the chameleon.
public protocol SimulatedPet: Pet {
    var simulation: GeckoSimulation { get }
    /// The head, which decides the display the frame clock follows.
    var head: Vec2 { get }
}

extension GeckoPet: SimulatedPet {}

/// The chameleon: shy, slow and very curious. It walks in hesitant, rocking
/// steps, rolls its tail into a spiral when it stops, looks around with two
/// independent turret eyes, catches the pointer with its tongue, and takes on
/// the colour of whatever it sits on, while always staying visible.
///
/// It reuses `GeckoSimulation` for everything that moves (behaviour, crawl
/// gait, windows, cursor play) and adds its own look on top.
public final class ChameleonPet: SimulatedPet {
    public struct Tuning: Sendable {
        /// Movement speed relative to the gecko (real chameleons are slow).
        public var speedFactor = 0.42
        /// Seconds the colour wave takes from head to tail tip.
        public var waveDuration = (1.5, 3.0)
        /// A new background must hold this long before the colour changes (s).
        public var settleTime = 1.0
        public var settleTimeMoving = 1.6
        /// Smallest OKLab change of background worth a colour change (a
        /// clear difference, not a shade or a passing shadow).
        public var minChange = 0.08
        /// At least this long from one colour change to the next (s), so it
        /// never flickers from one colour to another.
        public var minHold = 5.0
        /// How far the tongue reaches, in body lengths.
        public var tongueReach = 2.8
        /// Seconds between flies while it rests (one turns up, buzzes, gets caught).
        public var flyInterval = (10.0, 26.0)
        public init() {}
    }

    public let simulation: GeckoSimulation
    public let kind = PetKind.chameleon
    public let habitat = Habitat.freeRoam
    public var painter = ChameleonPainter()
    /// The painted, mesh-deformed look (nil: the vector painter). New
    /// chameleons start with `ChameleonPet.paintedRig`, set once by the app.
    public var meshPainter: ChameleonMeshPainter?
    nonisolated(unsafe) public static var paintedRig: ChameleonMeshRig?
    public var tuning = Tuning()
    public private(set) var look = ChameleonLook()
    private var pose: GeckoPose
    private var windowsOn = false
    private var frame = 0
    private var rng: SeededRandom
    private var time = 0.0

    // Colour.
    /// The background it has adapted to (nil: none yet, its own colours).
    public private(set) var adaptedTo: RGBA?
    private var candidate: OKLab?
    private var candidateTime = 0.0
    private var wave: (from: ChameleonPalette, start: Double, duration: Double)?
    private var lastChange = -1e9
    private var blend = ChameleonColour.tuning.blend
    private var stress = 0.0
    private var stressHold = 0.0
    private var pale = 0.0
    private var lastState = BehaviourState.idle

    // Body language.
    private var still = 0.0
    private var curlTarget = 0.0
    private var rockPhase = 0.0
    private var rockAmount = 0.0
    private var swayTimer = 4.0
    private var swayLeft = 0.0
    private var wanderAngle = 0.0
    private var wanderTimer = 1.0
    private var eyeAngles: [Double] = [0, 0]
    private var lastTongueShots = 0
    private var tongueTime: Double?
    private var tongueAim: Vec2?
    // The fly it catches now and then.
    private var flyTimer = 6.0
    private var fly: (anchor: Vec2, age: Double, life: Double, caught: Bool)?

    public init(simulation: GeckoSimulation, seed: UInt64 = 0xCAFE) {
        self.simulation = simulation
        meshPainter = Self.paintedRig.map { ChameleonMeshPainter(rig: $0) }
        rng = SeededRandom(seed: seed ^ 0x5EED)
        simulation.gaitOverride = .crawl
        simulation.tongueInsteadOfLunge = true
        // It likes the tongue: a still pointer gets it sooner and more often than the gecko's pounce.
        var attention = simulation.attentionTuning
        attention.pounceRadius = 2.7
        attention.pounceDelay = 0.9...1.9
        attention.pounceRefractory = 2.5...5
        simulation.attentionTuning = attention
        simulation.setSettings(.init(length: simulation.settings.length,
                                     speedMultiplier: simulation.settings.speedMultiplier * tuning.speedFactor))
        pose = simulation.pose()
        look.curlSide = rng.sign()
        look.tailCurl = 1
        curlTarget = 1
        still = 2
    }

    // MARK: Pet

    public func update(dt: Double, context: PetContext) {
        simulation.step(dt: dt, cursor: context.cursor, scene: context.scene)
        windowsOn = context.scene != nil
        pose = simulation.pose()
        frame &+= 1
        let dt = min(dt, 0.1)
        if !isPaused {
            time += dt
            updateBody(dt)
            updateFly(dt)
            updateEyes(dt)
            updateTongue(dt)
        }
        updateColour(dt, background: context.background)
    }

    public var layers: [PetLayer] {
        guard simulation.homeTrip != .home else { return [] }
        let pose = pose, look = look, painter = painter
        let drawLayer: DrawLayer = simulation.homeTrip.isInDoorway ? .menuBar : (windowsOn ? simulation.drawLayer : .top)
        if let mesh = meshPainter {
            return [PetLayer(id: "chameleon", kind: .moving, bounds: mesh.bounds(pose, look: look),
                             drawLayer: drawLayer, version: frame, paint: { mesh.paint(pose, look: look, on: $0) })]
        }
        return [PetLayer(id: "chameleon", kind: .moving, bounds: painter.bounds(pose, look: look),
                         drawLayer: drawLayer, version: frame,
                         paint: { painter.paint(pose, look: look, on: $0) })]
    }

    public var focus: Vec2 { simulation.locomotion.position }
    public var head: Vec2 { pose.body.first?.point ?? focus }
    /// The middle of the body: where the app samples the colour beneath.
    public var bodyCentre: Vec2 { pose.body.min { abs($0.t - 0.3) < abs($1.t - 0.3) }?.point ?? focus }
    public var activity: PetActivity {
        let a = paintedActivity
        // The painted look shows every step of a slow movement: no 30 fps
        // middle gear for it (drawing it costs about as much as the vector one).
        return meshPainter != nil && a == .gentle ? .active : a
    }

    private var paintedActivity: PetActivity {
        let a = simulation.activity
        if tongueTime != nil || fly != nil { return .active }
        if a == .calm && (wave != nil || stress > 0.02 || abs(look.tailCurl - curlTarget) > 0.02 || swayLeft > 0) {
            return .gentle
        }
        return a
    }
    public var isPaused: Bool {
        get { simulation.isPaused }
        set { simulation.isPaused = newValue }
    }
    public var followsCursor: Bool {
        get { simulation.followsCursor }
        set { simulation.followsCursor = newValue }
    }

    public func configure(length: Double, speedMultiplier: Double) {
        simulation.setSettings(.init(length: length, speedMultiplier: speedMultiplier * tuning.speedFactor))
        pose = simulation.pose()
    }

    public func setDisplays(_ areas: [Rect]) { simulation.setWorld(World(areas: areas)) }

    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool {
        simulation.walkIn(to: area, fromRight: fromRight)
        return true
    }

    public var statusLabel: String { simulation.state.rawValue }

    public var homeTrip: HomeTrip { simulation.homeTrip }
    public func goHome(door: Vec2) -> Bool { simulation.goHome(door: door); return true }
    public func comeOut(door: Vec2, clearance: Double, celebrating: Bool) { simulation.comeOut(door: door, clearance: clearance, celebrating: celebrating) }
    public func settleAtHome(door: Vec2) { simulation.settleAtHome(door: door) }
    public func peek(door: Vec2) { simulation.peek(door: door) }

    @discardableResult
    public func attend(to point: Vec2?, turning: Bool) -> Bool {
        simulation.attend(point, turns: turning)
        return true
    }

    // MARK: Colour

    private static let hiding: Set<BehaviourState> = [.notice, .approach, .watch, .pounce]

    private func updateColour(_ dt: Double, background: RGBA?) {
        let state = simulation.state
        if state != lastState {
            if state == .startle { stress = 1; stressHold = 0.9 }
            lastState = state
        }
        if stressHold > 0 { stressHold -= dt } else { stress *= exp(-dt / 0.6) }
        if stress < 0.01 { stress = 0 }
        let wantBlend = Self.hiding.contains(state) ? ChameleonColour.tuning.hidingBlend : ChameleonColour.tuning.blend
        blend = GMath.damp(blend, wantBlend, rate: 1.2, dt: dt)
        pale = GMath.damp(pale, state == .sleep ? 1 : 0, rate: state == .sleep ? 0.25 : 2, dt: dt)

        // A new background has to hold for a moment before the colour follows.
        if let background {
            let lab = OKLab(background)
            if let c = candidate, c.distance(to: lab) < tuning.minChange {
                candidate = OKLab.mix(c, lab, 0.3)
                candidateTime += dt
            } else {
                candidate = lab
                candidateTime = 0
            }
            let moving = simulation.locomotion.speed > 0.1 * simulation.settings.length
            let rested = wave == nil && time - lastChange >= tuning.minHold
            if rested, let c = candidate, candidateTime >= (moving ? tuning.settleTimeMoving : tuning.settleTime),
               adaptedTo.map({ OKLab($0).distance(to: c) > tuning.minChange }) ?? true {
                adapt(to: c.rgba)
            }
        }

        let current = ChameleonColour.palette(background: adaptedTo, blend: blend, stress: stress, pale: pale)
        look.palette = current
        if let w = wave {
            let u = (time - w.start) / w.duration
            if u >= 1 {
                wave = nil
                look.waveFront = 2
            } else {
                look.previous = w.from
                // From just ahead of the snout to just past the tail tip, eased.
                look.waveFront = -0.08 + 1.16 * GMath.easeInOut(GMath.clamp(u, 0, 1))
            }
        } else {
            look.previous = current
            look.waveFront = 2
        }
    }

    /// Starts a colour wave toward the background `colour` (also used by previews).
    public func adapt(to colour: RGBA?, instantly: Bool = false) {
        // Whatever is showing now becomes the colour the wave replaces.
        let showing = wave != nil && look.waveFront < 0.5 ? look.previous : look.palette
        adaptedTo = colour
        candidate = colour.map(OKLab.init)
        lastChange = time
        if instantly {
            wave = nil
            look.palette = ChameleonColour.palette(background: colour, blend: blend, stress: stress, pale: pale)
            look.previous = look.palette
            look.waveFront = 2
        } else {
            wave = (showing, time, rng.range(tuning.waveDuration.0, tuning.waveDuration.1))
        }
    }

    // MARK: Body language

    private func updateBody(_ dt: Double) {
        let L = simulation.settings.length
        let speed = simulation.locomotion.speed
        let state = simulation.state
        let moving = speed > 0.06 * L || state == .fall
        still = moving ? 0 : still + dt
        // Rolls the tail up once it has stood still for a moment, unrolls to walk.
        curlTarget = (still > 0.7 && state != .ride && state != .startle) ? 1 : 0
        look.tailCurl = GMath.damp(look.tailCurl, curlTarget, rate: curlTarget > look.tailCurl ? 0.9 : 3.0, dt: dt)
        if look.tailCurl < 0.02 && curlTarget == 0 { look.curlSide = rng.sign() }

        // The hesitant rocking walk, and now and then a leaf-in-the-wind sway at rest.
        if !moving && simulation.behaviour.isRestful {
            swayTimer -= dt
            if swayTimer <= 0 {
                swayLeft = rng.range(1.8, 3.2)
                swayTimer = rng.range(8, 20)
            }
        } else {
            swayTimer = max(swayTimer, 2)
        }
        swayLeft = max(0, swayLeft - dt)
        let walkRock = GMath.smoothstep(0.02 * L, 0.2 * L, speed)
        let want = max(walkRock, swayLeft > 0 ? 0.55 : 0)
        rockAmount = GMath.damp(rockAmount, want, rate: 3, dt: dt)
        rockPhase += dt * 2 * .pi * (moving ? 1.1 : 0.7)
        look.rock = Vec2.fromAngle(simulation.locomotion.heading) * (sin(rockPhase) * 0.028 * L * rockAmount)
    }

    /// Each eye turret looks its own way. When something really interests it
    /// (the pointer, a curious spot) both eyes lock on.
    private func updateEyes(_ dt: Double) {
        let heading = pose.heading.angle
        let behaviour = simulation.behaviour
        let engaged = behaviour.attention.isEngaged || behaviour.state == .curious || behaviour.state == .pounce
            || behaviour.state == .attend || look.fly != nil
        wanderTimer -= dt
        if wanderTimer <= 0 {
            wanderAngle = rng.range(-2.4, 2.4)  // it can look almost straight back
            wanderTimer = rng.range(0.7, 2.8)
        }
        for i in 0..<2 {
            let gaze = pose.eyes.indices.contains(i) ? pose.eyes[i].pupilOffset : .zero
            let gazeAngle = gaze.length > 1e-6 ? gaze.angle : heading
            // Eye 0 follows the gaze; eye 1 wanders unless something is interesting.
            let target: Double
            if let f = look.fly, i < pose.eyes.count {
                target = (f - pose.eyes[i].center).angle  // both eyes on the fly
            } else if i == 0 || engaged || behaviour.lookTarget != nil && behaviour.state != .idle {
                target = gazeAngle
            } else {
                // Wander on its own side of the head.
                target = heading + wanderAngle
            }
            let diff = GMath.wrapAngle(target - eyeAngles[i])
            eyeAngles[i] += diff * (1 - exp(-dt * (engaged ? 14 : 9)))
            look.eyeDirections[i] = Vec2.fromAngle(eyeAngles[i])
        }
    }

    /// Shoots the tongue at `p` right away (previews; behaviour does it on its own).
    public func shootTongue(at p: Vec2) {
        tongueTime = 0
        tongueAim = p
    }

    /// Now and then, while it rests, a fly turns up in front of it, buzzes
    /// about, both eyes lock on, and the tongue gets it.
    private func updateFly(_ dt: Double) {
        let L = simulation.settings.length
        let state = simulation.state
        let calm = [.idle, .look, .grip].contains(state) && !simulation.behaviour.attention.isEngaged
        guard var f = fly else {
            look.fly = nil
            guard calm, tongueTime == nil else { return }
            flyTimer -= dt
            guard flyTimer <= 0 else { return }
            flyTimer = rng.range(tuning.flyInterval.0, tuning.flyInterval.1)
            let heading = simulation.locomotion.heading
            for _ in 0..<6 {
                let p = head + Vec2.fromAngle(heading + rng.range(-0.9, 0.9)) * (rng.range(1.2, 2.2) * L)
                if simulation.world.contains(p, margin: 0.3 * L) {
                    fly = (p, 0, rng.range(1.4, 3.0), false)
                    break
                }
            }
            return
        }
        f.age += dt
        // It wanders off if the chameleon gets busy with something else.
        if !f.caught && !calm && tongueTime == nil { fly = nil; look.fly = nil; return }
        if !f.caught {
            let t = f.age
            let buzz = Vec2(sin(t * 7.3) + 0.5 * sin(t * 13.1), cos(t * 5.9) + 0.4 * sin(t * 11.7)) * (0.12 * L)
            look.fly = f.anchor + buzz + Vec2(sin(t * 0.9), cos(t * 1.3)) * (0.15 * L)
            if f.age >= f.life, tongueTime == nil { shootTongue(at: look.fly!) }
            if tongueTime != nil { tongueAim = look.fly }
            if look.tongueOut > 0.97 { f.caught = true }
        } else {
            // Caught: it rides the tongue back in, then it's gone.
            look.fly = look.tongueTip.map { tip in Vec2.lerp(head, tip, look.tongueOut) }
            if tongueTime == nil || look.tongueOut < 0.05 { fly = nil; look.fly = nil; return }
        }
        look.flyAge = f.age
        fly = f
    }

    private func updateTongue(_ dt: Double) {
        let shots = simulation.behaviour.tongueShots
        if shots != lastTongueShots {
            lastTongueShots = shots
            tongueTime = 0
            tongueAim = simulation.behaviour.tongueTarget
        }
        guard var t = tongueTime else { look.tongueOut = 0; look.chew = 0; return }
        t += dt
        tongueTime = t
        let L = simulation.settings.length
        if var aim = tongueAim {
            let snout = head
            let reach = tuning.tongueReach * L
            if aim.distance(to: snout) > reach { aim = snout + (aim - snout).normalized() * reach }
            look.tongueTip = aim
        }
        switch t {
        case ..<0.1: look.tongueOut = GMath.easeInOut(t / 0.1)
        case ..<0.28: look.tongueOut = 1
        case ..<0.62: look.tongueOut = 1 - GMath.easeInOut((t - 0.28) / 0.34)
        default: look.tongueOut = 0
        }
        // Chews contentedly afterwards.
        look.chew = t > 0.62 && t < 2.4 ? max(0, sin((t - 0.62) * 2 * .pi * 2.2)) : 0
        if t >= 2.4 { tongueTime = nil; look.tongueTip = nil; look.chew = 0 }
    }
}
