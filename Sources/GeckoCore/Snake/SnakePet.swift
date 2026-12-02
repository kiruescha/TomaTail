import Foundation

public enum SnakeState: String, Sendable {
    /// Lying still in a relaxed S, looking around.
    case idle
    /// Gliding somewhere (lateral undulation).
    case glide
    /// Crawling into a resting coil.
    case coilUp
    /// Coiled up, head on top, breathing.
    case rest
    /// The pointer has stopped nearby: head up, tongue going.
    case notice
    /// Creeping toward the pointer in a low, tight S, stopping now and then.
    case stalk
    /// Neck drawn back into an S, ready.
    case windup
    /// The strike.
    case strike
    /// Winding its body around the pointer.
    case wrap
    /// Holding and squeezing.
    case squeeze
    /// Letting go: the coils loosen and it slides out of them.
    case release
    /// Head pulled back into a defensive S (the pointer rushed at it).
    case defend
    /// Gliding in from the edge after a desktop switch.
    case enter
}

/// The snake: a calm, patient hunter. It glides about with the classic S
/// wave (every point of the body follows the head's path), coils up to rest,
/// flicks its tongue, and turns its head before its body. When the pointer
/// sits still nearby for a while it can't resist: it stalks it, strikes,
/// wraps itself around it and squeezes. The moment the pointer moves it lets
/// go: the coils loosen and it slides out of them and carries on.
///
/// The pointer is never blocked: the app stays click-through.
public final class SnakePet: Pet {
    public struct Tuning: Sendable {
        /// Body length relative to the size setting (snakes are long).
        public var lengthFactor = 2.2
        /// Gliding: speed (L/s), wave amplitude (rad), wavelength (L).
        public var glide = (speed: 0.36, amplitude: 0.62, wavelength: 0.52)
        public var stalk = (speed: 0.2, amplitude: 0.5, wavelength: 0.34)
        /// Seconds the pointer must be still before a hunt starts.
        public var huntDelay = (4.0, 8.0)
        /// How far away (L) a still pointer can be and still get hunted.
        public var huntReach = 2.6
        /// Distance (L) from which it strikes.
        public var strikeRange = 0.36
        /// The pointer's arrow, from its hot spot (y up), and the hole the coils leave for it.
        public var cursorCentre = Vec2(4.5, -7.5)
        public var holeRadius = 10.0
        /// Hunts in a few minutes after which it naps instead.
        public var huntsBeforeNap = 3
        public init() {}
    }

    public let kind = PetKind.snake
    public let habitat = Habitat.freeRoam
    public var isPaused = false
    public var followsCursor = true
    public var tuning = Tuning()
    public var painter = SnakePainter()

    public private(set) var body: SnakeBody
    public private(set) var state = SnakeState.idle
    public private(set) var world: World
    private var baseLength: Double
    private var speedMultiplier: Double
    private var rng: SeededRandom
    private let patternSeed: UInt64
    private var time = 0.0
    private var stateTime = 0.0
    private var frame = 0
    private var calmTime = 0.0
    private var drawLayer = DrawLayer.top

    // Moving.
    private var speed = 0.0
    private var glideTarget: Vec2?
    private var moveTimer = 0.0
    private var pausing = false
    private var travelledAtStart = 0.0

    // Coils (resting coil, or around the pointer).
    private struct Coil {
        var centre: Vec2
        var sign: Double
        var outer: Double
        var inner: Double
        var total: Double
        var turned = 0.0
        var lastAngle: Double
    }
    private var coil: Coil?
    private var strikePoint: Vec2?
    private var squeeze = 1.0
    private var squeezeSpring = Spring(1)
    private var nextPulse = 0.0
    private var released = false

    // Head and neck.
    private var neck: [Spring]
    private var lift = Spring(0)
    private var liftTarget = 0.0
    private var lookTarget: Vec2?
    private var lookTimer = 1.0
    private var stabilise = 0.0
    private var gaze: Vec2?

    // Tongue.
    private var tongueTime: Double?
    private var tongueDuration = 0.6
    private var tongueTimer = 2.0
    private var tongueOut = 0.0
    private var tonguePhase = 0.0

