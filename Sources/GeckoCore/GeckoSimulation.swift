import Foundation

/// Everything the painter needs to draw one frame. Pure value type.
public struct GeckoPose: Sendable {
    public struct LegPose: Sendable {
        public var id: LegID
        public var attach: Vec2
        public var knee: Vec2
        public var foot: Vec2
        /// Direction the toes fan out toward.
        public var toeDirection: Vec2
        public var lift: Double
    }

    public struct EyePose: Sendable {
        public var center: Vec2
        public var radius: Double
        /// Pupil offset from the eye centre (world units).
        public var pupilOffset: Vec2
        /// 1 = fully open, 0 = closed.
        public var openness: Double
        /// Pupil size multiplier (dilated > 1).
        public var pupilScale: Double
    }

    /// A cross-section of the body at fraction t along the spine.
    public struct BodySample: Sendable {
        public var t: Double
        public var point: Vec2
        /// Unit vector pointing to the gecko's left.
        public var normal: Vec2
        public var halfWidth: Double
    }

    public var length: Double
    /// Dense samples from snout (t = 0) to tail tip (t = 1).
    public var body: [BodySample]
    public var legs: [LegPose]
    public var eyes: [EyePose]
    /// Direction the head points (includes the head turn).
    public var heading: Vec2
    /// 0 toes together … 1 fully splayed.
    public var toeSpread: Double = 0.6
    /// Toe pad size multiplier.
    public var padScale: Double = 1

    /// Bounding box of everything that gets drawn.
    public var bounds: Rect {
        var pts: [Vec2] = []
        for b in body {
            let w = b.halfWidth
            pts.append(b.point + Vec2(w, w)); pts.append(b.point - Vec2(w, w))
        }
        let toe = BodyPlan.toeLength * length * 1.6
        for l in legs {
            pts.append(l.knee); pts.append(l.foot + Vec2(toe, toe)); pts.append(l.foot - Vec2(toe, toe))
        }
        for e in eyes {
            let r = e.radius * 1.15
            pts.append(e.center + Vec2(r, r)); pts.append(e.center - Vec2(r, r))
        }
        let b = Rect.bounding(pts) ?? Rect(x: 0, y: 0, width: 1, height: 1)
        let pad = 0.03 * length + 3  // room for the flat shadow and antialiasing
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }
}

/// The whole creature: behaviour → locomotion → spine → gait → pose.
public final class GeckoSimulation {
    public struct Settings: Sendable {
        /// Snout-to-tail length in points.
        public var length: Double = 110
        /// Multiplies all movement speeds and shortens rests.
        public var speedMultiplier: Double = 1
        public init(length: Double = 110, speedMultiplier: Double = 1) {
            self.length = length; self.speedMultiplier = speedMultiplier
        }
    }

    public private(set) var settings: Settings
    public private(set) var world: World
    public private(set) var locomotion: Locomotion
    public private(set) var spine: Spine
    public private(set) var gait: Gait
    public private(set) var behaviour = BehaviourMachine()
    public private(set) var time = 0.0
    public var isPaused = false
    /// Forces a gait regardless of behaviour (later phases: climbing window edges).
    public var gaitOverride: GaitMode?
    /// Cursor interaction on/off (the "Follow Cursor" menu item).
    public var followsCursor = true
    /// Scales how quickly it speeds up and brakes (1: a lizard's quick darts;
    /// a dog eases in and out of a walk), and the fastest it turns (rad/s).
    public var accelFactor = 1.0
    public var maxTurn = Double.infinity
    /// Species tweak (the chameleon): a pounce ends in a tongue shot, not a lunge.
    public var tongueInsteadOfLunge: Bool {
        get { behaviour.tongueInsteadOfLunge }
        set { behaviour.tongueInsteadOfLunge = newValue }
    }
    /// Species tuning of the pointer perception.
    public var attentionTuning: CursorAttention.Tuning {
        get { behaviour.attentionTuning }
        set { behaviour.attentionTuning = newValue }
    }
    /// Latest pointer reading, passed in with `step`.
    public private(set) var cursor: CursorInput?
    /// Which window (or the desktop) the gecko is on. Fed by the scene passed to `step`.
    public private(set) var surfaces = SurfaceTracker()
    public var surface: Surface { surfaces.surface }
    /// Windows in front of the gecko's layer (it is hidden where they are).
    public var occluders: [Rect] { surfaces.occluders }
    /// Where the app should put the gecko in the window stack; the window
    /// server then does the hiding behind windows, pixel-exact and without lag.
    public var drawLayer: DrawLayer { surfaces.drawLayer }
    private var coveredTime = 0.0
    private var hiddenTime = 0.0
    /// Walking in on a new desktop: the body starts beyond the screen edge.
    /// The only time any of it may be off screen.
    public private(set) var isArriving = false
    private var arrivingTime = 0.0
    private var stallTime = 0.0
    private var bestDistance = Double.infinity
    private var stallTarget: Vec2?
    private var carriedRecently = 0.0

    /// Where it is with respect to its home in the notch.
    public private(set) var homeTrip: HomeTrip = .none
    private var door = Vec2.zero
    private var tripTime = 0.0
    /// Out of the door but still walking to its first spot on the desktop.
    private var steppingOut = false
    /// Peeking: 0 head coming out, 1 looking about, 2 ducking back in.
    private var peekPhase = 0
    /// A happy little lap to run once it is out (a finished pomodoro).
    private var lap: [Vec2] = []
    private var celebrates = false
    /// The desktop without the way into the notch (restored after a trip).
    private var desktopWorld: World?

