import Foundation

/// What the gecko is doing. Each state sets movement goals and an
/// `Expression` (pose targets); the simulation damps the pose toward those
/// targets, so switching states never snaps.
public enum BehaviourState: String, CaseIterable, Sendable {
    /// Resting: breathing, blinking, glancing around, tail swaying.
    case idle
    /// Wandering to a spot with a trot gait.
    case walk
    /// A dash: faster gait, bigger body wave, tail swinging.
    case run
    /// Standing still, turning the head (and the body if needed) to look at things.
    case look
    /// Slow crawl gait, one foot at a time.
    case climb
    /// Just stopped: toes splay, pads press, a brief squash.
    case grip
    /// Lost grip: slides down the screen with flailing legs.
    case fall
    /// Napping: eyes closed, tail curled, slow deep breaths.
    case sleep
    /// Waking up from a nap: blinks and stretches.
    case waking
    /// Something caught its eye: quick head turns, wide eyes, big pupils.
    case curious

    // Cursor-driven states (Phase 3). Entered only through `CursorAttention`.

    /// Just spotted the pointer: freezes, eyes wide, then turns to look.
    case notice
    /// Creeps low and slow toward a comfortable watching distance.
    case approach
    /// Stands and watches the pointer, head tracking it, the odd head tilt.
    case watch
    /// Goes after a moving pointer, walking or running depending on distance.
    case follow
    /// A fast flick nearby: darts away, then cautiously looks back.
    case startle
    /// The pointer sat still close by: crouch, wiggle, lunge, stop just short.
    case pounce

    // Window states (Phase 4).

    /// Its window is being moved: holds on tight, looks where it's going.
    case ride
    /// Sneaks behind a window, waits, then peeks out from the edge.
    case hide

    // App events.

    /// Something is being dragged around (a file for the tray): eases to a
    /// stop and follows it with its head, turning to face it when it must.
    case attend

    /// States that only make sense while paying attention to the pointer.
    public static let cursorDriven: Set<BehaviourState> = [.notice, .approach, .watch, .follow, .startle, .pounce]
    public var isCursorDriven: Bool { Self.cursorDriven.contains(self) }
    /// States that need windows on screen.
    public static let windowDriven: Set<BehaviourState> = [.ride, .hide]
    /// States the app asks for (a file being dragged).
    public static let appDriven: Set<BehaviourState> = [.attend]
}

/// Pose targets for one state. All values are damped by the simulation.
public struct Expression: Sendable, Equatable {
    /// Lid opening: 0 closed, 1 open.
    public var eyeOpen = 1.0
    /// Eye size multiplier (wide eyes > 1).
    public var eyeWide = 1.0
    /// Pupil size multiplier (dilated > 1).
    public var pupil = 1.0
    public var headScale = 1.0
    /// 0 toes together … 1 fully splayed.
    public var toeSpread = 0.6
    /// Toe pad size multiplier (pressing > 1).
    public var padScale = 1.08
    public var breathPeriod = 3.4
    public var breathDepth = 0.035
    /// Preferred bend per tail joint (radians, signed). 0 lets the idle sway decide.
    public var tailCurl = 0.0
    /// Amplitude of the tail swing.
    public var tailSwing = 0.05
    /// Multiplies how far the feet rest from the body (stretching > 1).
    public var legExtend = 1.0
    /// How far the head may turn relative to the body (radians).
    public var maxHeadYaw = 0.45

    public init() {}
}

/// Autonomous behaviour: a small state machine with weighted, randomized
/// choices and cooldowns. It only decides; `GeckoSimulation` moves the body.
public struct BehaviourMachine: Sendable {
    /// What the machine needs to know about the body each step.
    public struct Context: Sendable {
        public var position: Vec2
        public var heading: Double
        public var speed: Double
        /// Locomotion reached the current target.
        public var arrived: Bool
        /// A fall has come to rest.
        public var fallLanded: Bool
        public var world: World
        public var length: Double
        public var speedMultiplier: Double
        /// The mouse pointer, or nil when cursor interaction is off.
        public var cursor: CursorInput?
        /// Windows on screen (empty when window interaction is off) and the surface the gecko is on.
        public var scene: DesktopScene = .empty
        public var surface: Surface = .desktop

        public init(position: Vec2, heading: Double, speed: Double, arrived: Bool, fallLanded: Bool,
                    world: World, length: Double, speedMultiplier: Double, cursor: CursorInput? = nil,
                    scene: DesktopScene = .empty, surface: Surface = .desktop) {
            self.position = position; self.heading = heading; self.speed = speed; self.arrived = arrived
            self.fallLanded = fallLanded; self.world = world; self.length = length; self.speedMultiplier = speedMultiplier
            self.cursor = cursor
            self.scene = scene; self.surface = surface
        }
    }

    public private(set) var state: BehaviourState = .idle
    /// Seconds since the current state was entered.
    public private(set) var stateTime = 0.0

    // Movement goals.
    public private(set) var target: Vec2?
    public private(set) var cruiseSpeed = 0.0
    public private(set) var gaitMode: GaitMode = .trot
    public private(set) var waveGain = 1.0
    /// Multiplies the drawn body wave (defaults to `waveGain`; a dash draws more than it steers).
    public var drawnWave: Double { drawnWaveOverride ?? waveGain }
    /// Multiplies locomotion acceleration and braking (darts and lunges).
    public private(set) var accelScale = 1.0
    /// Turning speed limit (rad/s).
    public private(set) var maxTurnRate = 7.0
    /// Heading to turn toward on the spot (when there is no target).
    public private(set) var face: Double?