    // The pointer.
    private var cursor: CursorInput?
    private var huntDelay = 6.0
    private var huntCursor: Vec2?
    private var hunts: [Double] = []
    private var tired = false
    private var defendCooldown = 0.0
    private var restDuration = 30.0
    private var idleDuration = 5.0

    public var length: Double { baseLength * tuning.lengthFactor }

    public init(length: Double, speedMultiplier: Double = 1, displays: [Rect], start: Vec2? = nil, seed: UInt64 = 1) {
        baseLength = length
        self.speedMultiplier = speedMultiplier
        world = World(areas: displays)
        rng = SeededRandom(seed: seed ^ 0x5A4E)
        patternSeed = seed | 1
        let L = length * Tuning().lengthFactor
        let centre = start ?? world.areas.first?.center ?? Vec2(400, 300)
        let heading = rng.range(-.pi, .pi)
        body = SnakeBody(length: L, head: centre + Vec2.fromAngle(heading) * (0.3 * L), heading: heading, curve: 1)
        neck = Array(repeating: Spring(0), count: SnakePlan.neckJoints + 1)
        huntDelay = rng.range(tuning.huntDelay.0, tuning.huntDelay.1)
        idleDuration = rng.range(2, 5)
        tongueTimer = rng.range(0.8, 2.5)
    }

    // MARK: Pet

    public var focus: Vec2 { body.points[body.count / 3] }
    public var head: Vec2 { body.head }
    public var statusLabel: String { state.rawValue + (tired ? " (tired)" : "") }

    /// 60 fps while anything moves fast (gliding, the tongue, a strike), 30
    /// while only the head turns or the coils pulse, 20 once it just breathes.
    public var activity: PetActivity {
        level == .calm ? (calmTime > 0.6 ? .calm : .gentle) : level
    }
    private var level = PetActivity.active

    public func configure(length: Double, speedMultiplier: Double) {
        baseLength = length
        self.speedMultiplier = speedMultiplier
        body.resize(self.length)
    }

    public func setDisplays(_ areas: [Rect]) {
        world = World(areas: areas)
        if !world.contains(body.head), let a = world.areas.first {
            body = SnakeBody(length: length, head: a.center, heading: rng.range(-.pi, .pi), curve: 1)
            enter(.idle)
        }
    }

    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool {
        let L = length
        let y = GMath.clamp(body.head.y, area.minY + 0.3 * L, area.maxY - 0.3 * L)
        let x = fromRight ? area.maxX + 0.05 * L : area.minX - 0.05 * L
        let heading = fromRight ? Double.pi : 0
        body = SnakeBody(length: L, head: Vec2(x, y), heading: heading, curve: 0.6)
        coil = nil
        enter(.enter)
        glideTarget = Vec2(fromRight ? area.maxX - 0.9 * L : area.minX + 0.9 * L, y)
        return true
    }

    public var layers: [PetLayer] {
        let pose = makePose(), painter = painter
        return [PetLayer(id: "snake", kind: .moving, bounds: pose.bounds, drawLayer: drawLayer, version: frame,
                         paint: { painter.paint(pose, on: $0) })]
    }

    // MARK: Frame

    public func update(dt rawDt: Double, context: PetContext) {
        frame &+= 1
        if let scene = context.scene { drawLayer = layer(for: scene) } else { drawLayer = .top }
        guard !isPaused else { return }
        let dt = min(rawDt, 0.05)
        time += dt
        stateTime += dt
        defendCooldown = max(0, defendCooldown - dt)
        cursor = followsCursor ? context.cursor.flatMap { $0.onSameDisplay ? $0 : nil } : nil
        hunts.removeAll { time - $0 > 240 }

        let before = body.points[0]
        think(dt)
        move(dt)
        animateNeck(dt)
        animateTongue(dt)
        let moved = body.points[0].distance(to: before)
        if moved > 0.05 * dt * length || speed > 0.5 || tongueTime != nil || [.strike, .wrap, .release].contains(state) {
            level = .active
        } else if neck.contains(where: { abs($0.velocity) > 0.01 }) || abs(lift.velocity) > 0.01
                    || [.squeeze, .windup, .defend].contains(state) {
            level = .gentle
        } else {
            level = .calm
        }
        calmTime = level == .calm ? calmTime + dt : 0
    }