    private var plan: BodyPlan
    private var rng: SeededRandom
    private var tailCurl: [Double]
    private var idleCurl = 0.0
    private var blinkTimer = 2.0
    private var blinkProgress: Double?
    private var gaze: [Vec2] = [.zero, .zero]
    private var saccade: [Vec2] = [.zero, .zero]
    private var saccadeTimer = 0.0
    private var arrived = false

    // Animation state, damped toward the behaviour's targets every step.
    private var anim = Expression()
    private var headYaw = Spring()
    private var wiggle = 0.0
    /// Amplitude of the lateral body wave drawn while moving (fraction of length).
    private var wave = 0.0
    /// Extra drawn wave beyond the steering gain (dashes), weighted toward the tail.
    private var waveBoost = 0.0
    private var squash = 0.0
    private var breathPhase = 0.0
    private var lastState = BehaviourState.idle
    private var lastSquashPulses = 0
    private var pounceWiggle = 0.0

    // Falling.
    private var fallVelocity = 0.0
    private var fallTravelled = 0.0
    private var fallSpin = 0.0
    private var fallLanded = false

    public init(settings: Settings = Settings(), world: World, start: Vec2? = nil, heading: Double = .pi / 2, seed: UInt64 = 0xC0FFEE) {
        self.settings = settings
        self.world = world.areas.isEmpty ? World(areas: [Rect(x: 0, y: 0, width: 800, height: 600)]) : world
        plan = BodyPlan(length: settings.length)
        rng = SeededRandom(seed: seed)
        let p = start ?? self.world.areas[0].center
        locomotion = Locomotion(position: p, heading: heading)
        spine = Spine(head: p, heading: heading, plan: plan)
        tailCurl = Array(repeating: 0, count: spine.count)
        gait = Gait(feet: Dictionary(uniqueKeysWithValues: LegID.allCases.map { ($0, p) }))
        gait.reset(feet: idealFeet())
    }

    public var state: BehaviourState { behaviour.state }

    // MARK: Configuration

    public func setWorld(_ newWorld: World) {
        guard !newWorld.areas.isEmpty else { return }
        if desktopWorld != nil {
            desktopWorld = newWorld
            world = World(areas: newWorld.areas + [corridor(door)])
            return
        }
        world = newWorld
        let margin = 0.5 * settings.length
        if !world.contains(locomotion.position, margin: 0) {
            // The display the gecko was on disappeared: move it to the nearest
            // remaining display. This is the only place it ever jumps.
            place(at: world.nearestValidPoint(to: locomotion.position, margin: margin))
        }
    }

    public func setSettings(_ s: Settings) {
        let sizeChanged = s.length != settings.length
        settings = s
        if sizeChanged {
            plan = BodyPlan(length: s.length)
            place(at: locomotion.position)
        }
    }

    public func place(at p: Vec2) {
        locomotion.position = p
        locomotion.halt()
        spine = Spine(head: p, heading: locomotion.heading, plan: plan)
        gait.reset(feet: idealFeet())
        behaviour.forceRest(0.8, context: context(), rng: &rng)
        lastState = behaviour.state
        surfaces.seat(on: surfaces.scene.frontmost(at: p))
    }

    /// Puts the gecko on surface `s` where it stands (self-test, tests).
    public func seat(on s: Surface) { surfaces.seat(on: s) }

    /// Arrives on a new desktop (Space): starts just inside the left or right
    /// edge of `area` with its body still beyond the edge (off screen) and
    /// walks in. Keeps its height. The side is flipped when another display
    /// adjoins it there, so the body never shows on the neighbouring display.
    public func walkIn(to area: Rect, fromRight preferRight: Bool) {
        let L = settings.length
        let y = GMath.clamp(locomotion.position.y, area.minY + 0.9 * L, max(area.minY + 0.9 * L, area.maxY - 0.9 * L))
        func blocked(_ right: Bool) -> Bool {
            world.contains(Vec2(right ? area.maxX + 0.5 * L : area.minX - 0.5 * L, y), margin: 0)
        }
        let fromRight = blocked(preferRight) && !blocked(!preferRight) ? !preferRight : preferRight
        let x = fromRight ? area.maxX - 0.02 * L : area.minX + 0.02 * L
        locomotion.heading = fromRight ? .pi : 0
        surfaces.reset()  // a new desktop: seat afresh on the next window list
        place(at: Vec2(x, y))
        hiddenTime = 0
        coveredTime = 0
        isArriving = true
        arrivingTime = 0
        let into = rng.range(1.6, 3.0) * L * (fromRight ? -1 : 1)
        behaviour.walkIn(to: Vec2(x + into, y), context: context(), rng: &rng)
        stateChanged()
    }

    /// Something is being dragged around at `point` (nil: it went away): the
    /// gecko eases to a stop and watches it. See `BehaviourState.attend`.
    public func attend(_ point: Vec2?, turns: Bool = true) {
        let before = behaviour.state
        behaviour.attend(point, turns: turns, context: context(), rng: &rng)
        if behaviour.state != before { stateChanged() }
    }

    // MARK: Home in the notch

    /// The narrow way from the desktop up into the notch, above the door.
    private func corridor(_ door: Vec2) -> Rect {
        let L = settings.length
        return Rect(x: door.x - 0.42 * L, y: door.y - 0.6 * L, width: 0.84 * L, height: 4.0 * L)
    }

    private func openCorridor() {
        let base = desktopWorld ?? world
        desktopWorld = base
        world = World(areas: base.areas + [corridor(door)])
    }

    private func closeCorridor() {
        if let base = desktopWorld { world = base }
        desktopWorld = nil
    }

    /// Where it stands just below the door before climbing in.
    private var doorstep: Vec2 { door - Vec2(0, 0.95 * settings.length) }