    // Animation goals.
    /// Point of interest for the head and eyes.
    public private(set) var lookTarget: Vec2?
    public private(set) var expression = Expression()
    /// 0…1: strength of the curious head wiggle and bob.
    public private(set) var curiousWiggle = 0.0
    /// How far to slide down in the current fall (points).
    public private(set) var fallDistance = 0.0
    /// Extra head turn (radians, signed) for a held head tilt while watching.
    public private(set) var headTilt = 0.0
    /// 0…1: hip shimmy and tail-tip twitch before a pounce.
    public private(set) var pounceWiggle = 0.0
    /// The chameleon: a pounce ends in a tongue shot at the pointer instead
    /// of a lunge (the body stays where it is).
    public var tongueInsteadOfLunge = false
    /// Species tweak: rests last this many times longer (a dog lies down
    /// for longer than a gecko pauses).
    public var restFactor = 1.0
    /// Species tweak: states it never picks on its own (a dog doesn't slide
    /// down the screen or crawl like a lizard).
    public var excludedStates: Set<BehaviourState> = []
    /// Species tuning of the pointer perception (distances in body sizes).
    public var attentionTuning: CursorAttention.Tuning {
        get { attention.tuning }
        set { attention.tuning = newValue }
    }
    /// Incremented for every tongue shot; `tongueTarget` is where it aimed.
    public private(set) var tongueShots = 0
    public private(set) var tongueTarget: Vec2?
    /// Incremented for a brief body squash (flinch, landing a lunge).
    public private(set) var squashPulses = 0
    /// Interest in the mouse pointer (species-agnostic perception and motivation).
    public private(set) var attention = CursorAttention()
    /// Going behind windows on purpose (hiding, sneaking out from under one)
    /// instead of climbing onto them.
    public private(set) var isSneaking = false
    /// Walking in on a new desktop: nothing distracts it until it's in.
    public private(set) var holdCourse = false
    /// True while the curious gecko is approaching its spot (it moves then).
    public var isMoving: Bool { target != nil }

    /// How many times each state was entered (diagnostics and tests).
    public private(set) var entries: [BehaviourState: Int] = [:]

    private var duration = 1.0
    private var cooldown: [BehaviourState: Double] = [:]
    private var afterGrip: BehaviourState = .idle
    private var embarrassed = false
    private var lookPoints: [(point: Vec2, dwell: Double)] = []
    private var glanceTimer = 0.0
    private var curiousSpot = Vec2.zero
    private var curiousPhase = 0
    private var phaseTime = 0.0
    private var lastRestWasLong = false
    private var sleepSide = 1.0
    private var nextStretch = 0.0
    private var stretchTime: Double?
    private var drawnWaveOverride: Double?
    private var cursorPhase = 0
    private var startleFrom = Vec2.zero
    private var tiltTimer = 0.0
    private var turningToCursor = false
    private var followRunning = false
    private var pendingFace: Double?
    private var rideQuiet = 0.0
    private var rideDirection = Vec2(1, 0)
    private var shakes = 0
    private var shookOff = false
    private var hidePlan: HidePlan?
    /// What it is attending to (`attend`), nil once it has gone.
    public private(set) var attendPoint: Vec2?
    /// Seconds since the attended thing went away.
    private var attendGone = 0.0
    private var attendTurns = true

    /// Where to sneak behind a window and peek out (world points).
    private struct HidePlan: Sendable {
        var window: UInt32
        var frame: Rect
        /// On the window edge; `inward` points under the window.
        var edge: Vec2
        var inward: Vec2
    }

    public init() {}

    // MARK: Update

    public mutating func update(dt: Double, context c: Context, rng: inout SeededRandom) {
        stateTime += dt
        phaseTime += dt
        for k in cooldown.keys { cooldown[k]! -= dt }

        if updateAttention(dt, c, &rng) { return }

        switch state {
        case .idle:
            glanceTimer -= dt
            if glanceTimer <= 0 {
                // The eyes wander to random nearby spots.
                glanceTimer = rng.range(0.8, 2.6)
                lookTarget = c.position + Vec2.fromAngle(c.heading + rng.range(-1.4, 1.4)) * (rng.range(1, 4) * c.length)
            }
            if stateTime >= duration { chooseNext(c, &rng) }

        case .walk, .run, .climb:
            lookTarget = target
            if c.arrived || target.map({ !c.world.contains($0, margin: 0) }) ?? true || stateTime > 25 {
                enter(.grip, c, &rng)
            }

        case .grip:
            if stateTime >= duration {
                let next = afterGrip
                afterGrip = .idle
                enter(next, c, &rng)
            }

        case .look:
            guard let current = lookPoints.first else { enter(.idle, c, &rng, rest: rng.range(0.4, 1.4)); break }
            lookTarget = current.point
            let want = (current.point - c.position).angle
            // Turn the body when the head alone can't reach.
            face = abs(GMath.wrapAngle(want - c.heading)) > expression.maxHeadYaw + 0.15 ? want : nil
            if phaseTime >= current.dwell {
                lookPoints.removeFirst()
                phaseTime = 0
            }

        case .curious:
            updateCurious(c, &rng)

        case .attend:
            updateAttend(dt, c, &rng)

        case .fall:
            if c.fallLanded || stateTime > 5 {
                afterGrip = .look
                embarrassed = true
                enter(.grip, c, &rng)
            }

        case .sleep:
            nextStretch -= dt
            if let t = stretchTime {
                // A tiny stretch in its sleep: legs and toes reach out, then relax.
                let s = sin(.pi * GMath.clamp(t / 1.6, 0, 1))
                expression.legExtend = 1 + 0.1 * s
                expression.toeSpread = 0.35 + 0.55 * s
                expression.headScale = 1 + 0.03 * s
                stretchTime = t + dt > 1.6 ? nil : t + dt
            } else if nextStretch <= 0 {
                stretchTime = 0
                nextStretch = rng.range(8, 14)
            }
            if stateTime >= duration { enter(.waking, c, &rng) }

        case .waking:
            let t = stateTime
            // Sleepy slits, half open, a firm blink, then wide awake.
            expression.eyeOpen = t < 0.45 ? 0.18 : t < 0.9 ? 0.75 : t < 1.05 ? 0.0 : 1.0
            let s = sin(.pi * GMath.clamp((t - 0.25) / 1.3, 0, 1))
            expression.legExtend = 1 + 0.13 * s
            expression.toeSpread = 0.5 + 0.5 * s
            expression.headScale = 1 + 0.05 * s
            if t >= 1.9 { enter(.idle, c, &rng, rest: rng.range(0.8, 2.0)) }

        case .notice:
            lookTarget = attention.gazeTarget ?? lookTarget
            faceCursor(c, delay: 0.25)  // freeze first, then turn if the head can't reach
            if stateTime >= duration { enterDrive(c, &rng) }

        case .watch:
            lookTarget = attention.gazeTarget ?? lookTarget
            faceCursor(c)
            // The odd head tilt: held to one side for a moment.
            tiltTimer -= dt
            if tiltTimer <= 0 {
                if headTilt != 0 {
                    headTilt = 0
                    tiltTimer = rng.range(2.0, 5.5)
                } else {
                    headTilt = rng.sign() * rng.range(0.28, 0.42)
                    tiltTimer = rng.range(0.6, 1.2)
                }
            }
            if attention.wantsPounce && stateTime > 0.8 {
                enter(.pounce, c, &rng)
            } else if stateTime > 0.5 && attention.drive == .follow {
                enter(.follow, c, &rng)
            } else if stateTime > 0.5 && attention.drive == .approach {
                enter(.approach, c, &rng)
            }

        case .approach, .follow:
            lookTarget = attention.gazeTarget ?? target
            guard retarget(c) else { enter(.watch, c, &rng); break }
            if state == .approach && attention.drive == .follow {
                enter(.follow, c, &rng)
                break
            }
            if state == .follow { setFollowPace(c, &rng) }
            let near = target.map { $0.distance(to: c.position) < 0.4 * c.length } ?? true
            if c.arrived || (attention.drive == .watch && (state == .approach || near)) || stateTime > 30 {
                enter(.watch, c, &rng)
            }

        case .ride:
            rideQuiet += dt
            lookTarget = c.position + rideDirection * (2 * c.length)
            if rideQuiet > 0.6 {
                if attention.isEngaged {
                    enter(.notice, c, &rng)
                } else {
                    embarrassed = true  // quick glances: did anyone see that?
                    enter(.look, c, &rng)
                }
            }

        case .hide:
            updateHide(dt, c, &rng)

        case .startle:
            updateStartle(c, &rng)

        case .pounce:
            updatePounce(c, &rng)
        }
    }