    // MARK: Behaviour

    private func enter(_ s: SnakeState) {
        let from = state
        state = s
        stateTime = 0
        switch s {
        case .idle:
            idleDuration = rng.range(3, 9)
            lookTimer = rng.range(0.6, 1.8)
            liftTarget = 0
        case .glide, .enter:
            bake()
            travelledAtStart = body.travelled
            liftTarget = 0.08
            if glideTarget == nil { glideTarget = pickGlideTarget() }
        case .coilUp:
            bake()
            startRestCoil()
            liftTarget = 0
        case .rest:
            restDuration = tired ? rng.range(60, 120) : rng.range(18, 50)
            liftTarget = 0.12
            lookTimer = rng.range(3, 8)
        case .notice:
            liftTarget = 0.55
            tongueTimer = min(tongueTimer, 0.3)
        case .stalk:
            bake()
            moveTimer = rng.range(0.8, 1.6)
            pausing = false
            liftTarget = 0.2
        case .windup:
            liftTarget = 0.7
            planStrike()
        case .strike:
            speed = 2.4 * length
            liftTarget = 0.35
            body.flattenWave()
        case .wrap:
            liftTarget = 0.1
            squeezeSpring = Spring(1)
        case .squeeze:
            speed = 0
            squeeze = 1
            squeezeSpring = Spring(1)
            nextPulse = 0
            liftTarget = 0.22
            hunts.append(time)
        case .release:
            bake()
            body.markTrail()
            travelledAtStart = body.travelled
            released = false
            liftTarget = 0.35
            glideTarget = nil
        case .defend:
            liftTarget = 0.9
            defendCooldown = 4
            tongueTimer = 0
        }
        if from == .rest || from == .coilUp, s != .rest { coil = s == .coilUp ? coil : nil }
    }

    /// Makes the current shape the path (and the neck straight on it).
    private func bake() {
        body.bake()
        for j in neck.indices { neck[j] = Spring(0) }
    }