    /// Walks (or runs, from far away) to the notch and climbs in under its
    /// edge. `homeTrip` goes `.toDoor` → `.entering` → `.home`.
    public func goHome(door: Vec2) {
        guard homeTrip == .none || homeTrip == .leaving else { return }
        self.door = door
        tripTime = 0
        steppingOut = false
        if homeTrip == .leaving {
            // Changed its mind on the way out: straight back in.
            homeTrip = .entering
            behaviour.travel(to: door + Vec2(0, 2.2 * settings.length), run: false, context: context(), rng: &rng)
        } else {
            homeTrip = .toDoor
            isArriving = false
            headToDoor()
        }
        stateChanged()
    }

    private func headToDoor() {
        let far = locomotion.position.distance(to: doorstep) > 6 * settings.length
        behaviour.travel(to: doorstep, run: far, context: context(), rng: &rng)
    }

    /// Comes out of the notch head first, climbs down onto the desktop and
    /// has a look around. `homeTrip` goes `.leaving` → `.none`.
    /// `clearance`: how far below the door something covers the screen (the
    /// open notch panel), so it walks out from under it before stopping.
    public func comeOut(door: Vec2, clearance: Double = 0, celebrating: Bool = false) {
        guard homeTrip == .home || homeTrip == .none else { return }
        celebrates = celebrating
        let L = settings.length
        self.door = door
        tripTime = 0
        openCorridor()
        locomotion.heading = -.pi / 2
        surfaces.reset()
        place(at: door + Vec2(0, 1.15 * L))
        homeTrip = .leaving
        let out = door - Vec2(rng.range(-0.7, 0.7) * L, clearance + rng.range(1.9, 2.6) * L)
        behaviour.travel(to: world.nearestValidPoint(to: out, margin: 0.6 * L), run: false, context: context(), rng: &rng)
        stateChanged()
    }

    /// From home: pokes its head out under the notch, looks about for a few
    /// seconds, and ducks back in (`homeTrip` `.peeking` → `.home`).
    public func peek(door: Vec2) {
        guard homeTrip == .home else { return }
        let L = settings.length
        self.door = door
        tripTime = 0
        peekPhase = 0
        openCorridor()
        locomotion.heading = -.pi / 2 + rng.range(-0.15, 0.15)
        surfaces.reset()
        place(at: door + Vec2(rng.range(-0.1, 0.1) * L, 0.55 * L))
        homeTrip = .peeking
        behaviour.travel(to: door - Vec2(0, 0.5 * L), run: false, context: context(), rng: &rng)
        stateChanged()
    }

    /// Puts it at home at once (launching with the pet at home).
    public func settleAtHome(door: Vec2) {
        self.door = door
        closeCorridor()
        homeTrip = .home
    }

    private func updateTrip(_ dt: Double) {
        if steppingOut, homeTrip == .none {
            // Through the door; on to its spot, then a look around the place.
            if behaviour.target == nil || behaviour.state == .grip || locomotion.speed < 0.05 * settings.length {
                steppingOut = false
                if celebrates {
                    // A quick happy lap: a small circle at a run.
                    celebrates = false
                    let L = settings.length, c = locomotion.position, a0 = locomotion.heading
                    let side = rng.sign(), r = 0.7 * L
                    // A circle beside where it stands, starting and ending there.
                    let centre = c + Vec2.fromAngle(a0 + side * .pi / 2) * r
                    let start = a0 - side * .pi / 2
                    lap = (1...5).map { i in
                        world.nearestValidPoint(to: centre + Vec2.fromAngle(start + side * Double(i) * 1.25) * r, margin: 0.6 * L)
                    }
                } else {
                    behaviour.arrived()
                    behaviour.force(.look, context: context(), rng: &rng)
                    stateChanged()
                }
            }
            return
        }
        if !lap.isEmpty, homeTrip == .none {
            if behaviour.target == nil || locomotion.position.distance(to: behaviour.target!) < 0.3 * settings.length
                || behaviour.state == .grip {
                let next = lap.removeFirst()
                behaviour.travel(to: next, run: true, context: context(), rng: &rng)
                if lap.isEmpty { steppingOut = true }  // after the last point: a look around
                stateChanged()
            }
            return
        }
        guard homeTrip != .none, homeTrip != .home else { return }
        let L = settings.length
        tripTime += dt
        switch homeTrip {
        case .toDoor:
            if locomotion.position.distance(to: doorstep) < 0.35 * L {
                openCorridor()
                homeTrip = .entering
                tripTime = 0
                behaviour.travel(to: door + Vec2(0, 2.2 * L), run: false, context: context(), rng: &rng)
                stateChanged()
            } else if behaviour.target == nil || !behaviour.holdCourse {
                // Something stopped it (it gave up, it fell): set off again.
                headToDoor()
                stateChanged()
            }
        case .entering:
            // In once the tail tip is past the door.
            if (bodyPoints.map(\.y).min() ?? 0) > door.y + 0.18 * L || tripTime > 8 {
                homeTrip = .home
                closeCorridor()
                behaviour.arrived()
                locomotion.halt()
            } else if behaviour.target == nil {
                behaviour.travel(to: door + Vec2(0, 2.2 * L), run: false, context: context(), rng: &rng)
                stateChanged()
            }
        case .leaving:
            if (bodyPoints.map(\.y).max() ?? 0) < door.y - 0.1 * L || tripTime > 8 {
                homeTrip = .none
                closeCorridor()
                steppingOut = true
            }
        case .peeking:
            switch peekPhase {
            case 0:
                if locomotion.position.y < door.y - 0.32 * L || behaviour.target == nil || tripTime > 3 {
                    peekPhase = 1
                    tripTime = 0
                    locomotion.halt()
                    behaviour.arrived()
                    behaviour.forceRest(6, context: context(), rng: &rng)
                    stateChanged()
                }
            case 1:
                // Stays put and glances about (the head only: no turning round
                // in the narrow doorway).
                if behaviour.state != .idle { behaviour.forceRest(6, context: context(), rng: &rng) }
                if tripTime > 5 { peekPhase = 2; tripTime = 0; locomotion.halt() }
            default:
                // Ducks back in: a quick slide back up out of sight.
                if behaviour.state != .idle { behaviour.forceRest(5, context: context(), rng: &rng) }
                carry(by: Vec2(0, min(1, tripTime / 0.15) * 1.7 * L * dt))
                if (bodyPoints.map(\.y).min() ?? 0) > door.y + 0.18 * L || tripTime > 3 {
                    homeTrip = .home
                    closeCorridor()
                    locomotion.halt()
                }
            }
        case .none, .home:
            break
        }
    }