    // MARK: Cursor

    /// Runs perception and reacts to its events. True when it switched state.
    private mutating func updateAttention(_ dt: Double, _ c: Context, _ rng: inout SeededRandom) -> Bool {
        let sensitivity: Double = switch state {
        case .sleep: 0.35
        case .fall: 0
        case .waking: 0.6
        default: 1
        }
        let event = attention.update(dt: dt, cursor: c.cursor, observer: c.position, size: c.length,
                                     sensitivity: sensitivity, rng: &rng)
        if holdCourse { return false }  // walking in on a new desktop: no distractions
        if state == .attend { return false }  // the pointer is the thing it watches already
        switch event {
        case .startled(let from) where state != .fall:
            startleFrom = from
            enter(.startle, c, &rng)
            return true
        case .noticed where state == .sleep:
            enter(.waking, c, &rng)
            return true
        case .lostInterest where state.isCursorDriven:
            // Let a dart or a lunge play out; they end in idle when nobody is interested.
            if state == .startle || (state == .pounce && cursorPhase >= 2) { return false }
            leaveCursor(c, &rng)
            return true
        default:
            break
        }
        if attention.isEngaged && !state.isCursorDriven && Self.interruptible.contains(state) {
            enter(.notice, c, &rng)
            return true
        }
        if !attention.isEngaged && state.isCursorDriven && state != .startle && state != .pounce {
            leaveCursor(c, &rng)
            return true
        }
        // Peripheral glance: the eyes flick toward movement before it really notices.
        if !state.isCursorDriven, let g = attention.gazeTarget, state == .idle || state == .look || state == .curious {
            lookTarget = g
        }
        return false
    }

    /// Normal behaviour the pointer may interrupt.
    private static let interruptible: Set<BehaviourState> = [.idle, .walk, .run, .look, .climb, .curious, .hide]

    /// Back to Phase 2 wandering: a short rest, sometimes glancing away first.
    private mutating func leaveCursor(_ c: Context, _ rng: inout SeededRandom) {
        if rng.chance(0.35) && (cooldown[.look] ?? 0) <= 0 {
            enter(.look, c, &rng)
        } else {
            enter(.idle, c, &rng, rest: rng.range(0.6, 1.8))
        }
    }

    /// From notice / startle / pounce to whatever the attention drive asks for.
    private mutating func enterDrive(_ c: Context, _ rng: inout SeededRandom) {
        guard attention.isEngaged else { leaveCursor(c, &rng); return }
        switch attention.drive {
        case .follow: enter(.follow, c, &rng)
        case .approach: enter(.approach, c, &rng)
        default: enter(.watch, c, &rng)
        }
    }

    /// Turns the body toward the pointer when the neck can't reach, with
    /// hysteresis so it doesn't keep nudging around the limit.
    private mutating func faceCursor(_ c: Context, delay: Double = 0) {
        guard phaseTime >= delay, let p = c.cursor?.position ?? attention.gazeTarget,
              p.distance(to: c.position) > 0.4 * c.length else { face = nil; return }
        let want = (p - c.position).angle
        let off = abs(GMath.wrapAngle(want - c.heading))
        if off > expression.maxHeadYaw + 0.25 { turningToCursor = true }
        if off < 0.18 { turningToCursor = false }
        face = turningToCursor ? want : nil
    }

    /// Moves the target to the comfortable watching distance on the line from
    /// the pointer to the gecko. False when there's no reachable spot.
    private mutating func retarget(_ c: Context) -> Bool {
        guard let p = c.cursor?.position else { return target != nil }
        let L = c.length
        let away = (c.position - p).normalized(or: -Vec2.fromAngle(c.heading))
        var want = p + away * (attention.comfortDistance * L)
        if !c.world.contains(want, margin: 0.6 * L) { want = c.world.nearestValidPoint(to: want, margin: 0.6 * L) }
        guard c.world.pathIsClear(from: c.position, to: want, margin: 0.25 * L) else { return false }
        if target.map({ $0.distance(to: want) > 0.2 * L }) ?? true { target = want }
        return true
    }

    /// Walks when close, runs when far behind (with hysteresis).
    private mutating func setFollowPace(_ c: Context, _ rng: inout SeededRandom) {
        let L = c.length, m = c.speedMultiplier
        let dist = target.map { $0.distance(to: c.position) / L } ?? 0
        let run = followRunning ? dist > 2.0 : dist > 3.5
        if run != followRunning || cruiseSpeed == 0 {
            followRunning = run
            var e = expression
            if run {
                cruiseSpeed = rng.range(3.4, 4.3) * L * m
                waveGain = 1.7; drawnWaveOverride = 3.1
                e.toeSpread = 0.35; e.padScale = 1; e.tailSwing = 0.17; e.maxHeadYaw = 0.2
                e.breathPeriod = 1.6; e.breathDepth = 0.05; e.pupil = 1.25
            } else {
                cruiseSpeed = rng.range(1.2, 1.7) * L * m
                waveGain = 1; drawnWaveOverride = nil
                e.toeSpread = 0.45; e.padScale = 1; e.tailSwing = 0.06; e.maxHeadYaw = 0.35
                e.breathPeriod = 2.4; e.breathDepth = 0.035; e.pupil = 1.25
            }
            expression = e
        }
        if !run {
            // Speed up a little when falling behind.
            cruiseSpeed = GMath.clamp(1.1 + 0.3 * dist, 1.2, 2.0) * L * m
        }
    }