    private func think(_ dt: Double) {
        let L = length
        let c = cursor
        // The hole in the middle of the pointer's arrow.
        let prey = c.map { $0.position + tuning.cursorCentre }

        // A still pointer: count down to the hunt.
        if let c, c.isMoving, ![.strike, .wrap, .squeeze, .release].contains(state) { huntCursor = nil }

        // Rushing at it: defend.
        if let c, defendCooldown <= 0, [.idle, .glide, .rest, .notice, .stalk].contains(state) {
            let toHead = body.head - c.position
            let d = toHead.length
            if c.speed > 1100, d < 1.3 * L, c.velocity.dot(toHead) > 0.75 * c.speed * d {
                lookTarget = c.position
                enter(.defend)
                return
            }
        }

        switch state {
        case .idle:
            if canHunt(prey) && cursorStill(1.5) { enter(.notice); return }
            if stateTime > idleDuration {
                glideTarget = pickGlideTarget()
                enter(rng.chance(0.3) ? .coilUp : .glide)
            }
        case .glide, .enter:
            if state == .glide, canHunt(prey) && cursorStill(1.5) { enter(.notice); return }
            if let t = glideTarget, body.head.distance(to: t) < 0.22 * L || stateTime > 25 {
                glideTarget = nil
                enter(rng.chance(0.25) && state == .glide ? .coilUp : .idle)
            }
        case .coilUp:
            if canHunt(prey) && cursorStill(1.5) { coil = nil; enter(.notice); return }
            if let k = coil, k.turned >= k.total - 0.02 { enter(.rest) }
            if stateTime > 20 { enter(.rest) }
        case .rest:
            if tired, stateTime > restDuration { tired = false }
            if !tired, canHunt(prey) && cursorStill(2.0) { enter(.notice); return }
            if stateTime > restDuration {
                coil = nil
                glideTarget = pickGlideTarget()
                enter(.glide)
            }
        case .notice:
            guard let prey, canHunt(prey) else { enter(.idle); return }
            lookTarget = prey
            // Creeps closer once the pointer has been still a while; strikes
            // only after the full 4 to 8 seconds.
            let close = body.head.distance(to: prey) < tuning.strikeRange * L + 6
            if close, cursorStill(huntDelay) { enter(.windup) }
            else if !close, cursorStill(huntDelay * 0.5), stateTime > 0.6 { enter(.stalk) }
        case .stalk:
            guard let prey, canHunt(prey), cursorStill(0.15) else { enter(.idle); return }
            lookTarget = prey
            let close = body.head.distance(to: prey) < tuning.strikeRange * L
            if (close || stateTime > 14) && cursorStill(huntDelay) { enter(.windup) }
        case .windup:
            guard let prey, canHunt(prey), cursorStill(huntDelay) else { enter(.idle); return }
            lookTarget = prey
            if stateTime > 0.75 { enter(.strike) }
        case .strike:
            if let t = strikePoint, body.pathHead.distance(to: t) < 0.02 * L || stateTime > 0.5 { enter(.wrap) }
        case .wrap:
            if movedAway() { enter(.release); return }
            if let k = coil, k.turned >= k.total { enter(.squeeze) }
            if stateTime > 4 { enter(.squeeze) }
        case .squeeze:
            if movedAway() || cursor == nil { enter(.release) }
        case .release:
            if body.travelled - travelledAtStart > 1.05 * L {
                coil = nil
                if hunts.count >= tuning.huntsBeforeNap {
                    tired = true
                    hunts.removeAll()
                    glideTarget = pickGlideTarget()
                    enter(.coilUp)
                } else {
                    glideTarget = pickGlideTarget(awayFrom: huntCursor)
                    huntCursor = nil
                    enter(.glide)
                }
            }
        case .defend:
            if let c { lookTarget = c.position }
            if stateTime > 1.5 { enter(.idle) }
        }
    }

    private func canHunt(_ prey: Vec2?) -> Bool {
        guard let prey, !tired, let c = cursor else { return false }
        guard world.contains(c.position, margin: 0.1 * length) else { return false }
        return body.head.distance(to: prey) < tuning.huntReach * length
    }

    /// True once the pointer has been still for `seconds`, remembering where.
    private func cursorStill(_ seconds: Double) -> Bool {
        guard let c = cursor, !c.isMoving else { return false }
        if huntCursor == nil || huntCursor!.distance(to: c.position) > 3 {
            huntCursor = c.position
            huntDelay = rng.range(tuning.huntDelay.0, tuning.huntDelay.1)
        }
        return c.stillTime >= seconds
    }

    /// The pointer has gone more than a few pixels from where it was caught.
    private func movedAway() -> Bool {
        guard let c = cursor, let h = huntCursor else { return true }
        return c.position.distance(to: h) > 3.5
    }

    private func pickGlideTarget(awayFrom avoid: Vec2? = nil) -> Vec2 {
        let L = length
        let area = world.area(containing: body.head) ?? world.areas.first ?? Rect(x: 0, y: 0, width: 800, height: 600)
        let inner = area.insetBy(min(0.6 * L, min(area.width, area.height) * 0.3))
        let heading = (body.points[0] - body.points[4]).angle
        var best = inner.center, bestScore = -Double.infinity
        for _ in 0..<12 {
            let a = heading + rng.range(-1.7, 1.7)
            let p = inner.clamp(body.head + Vec2.fromAngle(a) * (rng.range(0.9, 2.6) * L))
            var score = -abs(GMath.wrapAngle((p - body.head).angle - heading)) + rng.range(0, 0.6)
            if p.distance(to: body.head) < 0.6 * L { score -= 2 }
            if let avoid { score += min(p.distance(to: avoid), 2 * L) / L }
            if score > bestScore { bestScore = score; best = p }
        }
        return best
    }

    // MARK: Coils