    // MARK: Errands (pets that do things of their own on top of the behaviour)

    /// Walks (or runs) straight to `point`, not distracted on the way (a
    /// dog to its water bowl). Call `endErrand` once it is there.
    /// `pace`: body lengths a second (nil: its usual walk or run).
    public func errand(to point: Vec2, run: Bool = false, pace: Double? = nil) {
        arrived = false  // (still true from wherever it last stopped)
        behaviour.travel(to: world.nearestValidPoint(to: point, margin: 0.05 * settings.length), run: run, pace: pace,
                         context: context(), rng: &rng)
        stateChanged()
    }

    /// Done with the errand: the pointer and windows may distract it again.
    public func endErrand() { behaviour.arrived() }

    /// Stands still for `seconds`, turned to face `heading` (radians).
    public func rest(_ seconds: Double, facing heading: Double? = nil) {
        locomotion.halt()
        behaviour.rest(seconds, facing: heading, context: context(), rng: &rng)
        stateChanged()
    }

    /// Runs through `points` one after another at a run, then has a look
    /// around (a happy lap; a dog's zoomies).
    public func runLap(_ points: [Vec2]) {
        guard homeTrip == .none, !points.isEmpty else { return }
        let L = settings.length
        lap = points.map { world.nearestValidPoint(to: $0, margin: 0.6 * L) }
        let first = lap.removeFirst()
        if lap.isEmpty { steppingOut = true }
        behaviour.travel(to: first, run: true, context: context(), rng: &rng)
        stateChanged()
    }

    /// Species tweaks: rests `restFactor` times longer; never picks the
    /// `excluded` states on its own.
    public func speciesTweaks(restFactor: Double, excluded: Set<BehaviourState>) {
        behaviour.restFactor = restFactor
        behaviour.excludedStates = excluded
    }

    /// The head's turn from the body (radians), as the simulation has it.
    public var headTurn: Double { headYaw.value }

    /// True while it runs a lap (`runLap`, or the happy lap after a pomodoro).
    public var isRunningLap: Bool { !lap.isEmpty }

    /// Switches behaviour right away (preview tool, tests).
    public func force(_ s: BehaviourState) {
        behaviour.force(s, context: context(), rng: &rng)
        stateChanged()
    }

    private func context() -> BehaviourMachine.Context {
        .init(position: locomotion.position, heading: locomotion.heading, speed: locomotion.speed, arrived: arrived,
              fallLanded: fallLanded, world: world, length: settings.length, speedMultiplier: settings.speedMultiplier,
              cursor: followsCursor ? cursor : nil, scene: surfaces.scene, surface: surfaces.surface)
    }

    // MARK: Simulation

    /// True when nothing is moving except breathing, blinking, the eyes and a
    /// slowly settling tail. The app lowers the frame rate in this state.
    public var isCalm: Bool {
        behaviour.isRestful && locomotion.speed < 0.5 && gait.legs.allSatisfy(\.isPlanted)
            && abs(locomotion.angularVelocity) < 0.05 && abs(headYaw.velocity) < 0.03
            && abs(anim.legExtend - 1) < 0.01 && wiggle < 0.01
    }

    /// How much is moving, so the app can pick a frame rate.
    public enum Activity: Sendable { case calm, gentle, active }

    /// calm: breathing and blinking only. gentle: standing still but turning
    /// the head or looking around. active: anything with moving feet or body.
    public var activity: Activity {
        if isCalm { return .calm }
        let still = locomotion.speed < 0.5 && gait.legs.allSatisfy(\.isPlanted)
            && abs(locomotion.angularVelocity) < 0.05 && wiggle < 0.01 && behaviour.state != .fall
        // Tracking a moving pointer with the head looks choppy at 30 fps.
        if still, behaviour.attention.isEngaged, let c = cursor, c.stillTime < 0.4 { return .active }
        if carriedRecently > 0 { return .active }  // riding a window that is being dragged
        return still ? .gentle : .active
    }

    /// Advances the simulation. `cursor` is the pointer this frame (nil: unknown
    /// / not sensed); `scene` the windows on screen (nil: window interaction off).
    public func step(dt rawDt: Double, cursor: CursorInput? = nil, scene: DesktopScene? = nil) {
        self.cursor = cursor
        carriedRecently = max(0, carriedRecently - rawDt)
        // Even when paused the gecko stays on its window if that moves.
        if let scene { applyScene(scene, dt: rawDt) } else if surfaces.scene != .empty || surfaces.surface != .desktop { surfaces.reset() }
        guard !isPaused, homeTrip != .home else { return }
        defer {
            updateTrip(min(rawDt, 0.1))
            if homeTrip == .none { checkCover(min(rawDt, 0.1)) }
            keepOnScreen(min(rawDt, 0.1))
            unstick(min(rawDt, 0.1))
        }
        var remaining = min(rawDt, 0.1)
        // Fixed-size sub-steps keep the springs stable at low frame rates.
        while remaining > 1e-6 {
            let dt = min(remaining, 1.0 / 90.0)
            substep(dt)
            remaining -= dt
        }
    }