    private mutating func updateStartle(_ c: Context, _ rng: inout SeededRandom) {
        switch cursorPhase {
        case 0:  // dart away
            lookTarget = target
            if c.arrived || target == nil || phaseTime > 1.6 {
                cursorPhase = 1; phaseTime = 0
                target = nil
                accelScale = 2
                maxTurnRate = 5
                duration = rng.range(1.2, 2.4)
                var e = Expression()
                e.eyeWide = 1.2; e.pupil = 0.7; e.legExtend = 0.9; e.headScale = 0.96
                e.breathPeriod = 1.2; e.breathDepth = 0.05; e.maxHeadYaw = 0.6; e.toeSpread = 0.9; e.padScale = 1.25
                expression = e
                drawnWaveOverride = nil; waveGain = 1
            }
        default:  // freeze, then look back over the shoulder: head first, then the body
            lookTarget = attention.gazeTarget ?? startleFrom
            faceCursor(c, delay: 0.35)
            if phaseTime >= duration {
                if attention.isEngaged { enterDrive(c, &rng) } else { enter(.idle, c, &rng, rest: rng.range(0.8, 2)) }
            }
        }
    }

    private mutating func updatePounce(_ c: Context, _ rng: inout SeededRandom) {
        let L = c.length
        let p = c.cursor?.position ?? attention.gazeTarget ?? (c.position + Vec2.fromAngle(c.heading) * L)
        switch cursorPhase {
        case 0:  // crouch and aim
            lookTarget = p
            face = (p - c.position).angle
            let off = abs(GMath.wrapAngle(face! - c.heading))
            if off < 0.15 || phaseTime > 0.9 {
                cursorPhase = 1; phaseTime = 0
                pounceWiggle = 1
            }
        case 1:  // wiggle the hips, tail tip twitching
            lookTarget = p
            face = (p - c.position).angle
            if let cur = c.cursor, cur.isMoving, cur.speed > 1.0 * L {
                // It moved: never mind.
                pounceWiggle = 0
                enterDrive(c, &rng)
                return
            }
            if phaseTime >= duration, tongueInsteadOfLunge {
                // The chameleon stays put and shoots its tongue instead.
                cursorPhase = 2; phaseTime = 0
                pounceWiggle = 0
                tongueShots += 1
                tongueTarget = p
                var e = expression
                e.eyeWide = 1.1; e.pupil = 1.5; e.maxHeadYaw = 0.2; e.tailSwing = 0.03
                expression = e
            } else if phaseTime >= duration {
                cursorPhase = 2; phaseTime = 0
                pounceWiggle = 0
                face = nil
                let d = p.distance(to: c.position)
                let dir = (p - c.position).normalized(or: Vec2.fromAngle(c.heading))
                // Stop just short of the pointer.
                var t = c.position + dir * max(0.2 * L, d - rng.range(0.2, 0.38) * L)
                if !c.world.contains(t, margin: 0.4 * L) { t = c.world.nearestValidPoint(to: t, margin: 0.4 * L) }
                target = t
                cruiseSpeed = rng.range(6.5, 7.5) * L * c.speedMultiplier
                accelScale = 3
                waveGain = 0.5; drawnWaveOverride = 0.6
                maxTurnRate = 4
                var e = expression
                e.legExtend = 1.12; e.eyeWide = 1.15; e.pupil = 1.6; e.toeSpread = 0.5; e.padScale = 1
                e.tailSwing = 0.12; e.maxHeadYaw = 0.15; e.headScale = 1.02
                expression = e
            }
        case 2:  // lunge
            lookTarget = p
            if tongueInsteadOfLunge ? phaseTime > 0.9 : (c.arrived || phaseTime > 0.7) {
                cursorPhase = 3; phaseTime = 0
                target = nil
                squashPulses += 1
                duration = rng.range(0.5, 0.9)
                var e = expression
                e.legExtend = 1; e.toeSpread = 1; e.padScale = 1.4; e.pupil = 1.3; e.eyeWide = 1.05; e.maxHeadYaw = 0.5
                e.tailSwing = 0.05
                expression = e
            }
        default:  // got it? (it didn't)
            lookTarget = attention.gazeTarget ?? p
            if phaseTime >= duration {
                if attention.isEngaged { enterDrive(c, &rng) } else { enter(.idle, c, &rng, rest: rng.range(0.6, 1.5)) }
            }
        }
    }

    private mutating func updateCurious(_ c: Context, _ rng: inout SeededRandom) {
        let want = (curiousSpot - c.position).angle
        let off = abs(GMath.wrapAngle(want - c.heading))
        switch curiousPhase {
        case 0:  // orient toward the spot
            face = off > 0.6 ? want : nil
            if off < 0.75 || phaseTime > 1.3 {
                curiousPhase = 1; phaseTime = 0
                duration = rng.range(1.3, 2.2)
                curiousWiggle = 1
            }
        case 1:  // head tilts back and forth, eyes wide
            face = nil
            if phaseTime >= duration {
                curiousWiggle = 0
                let approach = curiousSpot - (curiousSpot - c.position).normalized() * (0.45 * c.length)
                if rng.chance(0.55), c.world.contains(approach, margin: 0.6 * c.length),
                   c.world.pathIsClear(from: c.position, to: approach, margin: 0.3 * c.length) {
                    curiousPhase = 2; phaseTime = 0
                    target = approach
                    cruiseSpeed = 0.8 * c.length * c.speedMultiplier
                } else {
                    enter(.idle, c, &rng, rest: rng.range(0.5, 1.5))
                }
            }
        default:  // creep closer
            if c.arrived || stateTime > 20 { enter(.grip, c, &rng) }
        }
    }

    // MARK: Windows

    /// The window under the gecko moved by `speed` (points/s) in `direction`.
    /// Returns true when it lets go (shaken off a fast-moving window).
    public mutating func carried(speed: Double, direction: Vec2, context c: Context, rng: inout SeededRandom) -> Bool {
        guard !holdCourse else { return false }
        let s = speed / c.length
        guard s > 1.5, state != .fall else { return false }
        if state == .sleep && s < 8 { return false }  // sleeps through a gentle drag
        if state != .ride {
            enter(.ride, c, &rng)
        }
        rideQuiet = 0
        rideDirection = direction.normalized(or: rideDirection)
        if s > 22 {
            shakes += 1
            if shakes >= 3 && !shookOff {
                shookOff = true
                if rng.chance(0.45) {
                    fallDistance = rng.range(0.4, 0.9) * c.length
                    enterFall(c, &rng)
                    return true
                }
            }
        }
        return false
    }