    private func startRestCoil() {
        let L = length
        let w = 2 * SnakePlan.halfWidth(at: 0.5) * L
        let inner = 0.032 * L, spacing = 0.7 * w
        // Total path length ≈ π(R² − r²)/spacing = L.
        let outer = (inner * inner + 0.92 * L * spacing / .pi).squareRoot()
        let heading = (body.points[0] - body.points[4]).angle
        let sign = rng.sign()
        var centre = body.head + Vec2.fromAngle(heading + sign * .pi / 2) * outer
        let area = world.area(containing: body.head) ?? world.areas.first
        if let area { centre = area.insetBy(outer + 0.1 * L).clamp(centre) }
        coil = Coil(centre: centre, sign: sign, outer: outer, inner: inner,
                    total: 2 * .pi * (outer - inner) / spacing, lastAngle: (body.head - centre).angle)
    }

    /// Where to strike from: the tangent of the coil circle around the pointer,
    /// so the strike flows straight into the wrap.
    private func planStrike() {
        guard let c = cursor else { return }
        let L = length
        let hole = c.position + tuning.cursorCentre
        let inner = tuning.holeRadius + 0.022 * L
        let spacing = 0.032 * L
        let reach = 0.8 * L
        let loops = GMath.clamp(reach / (2 * .pi * (inner + 0.6 * spacing)) * rng.range(0.92, 1.05), 1.2, 2.3)
        let outer = inner + spacing * loops
        let p = body.pathHead
        let d = p.distance(to: hole)
        let heading = body.pathHeading
        var best: (Vec2, Double)?
        var bestCost = Double.infinity
        if d > outer + 1 {
            let beta = acos(outer / d), gamma = (p - hole).angle
            for sign in [-1.0, 1.0] {
                // The tangent point whose circling direction matches the approach.
                for t in [gamma + beta, gamma - beta] {
                    let tp = hole + Vec2.fromAngle(t) * outer
                    let dir = (tp - p).normalized()
                    let tangent = (tp - hole).perpendicular.normalized() * sign
                    guard dir.dot(tangent) > 0.95 else { continue }
                    let cost = abs(GMath.wrapAngle(dir.angle - heading))
                    if cost < bestCost { bestCost = cost; best = (tp, sign) }
                }
            }
        }
        let sign = best?.1 ?? ((Vec2.fromAngle(heading).cross(hole - p) > 0) ? 1 : -1)
        strikePoint = best?.0 ?? p
        coil = Coil(centre: hole, sign: sign, outer: outer, inner: inner, total: 2 * .pi * loops,
                    lastAngle: ((best?.0 ?? p) - hole).angle)
    }

    // MARK: Moving