    private func substep(_ dt: Double) {
        time += dt
        let L = settings.length
        let before = locomotion.position
        defer {
            _ = surfaces.moved(from: before, to: locomotion.position,
                               body: [spine.points[4], spine.points[9], spine.points[14], spine.points[spine.count - 1]],
                               sneaking: behaviour.isSneaking)
        }

        if behaviour.state == .fall {
            updateFall(dt)
        } else {
            arrived = locomotion.update(dt: dt, target: behaviour.target, cruiseSpeed: behaviour.cruiseSpeed, length: L,
                                        face: behaviour.face, waveGain: behaviour.waveGain,
                                        maxTurnRate: min(behaviour.maxTurnRate, maxTurn),
                                        accelScale: behaviour.accelScale * accelFactor)
        }
        behaviour.update(dt: dt, context: context(), rng: &rng)
        if behaviour.state != lastState { stateChanged() }
        if behaviour.squashPulses != lastSquashPulses {
            lastSquashPulses = behaviour.squashPulses
            squash = 1
        }

        updateAnimation(dt)
        updateTail(dt)
        // A resting gecko holds its shape (unless it turns on the spot, when
        // the body has to trail behind the head).
        let still = 1 - GMath.smoothstep(0, 0.1 * settings.length, locomotion.speed)
        let hold = still * (1 - GMath.smoothstep(0.05, 0.6, abs(locomotion.angularVelocity)))
        spine.follow(head: locomotion.position, heading: locomotion.heading,
                     curl: tailCurl, curlWeight: tailCurlWeight * (1 - exp(-2.5 * dt)), hold: hold)

        if behaviour.state == .fall {
            flailLegs(dt)
        } else {
            gait.mode = gaitOverride ?? behaviour.gaitMode
            gait.update(dt: dt, ideal: idealFeet(), velocity: locomotion.velocity, length: L,
                        attach: attachPoints(), reach: (BodyPlan.upperLimb + BodyPlan.lowerLimb) * L)
        }
        updateEyes(dt)
    }

    // MARK: Windows

    private func applyScene(_ scene: DesktopScene, dt: Double) {
        for event in surfaces.update(scene: scene, dt: dt, anchor: locomotion.position) {
            switch event {
            case .carried(let d, _) where carryWouldLeaveScreen(d):
                // Its window is being dragged off the screen: it lets go and stays.
                _ = surfaces.letGo(anchor: locomotion.position)
            case .carried(let d, let speed):
                carry(by: d)
                carriedRecently = 0.3
                if !isPaused, behaviour.carried(speed: speed, direction: d, context: context(), rng: &rng) {
                    _ = surfaces.letGo(anchor: locomotion.position)  // shaken off
                }
            case .dropped where !isPaused:
                behaviour.dropped(context: context(), rng: &rng)
            default:
                break
            }
        }
        if behaviour.state != lastState { stateChanged() }
    }

    // MARK: Staying on screen

    /// Points that must stay on screen: the spine from snout to tail tip and
    /// the feet. Each needs `bodyRoom` of space around it (body width, toes).
    private var bodyPoints: [Vec2] { spine.points + gait.legs.map(\.foot) }
    private var bodyRoom: Double { 0.07 * settings.length }

    /// True when the body would end up (further) off screen if carried by `d`.
    private func carryWouldLeaveScreen(_ d: Vec2) -> Bool {
        guard let push = world.pushInside(bodyPoints.map { $0 + d }, radius: bodyRoom) else { return false }
        let now = world.pushInside(bodyPoints, radius: bodyRoom)?.length ?? 0
        return push.length > now + 0.5
    }

    /// The whole body stays on the visible desktop, whatever the behaviour
    /// did: anything that strays off screen (the tail swinging out at an
    /// edge, a display that changed) is eased back in. Walking in on a new
    /// desktop is the only exception, until the body is fully in.
    private func keepOnScreen(_ dt: Double) {
        let L = settings.length
        let push = world.pushInside(bodyPoints, radius: bodyRoom)
        if isArriving {
            arrivingTime += dt
            // In, or something kept it from walking in: back to normal (and
            // the push below brings it in).
            if push == nil || arrivingTime > 5 || behaviour.state != .walk {
                isArriving = false
                behaviour.arrived()
            }
            if isArriving { return }
        }
        guard let push else { return }
        // Gentle for a stray tail, quicker the further out it is.
        let speed = (1.5 + 4 * min(1, push.length / L)) * L
        carry(by: push.normalized() * min(push.length, speed * dt))
    }

    /// A gecko making no progress toward its goal for a few seconds (stuck
    /// against something, or the goal became unreachable) gives up on it.
    private func unstick(_ dt: Double) {
        guard behaviour.state != .fall, let target = behaviour.target else {
            stallTime = 0; stallTarget = nil; return
        }
        let d = target.distance(to: locomotion.position)
        if stallTarget.map({ $0.distance(to: target) > 0.3 * settings.length }) ?? true {
            stallTarget = target; bestDistance = d; stallTime = 0
        }
        if d < bestDistance - 0.1 * settings.length {
            bestDistance = d; stallTime = 0
        } else {
            stallTime += dt
        }
        let goalOffScreen = !world.containsDisc(target, radius: 0.3 * settings.length)
        if stallTime > 3.5 || (goalOffScreen && !isArriving) {
            stallTime = 0; stallTarget = nil
            behaviour.forceRest(0.6, context: context(), rng: &rng)
            if behaviour.state != lastState { stateChanged() }
        }
    }

    /// Moves the whole gecko with its window.
    private func carry(by d: Vec2) {
        locomotion.position += d
        spine.translate(by: d)
        gait.translate(by: d)
        behaviour.shift(by: d)
    }