    /// The window under the gecko disappeared: a short drop onto what's behind.
    public mutating func dropped(context c: Context, rng: inout SeededRandom) {
        guard !holdCourse else { return }
        guard state != .fall else { return }
        fallDistance = rng.range(0.25, 0.55) * c.length
        enterFall(c, &rng)
    }

    /// Covered by a window it didn't choose to go under: sneak out to `point`.
    public mutating func emerge(to point: Vec2, context c: Context, rng: inout SeededRandom) {
        guard !holdCourse else { return }
        enter(.walk, c, &rng)
        target = point
        cruiseSpeed = rng.range(1.2, 1.6) * c.length * c.speedMultiplier
        isSneaking = true
    }

    /// Arriving on a new desktop: walk in from the screen edge to `point`.
    public mutating func walkIn(to point: Vec2, context c: Context, rng: inout SeededRandom) {
        enter(.walk, c, &rng)
        holdCourse = true
        target = point
        pendingFace = nil
        cruiseSpeed = rng.range(1.1, 1.4) * c.length * c.speedMultiplier
    }

    /// On its way somewhere that matters (home, or out of it): a steady
    /// walk, or a run when it is far, that nothing distracts.
    /// `pace` (body lengths a second) sets the speed (a dog's trot).
    public mutating func travel(to point: Vec2, run: Bool, pace: Double? = nil, context c: Context, rng: inout SeededRandom) {
        enter(run ? .run : .walk, c, &rng)
        holdCourse = true
        target = point
        pendingFace = nil
        cruiseSpeed = (pace ?? (run ? rng.range(2.6, 3.2) : rng.range(1.15, 1.4))) * c.length * c.speedMultiplier
    }

    /// Walked in (or gave up): the pointer and windows may distract it again.
    public mutating func arrived() { holdCourse = false }

    /// The window that hid it went away: a resting gecko glances around
    /// (a sleeping one wakes up).
    public mutating func uncovered(context c: Context, rng: inout SeededRandom) {
        guard !holdCourse else { return }
        switch state {
        case .sleep: enter(.waking, c, &rng)
        case .idle, .grip, .look:
            embarrassed = true  // quick glances to both sides
            enter(.look, c, &rng)
        default: break
        }
    }

    /// States in which being covered by a window is fine (or can't be helped).
    public var toleratesCover: Bool { [.hide, .fall, .ride, .sleep, .waking, .startle, .pounce].contains(state) || isSneaking }

    /// Moves every remembered point with the gecko's window.
    public mutating func shift(by d: Vec2) {
        target = target.map { $0 + d }
        lookTarget = lookTarget.map { $0 + d }
        curiousSpot += d
        lookPoints = lookPoints.map { ($0.point + d, $0.dwell) }
    }

    private mutating func enterFall(_ c: Context, _ rng: inout SeededRandom) {
        let keep = fallDistance
        enter(.fall, c, &rng)
        fallDistance = min(keep, max(0.2 * c.length, fallRoom(c) - 0.3 * c.length))
    }

    /// Finds a window in front of the gecko's surface with an edge it can sneak behind.
    private func findHidePlan(_ c: Context, _ rng: inout SeededRandom) -> HidePlan? {
        let L = c.length
        let scene = c.scene
        let depth = scene.depth(of: c.surface)
        var plans: [HidePlan] = []
        for w in scene.windows.prefix(depth) {
            let f = w.frame
            guard f.width > 2.6 * L, f.height > 2.2 * L else { continue }
            // Closest point on each edge (away from the corners), with the inward normal.
            let x = GMath.clamp(c.position.x, f.minX + 0.8 * L, f.maxX - 0.8 * L)
            let y = GMath.clamp(c.position.y, f.minY + 0.8 * L, f.maxY - 0.8 * L)
            let edges = [(Vec2(f.minX, y), Vec2(1, 0)), (Vec2(f.maxX, y), Vec2(-1, 0)),
                         (Vec2(x, f.minY), Vec2(0, 1)), (Vec2(x, f.maxY), Vec2(0, -1))]
            for (edge, inward) in edges {
                let outside = edge - inward * (1.2 * L)
                let inside = edge + inward * (0.9 * L)
                let d = outside.distance(to: c.position)
                guard d > 0.3 * L, d < 6 * L,
                      c.world.contains(outside, margin: 0.6 * L), c.world.contains(inside, margin: 0.5 * L),
                      scene.frontmost(at: outside) == c.surface,
                      scene.frontmost(at: inside, behind: scene.depth(of: .window(w.id))) == c.surface,
                      scene.isVisible(edge - inward * (0.3 * L), on: c.surface) else { continue }
                plans.append(HidePlan(window: w.id, frame: f, edge: edge, inward: inward))
            }
        }
        return plans.randomElement(using: &rng)
    }

    private mutating func updateHide(_ dt: Double, _ c: Context, _ rng: inout SeededRandom) {
        let L = c.length, m = c.speedMultiplier
        // The window moved or went away: the plan is off.
        guard let plan = hidePlan, c.scene.window(plan.window)?.frame == plan.frame else {
            enter(.idle, c, &rng, rest: rng.range(0.5, 1.5))
            return
        }
        func next(_ phase: Int) { cursorPhase = phase; phaseTime = 0 }
        // Close enough counts: the last few points of a slow creep take ages.
        let arrived = c.arrived || target.map { $0.distance(to: c.position) < 0.1 * L } ?? false
        switch cursorPhase {
        case 0:  // walk to just outside the edge
            lookTarget = plan.edge + plan.inward * L
            if arrived || stateTime > 15 {
                next(1)
                isSneaking = true
                target = plan.edge + plan.inward * (0.9 * L)
                cruiseSpeed = 0.75 * L * m
                maxTurnRate = 2.5
                expression.legExtend = 0.9; expression.headScale = 0.98
            }
        case 1:  // creep in behind it
            lookTarget = target
            if arrived || phaseTime > 6 {
                next(2)
                target = nil
                duration = rng.range(1.5, 3.5)
            }
        case 2:  // hidden; turn around to face the edge
            face = phaseTime > 0.4 ? (-plan.inward).angle : nil
            maxTurnRate = 4
            if phaseTime >= duration {
                next(3)
                face = nil
                target = plan.edge - plan.inward * (0.14 * L)  // just the head out
                cruiseSpeed = 0.35 * L * m
                var e = expression
                e.eyeWide = 1.12; e.pupil = 1.35; e.headScale = 1.02; e.maxHeadYaw = 0.65; e.legExtend = 0.92
                expression = e
            }
        case 3:  // poke the head out
            lookTarget = plan.edge - plan.inward * (2 * L)
            if arrived || phaseTime > 5 {
                next(4)
                target = nil
                duration = rng.range(1.6, 3.2)
                glanceTimer = 0
            }
        case 4:  // peek around
            glanceTimer -= dt
            if glanceTimer <= 0 {
                glanceTimer = rng.range(0.45, 0.9)
                let side = plan.inward.perpendicular * (rng.sign() * rng.range(1.0, 2.2) * L)
                lookTarget = plan.edge - plan.inward * (rng.range(1, 2.5) * L) + side
            }
            if phaseTime >= duration {
                next(5)
                target = plan.edge - plan.inward * (1.1 * L)
                cruiseSpeed = rng.range(0.8, 1.2) * L * m
                expression = Expression()
            }
        default:  // come out
            lookTarget = target
            if arrived || phaseTime > 6 { enter(.idle, c, &rng) }
        }
    }