    private func move(_ dt: Double) {
        let L = length
        let mult = speedMultiplier
        var want = 0.0
        var wave = (amplitude: 0.0, wavelength: tuning.glide.wavelength * L)
        var steer: (Vec2, Double) -> Double = { _, _ in 0 }
        let maxK = 1 / (0.09 * L)

        switch state {
        case .glide, .enter:
            want = tuning.glide.speed * L * mult
            // Eases in and out of a glide.
            want *= GMath.smoothstep(0, 0.6, stateTime)
            if let t = glideTarget { want *= 0.35 + 0.65 * GMath.smoothstep(0.1 * L, 0.6 * L, body.head.distance(to: t)) }
            wave = (tuning.glide.amplitude, tuning.glide.wavelength * L)
            let target = glideTarget ?? body.head
            steer = { [world] p, h in
                var dir = (target - p).angle
                // Keep off the screen edges.
                let ahead = p + Vec2.fromAngle(h) * (0.3 * L)
                if !world.contains(ahead, margin: 0.12 * L), let a = world.area(containing: p) ?? world.areas.first {
                    dir = (a.center - p).angle
                }
                return SnakeSteer.toward(dir, from: h, gain: 1 / (0.35 * L), maxCurvature: maxK)
            }
            if state == .enter, world.contains(body.head, margin: 0.2 * L) { state = .glide }
        case .stalk:
            moveTimer -= dt
            if moveTimer <= 0 {
                pausing.toggle()
                moveTimer = pausing ? rng.range(0.3, 0.7) : rng.range(1.0, 1.9)
            }
            // Far off it closes in at an easy glide; the last body length is a
            // slow creep that stops now and then.
            let far = GMath.smoothstep(0.9 * L, 1.7 * L, lookTarget.map { body.head.distance(to: $0) } ?? 0)
            if far > 0.5 { pausing = false }
            let arrived = lookTarget.map { body.head.distance(to: $0) < tuning.strikeRange * L } ?? false
            want = pausing || arrived ? 0 : GMath.lerp(tuning.stalk.speed, tuning.glide.speed * 0.85, far) * L * mult
            wave = (GMath.lerp(tuning.stalk.amplitude, tuning.glide.amplitude * 0.8, far),
                    GMath.lerp(tuning.stalk.wavelength, tuning.glide.wavelength, far) * L)
            if let prey = lookTarget {
                steer = { p, h in SnakeSteer.toward((prey - p).angle, from: h, gain: 1 / (0.25 * L), maxCurvature: maxK) }
            }
        case .coilUp:
            want = 0.26 * L * mult
            if let k = coil { want *= 0.45 + 0.55 * GMath.smoothstep(0, 1.2, k.total - k.turned) }
            steer = coilSteer(gain: 1 / (0.05 * L), maxK: 1 / (0.028 * L))
        case .strike:
            want = 2.4 * L
            speed = want
            if let t = strikePoint {
                steer = { p, h in SnakeSteer.toward((t - p).angle, from: h, gain: 1 / (0.05 * L), maxCurvature: 1 / (0.05 * L)) }
            }
        case .wrap:
            let left = coil.map { $0.total - $0.turned } ?? 0
            want = (0.8 * L + 1.6 * L * exp(-stateTime / 0.15)) * GMath.smoothstep(-0.05, 1.3, left)
            want = max(want, 0.12 * L)
            steer = coilSteer(gain: 1 / (0.04 * L), maxK: 1 / (0.035 * L))
        case .release:
            let k = GMath.smoothstep(0, 0.45, stateTime)
            want = (0.85 * L * mult) * k
            wave = (0.5 * GMath.smoothstep(0.1 * L, 0.6 * L, body.travelled - travelledAtStart), tuning.glide.wavelength * L)
            if let c = coil {
                let sign = c.sign
                let centre = c.centre
                steer = { p, h in
                    // Out of the coils, carrying on round the way it wound.
                    let out = (p - centre).angle + sign * 0.75
                    return SnakeSteer.toward(out, from: h, gain: 1 / (0.12 * L), maxCurvature: 1 / (0.07 * L))
                }
            }
            loosen(dt)
        case .squeeze:
            pulse(dt)
        default:
            want = 0
        }

        // Speed changes smoothly (a strike is instant).
        if state != .strike {
            let rate = want > speed ? 3.5 : 6.0
            speed = GMath.damp(speed, want, rate: rate, dt: dt)
            if want == 0 && speed < 0.4 { speed = 0 }
        }
        if speed > 0 {
            body.crawl(speed * dt, wave: wave, steer: steer)
            if let k = coil, [.coilUp, .wrap].contains(state) {
                var kk = k
                let a = (body.pathHead - k.centre).angle
                kk.turned += max(0, GMath.wrapAngle(a - k.lastAngle) * k.sign)
                kk.lastAngle = a
                coil = kk
            }
        }
        // Head held steadier than the neck while gliding.
        let moving = GMath.smoothstep(0, 0.15 * L, speed)
        stabilise = GMath.damp(stabilise, body.waveDeviation * 0.45 * moving, rate: 8, dt: dt)
    }