    /// A window was moved or opened over the gecko: after a moment it sneaks
    /// out to the nearest spot it can be seen, or hops on top if there's none.
    private func checkCover(_ dt: Double) {
        let scene = surfaces.scene
        let probe = [spine.points[1], spine.sample(at: 0.25).point, spine.sample(at: 0.42).point]
        let hidden = !scene.windows.isEmpty && scene.visibleFraction(probe, on: surfaces.drawSurface) < 0.34
        // A window that covered it moved away: blink at the light, glance around.
        if !hidden, hiddenTime > 0.6, locomotion.speed < 0.2 * settings.length {
            behaviour.uncovered(context: context(), rng: &rng)
            if behaviour.state != lastState { stateChanged() }
        }
        hiddenTime = hidden ? hiddenTime + dt : 0
        coveredTime = hidden && !behaviour.toleratesCover ? coveredTime + dt : 0
        guard coveredTime > 2 else { return }
        let L = settings.length
        if let p = scene.nearestVisiblePoint(to: locomotion.position, on: surfaces.surface, margin: 0.7 * L,
                                             maxDistance: 6 * L, inside: world),
           world.pathIsClear(from: locomotion.position, to: p, margin: 0.3 * L) {
            behaviour.emerge(to: p, context: context(), rng: &rng)
            if behaviour.state != lastState { stateChanged() }
            coveredTime = 0
        } else if coveredTime > 6 {
            surfaces.seat(on: scene.frontmost(at: locomotion.position))
            squash = 1  // hop up
            coveredTime = 0
        }
    }

    private func stateChanged() {
        let previous = lastState
        lastState = behaviour.state
        if previous == .fall { gait.plantAll() }
        switch behaviour.state {
        case .fall:
            locomotion.halt()
            fallVelocity = 0.3 * settings.length
            fallTravelled = 0
            fallSpin = rng.sign() * rng.range(0.7, 1.4)
            fallLanded = false
        case .grip:
            squash = 1
        case .waking:
            blinkProgress = nil
        default:
            break
        }
    }

    /// Slides straight down the screen, spinning a little, then re-grips.
    private func updateFall(_ dt: Double) {
        let L = settings.length
        if fallTravelled < behaviour.fallDistance {
            fallVelocity = min(fallVelocity + 6 * L * dt, 4.2 * L)
        } else {
            fallVelocity = max(0, fallVelocity - 30 * L * dt)  // toes catch
        }
        var dy = fallVelocity * dt
        // Never leave the desktop, whatever the numbers say.
        if !world.contains(locomotion.position - Vec2(0, dy), margin: 0.3 * L) {
            dy = 0
            fallVelocity = 0
        }
        fallTravelled += dy
        let delta = Vec2(0, -dy)
        locomotion.position += delta
        spine.translate(by: delta)
        // A small spin about the middle of the body (not about the head).
        fallSpin *= exp(-2.0 * dt)
        let spin = fallSpin * dt
        let pivot = spine.sample(at: 0.3).point
        spine.rotate(by: spin, around: pivot)
        locomotion.position = pivot + (locomotion.position - pivot).rotated(by: spin)
        locomotion.heading = GMath.wrapAngle(locomotion.heading + spin)
        if fallVelocity == 0 && fallTravelled > 0 { fallLanded = true }
    }

    /// Legs paddle in the air while falling.
    private func flailLegs(_ dt: Double) {
        let reach = (BodyPlan.upperLimb + BodyPlan.lowerLimb) * settings.length
        var feet: [LegID: Vec2] = [:]
        for leg in gait.legs {
            let (a, fwd) = attachPoint(leg.id)
            let base = (leg.id.isFront ? 0.95 : 2.25) * leg.id.side
            let swing = sin(time * 17 + Double(leg.id.rawValue) * 1.7) * 0.6
            let want = a + fwd.rotated(by: base + swing) * (reach * 0.82)
            var foot = GMath.damp(leg.foot, want, rate: 22, dt: dt)
            // Lifted feet are carried by the legs: never left behind.
            if foot.distance(to: a) > reach { foot = a + (foot - a).normalized() * reach }
            feet[leg.id] = foot
        }
        gait.setAirborne(feet: feet)
    }

    private func updateAnimation(_ dt: Double) {
        let e = behaviour.expression
        func d(_ v: inout Double, _ t: Double, _ rate: Double) { v = GMath.damp(v, t, rate: rate, dt: dt) }
        d(&anim.eyeOpen, e.eyeOpen, 14)
        d(&anim.eyeWide, e.eyeWide, 7)
        d(&anim.pupil, e.pupil, 5)
        d(&anim.headScale, e.headScale, 8)
        d(&anim.toeSpread, e.toeSpread, 7)
        d(&anim.padScale, e.padScale, 8)
        d(&anim.breathPeriod, e.breathPeriod, 1.2)
        d(&anim.breathDepth, e.breathDepth, 1.2)
        d(&anim.tailSwing, e.tailSwing, 2)
        d(&anim.legExtend, e.legExtend, 4)
        anim.maxHeadYaw = e.maxHeadYaw
        if behaviour.isRestful, e.tailCurl == 0, rng.chance(dt * 0.15) { idleCurl = rng.range(-0.11, 0.11) }
        let curlTarget = e.tailCurl != 0 ? e.tailCurl : (behaviour.isRestful || behaviour.state == .look ? idleCurl : 0)
        d(&anim.tailCurl, curlTarget, behaviour.state == .sleep ? 0.6 : 1.5)
        d(&wiggle, behaviour.curiousWiggle, 6)
        d(&pounceWiggle, behaviour.pounceWiggle, 5)
        // The body S-wave grows with speed and with the state's wave gain.
        let speedFactor = GMath.clamp(locomotion.speed / (1.5 * settings.length), 0, 1)
        let falling = behaviour.state == .fall
        d(&wave, (falling ? 0 : 0.022 * behaviour.waveGain) * speedFactor, 4)
        d(&waveBoost, (falling ? 0 : 0.022 * (behaviour.drawnWave - behaviour.waveGain)) * speedFactor, 4)
        squash *= exp(-7 * dt)
        breathPhase += dt * 2 * .pi / anim.breathPeriod

        // Head turn toward the point of interest, limited by the neck.
        var desired = 0.0
        if let look = behaviour.lookTarget {
            let (n, fwd) = spine.sample(at: BodyPlan.neckT)
            desired = GMath.clamp(fwd.signedAngle(to: look - n), -anim.maxHeadYaw, anim.maxHeadYaw)
        }
        desired += wiggle * 0.55 * sin(time * 2 * .pi * 1.7)  // curious: quick turns back and forth
        desired += behaviour.headTilt  // watching: a held head tilt
        headYaw.update(target: desired, omega: 11, dt: dt)
    }