    /// A spot along a window edge (geckos like edges), with the heading that
    /// lies along that edge. Nil when there's no suitable window.
    private func edgeSpot(_ c: Context, _ rng: inout SeededRandom, distance: (Double, Double)) -> (Vec2, Double)? {
        let L = c.length
        let scene = c.scene
        guard !scene.windows.isEmpty else { return nil }
        for _ in 0..<10 {
            guard let w = scene.windows.randomElement(using: &rng) else { return nil }
            let f = w.frame
            guard f.width > 1.6 * L, f.height > 1.6 * L else { continue }
            let side = Int(rng.range(0, 4))
            let t = rng.range(0.2, 0.8)
            let (edge, inward, along): (Vec2, Vec2, Vec2) = switch side {
            case 0: (Vec2(f.minX + t * f.width, f.maxY), Vec2(0, -1), Vec2(1, 0))
            case 1: (Vec2(f.minX + t * f.width, f.minY), Vec2(0, 1), Vec2(1, 0))
            case 2: (Vec2(f.minX, f.minY + t * f.height), Vec2(1, 0), Vec2(0, 1))
            default: (Vec2(f.maxX, f.minY + t * f.height), Vec2(-1, 0), Vec2(0, 1))
            }
            // On the window just inside the edge, or on whatever is behind just outside it.
            let onWindow = rng.chance(0.65)
            let p = onWindow ? edge + inward * (0.32 * L) : edge - inward * (0.42 * L)
            let d = p.distance(to: c.position)
            guard d > distance.0 * L, d < distance.1 * L * 1.5, c.world.contains(p, margin: 0.6 * L) else { continue }
            if onWindow { guard scene.frontmost(at: p) == .window(w.id) else { continue } }
            else { guard scene.frontmost(at: p, behind: scene.depth(of: .window(w.id))) == scene.frontmost(at: p) else { continue } }
            // Lie along the edge, keeping roughly the current direction.
            let heading = along.dot(Vec2.fromAngle(c.heading)) >= 0 ? along.angle : (-along).angle
            return (p, heading)
        }
        return nil
    }

    // MARK: Choosing

    private mutating func chooseNext(_ c: Context, _ rng: inout SeededRandom) {
        var options: [(BehaviourState, Double)] = [(.walk, 40), (.run, 12), (.look, 16), (.curious, 12), (.climb, 7)]
        if fallRoom(c) >= 0.8 * c.length { options.append((.fall, 5)) }
        // Long rests often turn into a nap.
        if lastRestWasLong { options.append((.sleep, 45)) }
        if !c.scene.windows.isEmpty, (cooldown[.hide] ?? 0) <= 0 {
            hidePlan = findHidePlan(c, &rng)
            if hidePlan != nil { options.append((.hide, 9)) }
        }
        options = options.filter { (cooldown[$0.0] ?? 0) <= 0 && !excludedStates.contains($0.0) }
        let total = options.reduce(0) { $0 + $1.1 }
        var pick = rng.range(0, total)
        var choice = BehaviourState.walk
        for (s, w) in options {
            if pick < w { choice = s; break }
            pick -= w
        }
        enter(choice, c, &rng)
    }

    /// Room below the gecko on its own display (falls never cross displays).
    private func fallRoom(_ c: Context) -> Double {
        guard let area = c.world.area(containing: c.position) else { return 0 }
        return c.position.y - (area.minY + 0.7 * c.length)
    }

    /// Enters a state from outside (preview tool, tests, later phases).
    public mutating func force(_ s: BehaviourState, context c: Context, rng: inout SeededRandom) {
        enter(s, c, &rng)
    }