    private func coilSteer(gain: Double, maxK: Double) -> (Vec2, Double) -> Double {
        guard let k = coil else { return { _, _ in 0 } }
        return { p, h in
            let f = GMath.clamp(k.turned / max(k.total, 0.01), 0, 1)
            let r = GMath.lerp(k.outer, k.inner, f)
            let dir = SnakeSteer.spiralDirection(at: p, centre: k.centre, radius: r, sign: k.sign, stiffness: 0.12)
            // Feed-forward: the curvature of the circle it is on, so it doesn't lag outward.
            let along = Vec2.fromAngle(h).dot((p - k.centre).perpendicular.normalized() * k.sign)
            let ff = along > 0.3 ? k.sign / max(p.distance(to: k.centre), 1) : 0
            return GMath.clamp(ff + GMath.wrapAngle(dir - h) * gain, -maxK, maxK)
        }
    }

    /// Coils tighten in slow pulses: squeeze a little, relax a little.
    private func pulse(_ dt: Double) {
        guard let k = coil else { return }
        nextPulse -= dt
        var target: Double
        if stateTime < 0.9 {
            target = 0.92  // the coils close in first
        } else {
            if nextPulse <= 0 { nextPulse = rng.range(1.5, 2.0) }
            let phase = 1 - nextPulse / 1.75
            target = phase < 0.3 ? 0.88 : 0.93
        }
        let before = squeezeSpring.value
        squeezeSpring.update(target: target, omega: 5, dt: dt)
        let f = squeezeSpring.value / max(before, 0.01)
        body.scaleCoil(around: k.centre, by: f, radius: (k.outer + 0.03 * length) * before)
        squeeze = squeezeSpring.value
    }

    /// The coils loosen as it slides out of them.
    private func loosen(_ dt: Double) {
        guard let k = coil else { return }
        let before = squeezeSpring.value
        squeezeSpring.update(target: 1.5, omega: 5.5, dt: dt)
        let f = squeezeSpring.value / max(before, 0.01)
        body.scaleCoil(around: k.centre, by: f, radius: (k.outer + 0.03 * length) * before, exclude: body.newPoints)
    }

    // MARK: Head, neck and tongue

    private func animateNeck(_ dt: Double) {
        let L = length
        let M = SnakePlan.neckJoints
        var targets = Array(repeating: 0.0, count: M + 1)
        var omegaScale = 1.0

        // Look around now and then.
        if [.idle, .rest].contains(state) {
            lookTimer -= dt
            if lookTimer <= 0 {
                if let c = cursor, c.position.distance(to: body.head) < 2.5 * L, rng.chance(0.6) {
                    lookTarget = c.position
                } else if rng.chance(0.35) {
                    lookTarget = nil
                } else {
                    let a = (body.points[0] - body.points[4]).angle + rng.range(-1.3, 1.3)
                    lookTarget = body.head + Vec2.fromAngle(a) * (rng.range(0.5, 1.4) * L)
                }
                lookTimer = state == .rest ? rng.range(3, 9) : rng.range(1.2, 3.5)
            }
            if let c = cursor, let t = lookTarget, t.distance(to: c.position) < 40, c.isMoving { lookTarget = c.position }
        }

        let bends: Bool = [.idle, .rest, .notice, .windup, .defend, .squeeze].contains(state)
        if bends, let t = lookTarget {
            // Turn toward the target, mostly in the front of the neck.
            let base = (body.pathPoints[0] - body.pathPoints[3]).angle
            let limit = state == .rest ? 0.9 : 1.6
            let delta = GMath.clamp(GMath.wrapAngle((t - body.pathPoints[2]).angle - base), -limit, limit)
            let joints = state == .rest || state == .squeeze ? 6 : M
            var weights = (1...joints).map { 1 + 0.8 * (1 - Double($0 - 1) / Double(joints)) }
            let sum = weights.reduce(0, +)
            weights = weights.map { $0 / sum }
            for j in 1...joints { targets[j] = delta * weights[j - 1] }
        }
        if state == .windup || state == .defend {
            // Neck drawn back into an S, head still on target.
            let amp = state == .defend ? 0.3 : 0.24
            let ramp = GMath.smoothstep(0, 0.35, stateTime)
            for j in 2...M {
                let u = Double(j - 2) / Double(M - 2)
                targets[j] += amp * ramp * sin(2 * .pi * u) * (1 - 0.3 * u)
            }
        }
        if state == .strike { omegaScale = 3.2 }

        // The head turns first, then the neck follows.
        for j in 1...M {
            let omega = (13 - 8 * Double(j) / Double(M)) * omegaScale
            neck[j].update(target: GMath.clamp(targets[j], -0.34, 0.34), omega: omega, dt: dt)
            body.offsets[j] = neck[j].value
        }
        body.anchor = M
        body.resample()

        lift.update(target: liftTarget, omega: state == .strike ? 14 : 4.5, dt: dt)
        gaze = lookTarget ?? cursor.map(\.position)
    }