    /// How strongly the tail is pulled toward `tailCurl` (0 = pure trailing).
    private var tailCurlWeight: Double {
        let idleness = 1 - GMath.smoothstep(0, 0.5 * settings.length, locomotion.speed)
        let swing = GMath.clamp(anim.tailSwing * 3, 0, 0.6)
        return idleness + (1 - idleness) * swing
    }

    private func updateTail(_ dt: Double) {
        let idleness = 1 - GMath.smoothstep(0, 0.5 * settings.length, locomotion.speed)
        let n = tailCurl.count - BodyPlan.tailStartIndex
        // The trunk follows a strong curl a little (a sleeping gecko lies in a C).
        let trunkCurl = anim.tailCurl * 0.22 * GMath.smoothstep(0.1, 0.25, abs(anim.tailCurl))
        for i in 3..<BodyPlan.tailStartIndex { tailCurl[i] = trunkCurl }
        for i in BodyPlan.tailStartIndex..<tailCurl.count {
            let k = Double(i - BodyPlan.tailStartIndex) / Double(n)
            // Resting: a slow sway. Moving: a wave travelling down the tail in step with the gait.
            let rest = sin(time * 1.3 - Double(i) * 0.55)
            let move = sin(locomotion.gaitPhase * 0.5 - Double(i) * 0.45)
            let sway = (idleness * rest + (1 - idleness) * move) * anim.tailSwing * (0.3 + k)
            // Strongest near the hips, so a curled tail wraps along the body.
            // Before a pounce the tail tip twitches.
            let twitch = pounceWiggle * 0.2 * k * k * sin(time * 2 * .pi * 3.3 - Double(i) * 0.7)
            tailCurl[i] = anim.tailCurl * (1.05 - 0.45 * k) + sway + twitch
        }
    }

    private func updateEyes(_ dt: Double) {
        // Blinking at irregular intervals (not while asleep).
        if let p = blinkProgress {
            let np = p + dt / 0.17
            blinkProgress = np >= 1 ? nil : np
        } else if behaviour.state != .sleep {
            blinkTimer -= dt
            if blinkTimer <= 0 {
                blinkProgress = 0
                blinkTimer = rng.chance(0.2) ? 0.35 : rng.range(2.5, 7.0)  // sometimes a double blink
            }
        }
        // Small independent saccades make the two eyes feel alive; quicker when alert.
        saccadeTimer -= dt
        if saccadeTimer <= 0 {
            let alert = behaviour.state == .look || behaviour.state == .curious
            saccadeTimer = alert ? rng.range(0.2, 0.7) : rng.range(0.4, 1.8)
            // Locked on the pointer: the eyes barely wander.
            let a = behaviour.attention.isEngaged ? 0.1 : 0.3
            saccade = [Vec2(rng.range(-a, a), rng.range(-a, a)),
                       Vec2(rng.range(-a, a), rng.range(-a, a))]
        }
        let head = headFrame()
        let eyeCenters = eyeCentersNow(head)
        let fwd = Vec2.fromAngle(locomotion.heading + headYaw.value)
        let look = behaviour.lookTarget ?? (locomotion.position + fwd * settings.length)
        for i in 0..<2 {
            let dir = (look - eyeCenters[i]).normalized(or: fwd) + saccade[i]
            gaze[i] = GMath.damp(gaze[i], dir.normalized(), rate: 14, dt: dt)
        }
    }

    // MARK: Geometry

    /// The head turns and scales about the neck. Weight 1 on the head, 0 on the trunk.
    private struct HeadFrame {
        var neck: Vec2
        var yaw: Double
        var scale: Double
        func weight(_ t: Double) -> Double { 1 - GMath.smoothstep(0.075, 0.14, t) }
        func apply(_ p: Vec2, t: Double) -> Vec2 {
            let w = weight(t)
            return neck + (p - neck).rotated(by: yaw * w) * (1 + (scale - 1) * w)
        }
    }

    private func headFrame() -> HeadFrame {
        // Curious: the head bobs slightly bigger, as if leaning in.
        let bob = wiggle * 0.1 * max(0, sin(time * 2 * .pi * 3.4))
        return HeadFrame(neck: spine.sample(at: BodyPlan.neckT).point, yaw: headYaw.value, scale: anim.headScale + bob)
    }

    private func eyeCentersNow(_ head: HeadFrame) -> [Vec2] {
        let (p, fwd) = spine.sample(at: BodyPlan.eyeT)
        let off = plan.halfWidth(at: BodyPlan.eyeT) * 0.86
        return [head.apply(p + fwd.perpendicular * off, t: BodyPlan.eyeT),
                head.apply(p - fwd.perpendicular * off, t: BodyPlan.eyeT)]
    }