    private mutating func enter(_ s: BehaviourState, _ c: Context, _ rng: inout SeededRandom, rest: Double? = nil) {
        let previous = state
        state = s
        stateTime = 0
        phaseTime = 0
        entries[s, default: 0] += 1
        target = nil
        face = nil
        cruiseSpeed = 0
        gaitMode = .trot
        waveGain = 1
        maxTurnRate = 7
        curiousWiggle = 0
        stretchTime = nil
        drawnWaveOverride = nil
        accelScale = 1
        headTilt = 0
        pounceWiggle = 0
        cursorPhase = 0
        turningToCursor = false
        followRunning = false
        isSneaking = false
        if s != .ride { shakes = 0; shookOff = false }
        var e = Expression()
        let L = c.length, m = c.speedMultiplier

        switch s {
        case .idle:
            lastRestWasLong = rest == nil && rng.chance(0.15)
            let r = rest ?? (lastRestWasLong ? rng.range(6, 12) : rng.range(0.6, 3.5))
            duration = r * (rest == nil ? restFactor : 1) / max(0.3, m)
            glanceTimer = rng.range(0.3, 1.0)
            if previous == .waking { lastRestWasLong = false }
            // Arrived at an edge spot: settle along the edge.
            if let f = pendingFace { face = f; maxTurnRate = 3 }
            pendingFace = nil

        case .walk, .run:
            let dash = s == .run
            cruiseSpeed = (dash ? rng.range(3.6, 5.0) : rng.range(1.0, 1.7)) * L * m
            pendingFace = nil
            if !dash, rng.chance(0.35), let (spot, along) = edgeSpot(c, &rng, distance: (1, 4)),
               c.world.pathIsClear(from: c.position, to: spot, margin: 0.3 * L) {
                target = spot
                pendingFace = along
            } else {
                target = destination(c, &rng, distance: dash ? (2.5, 6) : (1, 4))
            }
            if dash {
                waveGain = 1.7
                drawnWaveOverride = 3.1  // a stronger drawn S-wave (rear body and tail); steering keeps the old gain
                e.toeSpread = 0.35; e.padScale = 1; e.tailSwing = 0.17; e.maxHeadYaw = 0.15
                e.breathPeriod = 1.6; e.breathDepth = 0.05; e.pupil = 1.15
                cooldown[.run] = 6
            } else {
                e.toeSpread = 0.45; e.padScale = 1; e.tailSwing = 0.06; e.maxHeadYaw = 0.3; e.breathPeriod = 2.6
            }

        case .climb:
            gaitMode = .crawl
            waveGain = 0.5
            maxTurnRate = 0.9
            cruiseSpeed = 0.16 * L * m
            target = destination(c, &rng, distance: (0.6, 1.4))
            e.toeSpread = 0.8; e.padScale = 1.18; e.tailSwing = 0.03; e.maxHeadYaw = 0.25
            cooldown[.climb] = 20

        case .grip:
            duration = previous == .fall ? 0.7 : 0.5
            e.toeSpread = 1; e.padScale = 1.4; e.maxHeadYaw = 0.3; e.eyeOpen = 0.9

        case .look:
            lookPoints = []
            if embarrassed {
                // Quick glances to both sides: did anyone see that?
                var side = rng.sign()
                for _ in 0..<Int(rng.range(4, 6)) {
                    let a = c.heading + side * rng.range(0.5, 1.2)
                    lookPoints.append((c.position + Vec2.fromAngle(a) * (2 * L), rng.range(0.3, 0.55)))
                    side = -side
                }
                e.eyeOpen = 0.72; e.pupil = 0.85
                embarrassed = false
            } else {
                for _ in 0..<Int(rng.range(2, 5)) {
                    let a = c.heading + rng.range(-2.4, 2.4)
                    lookPoints.append((c.position + Vec2.fromAngle(a) * (rng.range(1.5, 5) * L), rng.range(0.6, 1.5)))
                }
                e.pupil = 1.05
                cooldown[.look] = 5
            }
            e.maxHeadYaw = 0.65

        case .curious:
            curiousSpot = c.position + Vec2.fromAngle(c.heading) * (2 * L)
            for _ in 0..<10 {
                let p = c.position + Vec2.fromAngle(c.heading + rng.range(-2.2, 2.2)) * (rng.range(1.5, 3.5) * L)
                if c.world.contains(p, margin: 0.4 * L) { curiousSpot = p; break }
            }
            lookTarget = curiousSpot
            curiousPhase = 0
            e.maxHeadYaw = 0.7; e.eyeWide = 1.14; e.pupil = 1.3; e.headScale = 1.03
            cooldown[.curious] = 12

        case .fall:
            fallDistance = min(rng.range(0.6, 1.5) * L, max(0.2 * L, fallRoom(c) - 0.3 * L))
            e.eyeWide = 1.18; e.pupil = 0.7; e.tailSwing = 0.2; e.toeSpread = 0.9; e.maxHeadYaw = 0.3
            cooldown[.fall] = 45

        case .sleep:
            duration = rng.range(18, 45) / max(0.5, m)
            sleepSide = rng.sign()
            nextStretch = rng.range(5, 10)
            // The head turns a little toward the curled tail.
            lookTarget = c.position + Vec2.fromAngle(c.heading + sleepSide * 1.2) * L
            e.eyeOpen = 0; e.breathPeriod = 5.8; e.breathDepth = 0.07; e.tailCurl = sleepSide * 0.3
            e.tailSwing = 0.012; e.toeSpread = 0.35; e.padScale = 1; e.maxHeadYaw = 0.3; e.pupil = 0.8
            cooldown[.sleep] = 120
            lastRestWasLong = false

        case .waking:
            e.eyeOpen = 0.18; e.breathDepth = 0.06; e.maxHeadYaw = 0.4

        case .notice:
            duration = rng.range(0.5, 1.0)
            maxTurnRate = 5
            lookTarget = attention.gazeTarget ?? lookTarget
            e.eyeWide = 1.16; e.pupil = 1.4; e.headScale = 1.03; e.legExtend = 0.95; e.maxHeadYaw = 0.6
            e.breathPeriod = 1.8; e.tailSwing = 0.02; e.toeSpread = 0.8; e.padScale = 1.2

        case .watch:
            tiltTimer = rng.range(1.0, 3.0)
            maxTurnRate = 4.5
            e.eyeWide = 1.08; e.pupil = 1.25; e.maxHeadYaw = 0.6; e.tailSwing = 0.04; e.legExtend = 0.97
            e.breathPeriod = 2.6; e.toeSpread = 0.75; e.padScale = 1.15

        case .approach:
            // Low and slow, like stalking.
            cruiseSpeed = rng.range(0.55, 0.8) * L * m
            waveGain = 0.6
            maxTurnRate = 3
            target = nil
            e.legExtend = 0.9; e.toeSpread = 0.5; e.padScale = 1; e.maxHeadYaw = 0.4; e.eyeWide = 1.08
            e.pupil = 1.3; e.tailSwing = 0.03; e.headScale = 0.98
            if !retarget(c) { target = nil }

        case .follow:
            e.eyeWide = 1.08
            expression = e
            if !retarget(c) { target = nil }
            setFollowPace(c, &rng)
            e = expression

        case .startle:
            squashPulses += 1
            cursorPhase = 0
            accelScale = 2.2
            maxTurnRate = 12
            waveGain = 1.8; drawnWaveOverride = 3.1
            cruiseSpeed = rng.range(5.2, 6.4) * L * m
            target = fleeTarget(c, &rng)
            e.eyeWide = 1.25; e.pupil = 0.6; e.maxHeadYaw = 0.2; e.tailSwing = 0.2; e.toeSpread = 0.4; e.padScale = 1
            e.breathPeriod = 1.0; e.breathDepth = 0.05
            if target == nil { duration = 0 }

        case .ride:
            rideQuiet = 0
            e.toeSpread = 1; e.padScale = 1.4; e.eyeWide = 1.15; e.pupil = 1.2; e.legExtend = 0.95
            e.maxHeadYaw = 0.5; e.breathPeriod = 1.6; e.tailSwing = 0.03

        case .hide:
            if hidePlan == nil { hidePlan = findHidePlan(c, &rng) }
            cursorPhase = 0
            cooldown[.hide] = 40
            if let plan = hidePlan {
                target = plan.edge - plan.inward * (1.2 * L)
                cruiseSpeed = rng.range(1.0, 1.3) * L * m
                e.toeSpread = 0.45; e.padScale = 1; e.tailSwing = 0.05; e.maxHeadYaw = 0.35
            }

        case .attend:
            attendGone = 0
            tiltTimer = rng.range(0.6, 1.6)
            // Brakes over about half a second instead of stopping dead, and
            // turns without hurry.
            accelScale = 0.26
            maxTurnRate = 3
            e.eyeWide = 1.12; e.pupil = 1.3; e.maxHeadYaw = 0.75; e.tailSwing = 0.05; e.legExtend = 0.97
            e.breathPeriod = 2.2; e.toeSpread = 0.75; e.padScale = 1.15; e.headScale = 1.02

        case .pounce:
            attention.didPounce(rng: &rng)
            duration = tongueInsteadOfLunge ? rng.range(0.35, 0.7) : rng.range(0.9, 1.7)  // wiggle time
            maxTurnRate = 4
            e.legExtend = 0.84; e.headScale = 0.97; e.toeSpread = 1; e.padScale = 1.3; e.pupil = 1.55
            e.eyeWide = 1.08; e.maxHeadYaw = 0.35; e.tailSwing = 0.08; e.breathPeriod = 1.4
        }
        expression = e
    }