    private func animateTongue(_ dt: Double) {
        if let t0 = tongueTime {
            let t = t0 + dt
            tongueTime = t
            tonguePhase += dt * 2 * .pi * 9
            let d = tongueDuration
            tongueOut = GMath.smoothstep(0, 0.07, t) * (1 - GMath.smoothstep(d - 0.09, d, t))
            if t >= d { tongueTime = nil; tongueOut = 0 }
            return
        }
        tongueTimer -= dt
        guard tongueTimer <= 0 else { return }
        if [.strike, .wrap].contains(state) { tongueTimer = 0.3; return }
        tongueTime = 0
        tongueDuration = rng.range(0.4, 0.75)
        tonguePhase = rng.range(0, 2 * .pi)
        switch state {
        case .notice, .stalk, .windup, .defend: tongueTimer = rng.range(0.55, 1.2)
        case .rest: tongueTimer = tired ? rng.range(12, 25) : rng.range(5, 12)
        case .squeeze: tongueTimer = rng.range(2.5, 5)
        default: tongueTimer = rng.range(2.2, 5.5)
        }
    }

    // MARK: Pose

    public func makePose() -> SnakePose {
        let L = length
        let n = body.count
        let breathing = [.rest, .idle, .squeeze].contains(state) ? sin(time * 2 * .pi / 4.2) : 0
        var widths: [Double] = []
        var lifts: [Double] = []
        widths.reserveCapacity(n); lifts.reserveCapacity(n)
        let M = Double(SnakePlan.neckJoints)
        for i in 0..<n {
            let t = Double(i) / Double(n - 1)
            let breathe = 1 + 0.03 * breathing * GMath.smoothstep(0.1, 0.3, t) * (1 - GMath.smoothstep(0.6, 0.8, t))
            let tight = state == .squeeze ? 1 + 0.06 * GMath.clamp((0.95 - squeeze) / 0.07, 0, 1) * GMath.smoothstep(0.08, 0.2, t) : 1
            widths.append(SnakePlan.halfWidth(at: t) * L * breathe * tight)
            let u = Double(i) / M
            lifts.append(lift.value * pow(max(0, 1 - u), 1.6))
        }
        let pts = body.points
        let dir = (pts[0] - pts[2]).normalized().rotated(by: -stabilise)
        var pose = SnakePose(length: L, points: pts, halfWidths: widths, lift: lifts, headDirection: dir, gaze: gaze)
        pose.tongueOut = tongueOut
        pose.tongueFlick = tonguePhase
        pose.patternSeed = patternSeed
        return pose
    }

    // MARK: Windows

    /// Drawn just above the window under its head (or above everything on the
    /// frontmost one, or on the desktop).
    private func layer(for scene: DesktopScene) -> DrawLayer {
        if scene.windows.isEmpty { return .top }
        switch scene.frontmost(at: body.head) {
        case .desktop: return .desktop
        case .window(let id): return scene.index(of: id) == 0 ? .top : .above(id)
        }
    }

    // MARK: Previews and tests

    /// Puts the snake in a state right away (previews).
    public func force(_ s: SnakeState) { enter(s) }

    /// Moves the whole snake (previews).
    public func place(head: Vec2, heading: Double, curve: Double = 1) {
        body = SnakeBody(length: length, head: head, heading: heading, curve: curve)
    }

    public var coilProgress: Double { coil.map { $0.turned / max($0.total, 0.01) } ?? 0 }
}