    private func attachPoint(_ id: LegID) -> (point: Vec2, forward: Vec2) {
        let t = id.isFront ? BodyPlan.shoulderT : BodyPlan.hipT
        let (p, fwd) = spine.sample(at: t)
        // Shoulders and hips ride the drawn body wave, so the gait sees it too.
        return (p + fwd.perpendicular * (plan.halfWidth(at: t) * 0.7 * id.side + waveOffset(t)), fwd)
    }

    private func attachPoints() -> [LegID: Vec2] {
        Dictionary(uniqueKeysWithValues: LegID.allCases.map { ($0, attachPoint($0).point) })
    }

    /// Resting foot positions for the current body pose: front feet reach
    /// forward-outward, back feet backward-outward (sprawling lizard posture).
    private func idealFeet() -> [LegID: Vec2] {
        var r: [LegID: Vec2] = [:]
        for id in LegID.allCases {
            let (a, fwd) = attachPoint(id)
            let angle = (id.isFront ? 0.95 : 2.25) * id.side
            r[id] = a + fwd.rotated(by: angle) * (BodyPlan.limbReach * settings.length * anim.legExtend)
        }
        return r
    }

    /// Sideways displacement of the body at fraction t: a wave travelling from
    /// the shoulders to the tail tip in step with the legs. Drawn only (the
    /// heading spring can't follow it at running pace).
    private func waveOffset(_ t: Double) -> Double {
        var offset = 0.0
        if abs(wave) + abs(waveBoost) > 1e-4 {
            let envelope = GMath.smoothstep(0.1, 0.3, t) * (0.5 + 0.9 * t)
            // The boost starts at the hips and grows down the tail, so the leg
            // roots (and the planted feet) swing exactly as far as before.
            let amplitude = wave + waveBoost * GMath.smoothstep(BodyPlan.hipT, 0.68, t)
            offset = amplitude * settings.length * envelope * sin(locomotion.gaitPhase * 0.5 - 2 * .pi * 1.1 * t)
        }
        if pounceWiggle > 1e-3 {
            // Hips shimmy side to side before a pounce (the head stays on target).
            let hips = GMath.smoothstep(0.2, 0.4, t) * (1 - 0.5 * GMath.smoothstep(0.5, 1, t))
            offset += pounceWiggle * 0.03 * settings.length * hips * sin(time * 2 * .pi * 4.2)
        }
        return offset
    }

    /// Where the outline is sampled: dense around the head, coarser on the tail.
    private static let sampleTs: [Double] =
        stride(from: 0.0, to: 0.16, by: 0.012).map { $0 } + stride(from: 0.16, through: 1.0, by: 0.03).map { $0 }

    public func pose() -> GeckoPose {
        let L = settings.length
        let head = headFrame()
        // Breathing: the trunk swells slightly. A grip adds a brief squash.
        let breathe = anim.breathDepth * sin(breathPhase) + 0.07 * squash
        let body = Self.sampleTs.map { t -> GeckoPose.BodySample in
            let a = spine.sample(at: max(0, t - 0.015)).point
            let b = spine.sample(at: min(1, t + 0.015)).point
            let normal = (a - b).normalized(or: locomotion.forward).perpendicular.rotated(by: head.yaw * head.weight(t))
            let trunk = GMath.smoothstep(0.14, 0.22, t) * (1 - GMath.smoothstep(0.38, 0.46, t))
            let w = plan.halfWidth(at: t) * (1 + breathe * trunk) * (1 + (head.scale - 1) * head.weight(t))
            let p = head.apply(spine.sample(at: t).point, t: t) + normal * waveOffset(t)
            return .init(t: t, point: p, normal: normal, halfWidth: max(w, 0.4))
        }

        let legs = gait.legs.map { leg -> GeckoPose.LegPose in
            let (a, fwd) = attachPoint(leg.id)
            // Elbows point backward, knees forward, both outward.
            let hint = fwd * (leg.id.isFront ? -1 : 1) + fwd.perpendicular * (leg.id.side * 0.8)
            let knee = LimbIK.joint(root: a, end: leg.foot, upper: BodyPlan.upperLimb * L,
                                    lower: BodyPlan.lowerLimb * L, bendHint: hint)
            let toeDir = (leg.foot - knee).normalized(or: hint.normalized())
            return .init(id: leg.id, attach: a, knee: knee, foot: leg.foot, toeDirection: toeDir, lift: leg.lift)
        }

        let centers = eyeCentersNow(head)
        let r = BodyPlan.eyeRadius * L * head.scale * anim.eyeWide
        let blink = blinkProgress.map { 1 - sin(.pi * $0) } ?? 1
        let openness = GMath.clamp(anim.eyeOpen, 0, 1) * blink
        let eyes = (0..<2).map { i in
            GeckoPose.EyePose(center: centers[i], radius: r, pupilOffset: gaze[i] * (r * 0.38),
                              openness: openness, pupilScale: anim.pupil)
        }
        return GeckoPose(length: L, body: body, legs: legs, eyes: eyes,
                         heading: Vec2.fromAngle(locomotion.heading + headYaw.value),
                         toeSpread: anim.toeSpread, padScale: anim.padScale)
    }
}

/// Where a pet is with respect to its home in the notch.
public enum HomeTrip: Equatable, Sendable {
    /// Out on the desktop.
    case none
    /// On its way to the door under the notch.
    case toDoor
    /// Climbing in under the notch's edge.
    case entering
    /// At home: not on the desktop at all.
    case home
    /// Coming out of the notch onto the desktop.
    case leaving

    /// Poking its head out under the notch for a moment (the last minute of
    /// a focus), then ducking back in.
    case peeking

    /// Climbing through the door (drawn above the menu bar, under the notch).
    public var isInDoorway: Bool { self == .entering || self == .leaving || self == .peeking }
}