    /// Somewhere 2–3 lengths away from the pointer that is on the desktop; nil
    /// when cornered (then it only flinches).
    private func fleeTarget(_ c: Context, _ rng: inout SeededRandom) -> Vec2? {
        let L = c.length
        let away = (c.position - startleFrom).normalized(or: -Vec2.fromAngle(c.heading))
        let side = rng.sign()
        let dist = rng.range(2.0, 3.2) * L
        for a in [0.0, 0.5, -0.5, 1.0, -1.0, 1.5, -1.5, 2.0, -2.0] {
            let p = c.position + away.rotated(by: a * side) * dist
            if c.world.contains(p, margin: 0.6 * L), c.world.pathIsClear(from: c.position, to: p, margin: 0.3 * L) {
                return p
            }
        }
        return nil
    }

    /// A destination that keeps the gecko on the desktop (and off gaps
    /// between displays). Mostly forward, sometimes far or on another display.
    private func destination(_ c: Context, _ rng: inout SeededRandom, distance: (Double, Double)) -> Vec2 {
        let L = c.length
        let margin = 0.7 * L
        let current = c.world.area(containing: c.position)
        for attempt in 0..<16 {
            let candidate: Vec2
            if attempt < 12 {
                let angle = c.heading + rng.range(-1.9, 1.9)
                candidate = c.position + Vec2.fromAngle(angle, length: rng.range(distance.0, distance.1) * L)
            } else {
                let area = (rng.chance(0.25) ? c.world.areas.randomElement(using: &rng) : current) ?? c.world.areas[0]
                let inner = area.insetBy(margin)
                candidate = Vec2(rng.range(inner.minX, max(inner.minX, inner.maxX)),
                                 rng.range(inner.minY, max(inner.minY, inner.maxY)))
            }
            if c.world.contains(candidate, margin: margin),
               c.world.pathIsClear(from: c.position, to: candidate, margin: margin * 0.4) {
                return candidate
            }
        }
        // Nothing suitable (tiny screen?): head back toward a safe spot.
        return c.world.nearestValidPoint(to: c.position, margin: margin)
    }

    /// Something is carried around on screen (`point`), or it went away (nil).
    /// The gecko winds down whatever it was doing and watches it; once it has
    /// been gone for a moment, it goes back to its own life.
    /// `turns`: it may pivot to face the point (false: it stays exactly as it
    /// stands and follows with the head only, so whatever it carries holds still).
    public mutating func attend(_ point: Vec2?, turns: Bool = true, context c: Context, rng: inout SeededRandom) {
        attendTurns = turns
        if let point {
            attendPoint = point
            attendGone = 0
            guard state != .attend, !Self.busy.contains(state) else { return }
            enter(.attend, c, &rng)
        } else if state == .attend, attendPoint != nil {
            attendPoint = nil
            attendGone = 0
        }
    }

    /// States an attend must not cut short (a fall, holding on to a moving window).
    private static let busy: Set<BehaviourState> = [.fall, .ride]

    private mutating func updateAttend(_ dt: Double, _ c: Context, _ rng: inout SeededRandom) {
        guard let p = attendPoint else {
            // Gone: keep looking where it was for a beat, then carry on.
            attendGone += dt
            headTilt = 0
            face = nil
            if attendGone > 0.9 { enter(.idle, c, &rng, rest: rng.range(0.6, 1.6)) }
            return
        }
        lookTarget = p
        // Turn the body only once it has (nearly) stopped, and only when the
        // head can't reach: a slow pivot on the spot.
        let want = (p - c.position).angle
        let off = abs(GMath.wrapAngle(want - c.heading))
        if !attendTurns { turningToCursor = false }
        if attendTurns, c.speed < 0.25 * c.length, p.distance(to: c.position) > 0.5 * c.length {
            if off > expression.maxHeadYaw + 0.2 { turningToCursor = true }
            if off < 0.2 { turningToCursor = false }
        }
        face = turningToCursor ? want : nil
        // Head tilts now and then, as if puzzling over what it is.
        tiltTimer -= dt
        if tiltTimer <= 0 {
            if headTilt != 0 {
                headTilt = 0
                tiltTimer = rng.range(1.2, 3.0)
            } else {
                headTilt = rng.sign() * rng.range(0.22, 0.4)
                tiltTimer = rng.range(0.5, 1.1)
            }
        }
    }

    /// Rests for a moment (after being placed somewhere new).
    public mutating func forceRest(_ seconds: Double, context c: Context, rng: inout SeededRandom) {
        enter(.idle, c, &rng, rest: seconds)
    }

    /// Rests for `seconds`, turning on the spot to face `heading` (a dog at
    /// its water bowl).
    public mutating func rest(_ seconds: Double, facing heading: Double?, context c: Context, rng: inout SeededRandom) {
        pendingFace = heading
        enter(.idle, c, &rng, rest: seconds)
        holdCourse = false
    }

    /// True in states where only breathing, blinking and the eyes move.
    public var isRestful: Bool { state == .idle || state == .sleep }
}
