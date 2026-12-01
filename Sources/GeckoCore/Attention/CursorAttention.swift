import Foundation

/// What a pet can sense about the mouse pointer this frame, in world
/// coordinates (AppKit global space, y up). Filled in by the app from
/// `NSEvent.mouseLocation`; tests and the preview tool script it.
public struct CursorInput: Sendable, Equatable {
    public var position: Vec2
    /// Smoothed pointer velocity (points per second).
    public var velocity: Vec2
    /// `velocity.length`.
    public var speed: Double
    /// Seconds since the pointer last moved.
    public var stillTime: Double
    /// False while the pointer is on another display than the pet: it can't see it there.
    public var onSameDisplay: Bool

    public init(position: Vec2, velocity: Vec2 = .zero, stillTime: Double = 0, onSameDisplay: Bool = true) {
        self.position = position
        self.velocity = velocity
        self.speed = velocity.length
        self.stillTime = stillTime
        self.onSameDisplay = onSameDisplay
    }

    /// Moved within the last couple of frames.
    public var isMoving: Bool { stillTime < 0.12 }
}

/// Species-agnostic interest in the mouse pointer.
///
/// It knows nothing about anatomy: it takes the observer's position and a size
/// (all distances and speeds in `Tuning` are in multiples of that size) and
/// produces perception (`alertness`, `gazeTarget`), motivation (`interest`,
/// `boredom`, `drive`) and one-shot `Event`s. A pet's behaviour machine maps
/// those to its own states and body language; the gecko's is `BehaviourMachine`.
///
/// Lifecycle: unaware → alertness builds while the pointer moves nearby (or
/// moves again after a pause) → `.noticed`, engaged → drive is watch /
/// approach / follow, `wantsPounce` after the pointer sits still close by →
/// boredom grows until `.lostInterest`, then a cooldown during which only
/// strong stimuli re-engage. A fast flick close by gives `.startled` at any time.
public struct CursorAttention: Sendable {
    public struct Tuning: Sendable {
        /// Pointer movement inside this radius builds alertness.
        public var awarenessRadius = 4.8
        /// Alertness needed to notice, picked per engagement (randomness).
        public var noticeThreshold: ClosedRange<Double> = 0.35...0.8
        /// A flick passing within this radius at `startleSpeed` or faster startles.
        public var startleRadius = 2.4
        public var startleSpeed = 14.0
        /// Not every flick startles; the rest only get noticed.
        public var startleChance = 0.85
        /// Preferred watching distance, picked per engagement.
        public var comfortDistance: ClosedRange<Double> = 1.3...1.9
        /// Pointer speed (sizes/s) at which a moving pointer is followed rather than approached.
        public var followMinSpeed = 0.6
        /// A still pointer within this radius invites a pounce after `pounceDelay` seconds.
        public var pounceRadius = 2.6
        public var pounceDelay: ClosedRange<Double> = 2.2...4.2
        /// Seconds before the next pounce is allowed.
        public var pounceRefractory: ClosedRange<Double> = 5...9
        /// Seconds of engagement before boredom wins, picked per engagement.
        public var attentionSpan: ClosedRange<Double> = 22...45
        /// Beyond this distance for a few seconds the pointer is given up on.
        public var loseRadius = 9.0
        /// After losing interest, noticing is much harder for this long.
        public var cooldown: ClosedRange<Double> = 12...30
        /// Seconds for boredom to fade from 1 to 0 while not engaged.
        public var boredomRecovery = 90.0
        public init() {}
    }

    public enum Event: Sendable, Equatable {
        case noticed
        case startled(from: Vec2)
        case lostInterest
    }

    /// What the observer would like to do about the pointer while engaged.
    public enum Drive: Sendable, Equatable {
        case none
        /// Close enough: watch it.
        case watch
        /// Too far away and not running off: creep closer.
        case approach
        /// Moving away at a moderate pace: go after it.
        case follow
    }

    public var tuning: Tuning
    public private(set) var isEngaged = false
    /// 0… builds toward the notice threshold while unaware.
    public private(set) var alertness = 0.0
    /// 0…1+, grows while engaged, fades slowly while not.
    public private(set) var boredom = 0.0
    public var interest: Double { isEngaged ? max(0, 1 - boredom) : 0 }
    public private(set) var drive: Drive = .none
    /// Where to look: the pointer (slightly ahead of it) while engaged, or a
    /// peripheral glance while alertness builds. Nil when there's nothing to look at.
    public private(set) var gazeTarget: Vec2?
    /// Watching distance for this engagement (sizes).
    public private(set) var comfortDistance = 1.6
    /// Distance to the pointer (sizes); infinity when it can't be seen.
    public private(set) var cursorDistance = Double.infinity
    /// The pointer sits still close by and a pounce is allowed. Call `didPounce` when acting on it.
    public private(set) var wantsPounce = false
    public private(set) var engagedTime = 0.0
    public private(set) var cooldownRemaining = 0.0

    private var threshold = 0.55
    private var span = 30.0
    private var pounceDelay = 3.0
    private var pounceRefractory = 0.0
    private var startleRefractory = 0.0
    private var lastCursor: Vec2?
    private var lastStill = 0.0
    private var wasInside = false
    private var flickActive = false
    private var farTime = 0.0
    private var absentTime = 0.0

    public init(tuning: Tuning = Tuning()) { self.tuning = tuning }

    /// - Parameters:
    ///   - cursor: nil when sensing is switched off (engagement ends at once).
    ///   - observer: where the pet's eyes are.
    ///   - size: the pet's size in points; scales every distance and speed.
    ///   - sensitivity: 1 awake, lower when drowsy or asleep, 0 when it can't react.
    public mutating func update(dt: Double, cursor: CursorInput?, observer: Vec2, size: Double,
                                sensitivity: Double = 1, rng: inout SeededRandom) -> Event? {
        let T = tuning
        cooldownRemaining = max(0, cooldownRemaining - dt)
        pounceRefractory -= dt
        startleRefractory -= dt

        guard let cursor else {
            lastCursor = nil
            alertness = 0
            cursorDistance = .infinity
            if isEngaged { return disengage(&rng) }
            gazeTarget = nil
            recover(dt)
            return nil
        }
        guard cursor.onSameDisplay else {
            lastCursor = nil
            wantsPounce = false
            cursorDistance = .infinity
            alertness = max(0, alertness - dt)
            if isEngaged {
                absentTime += dt
                if absentTime > 1.5 { return disengage(&rng) }
            } else {
                gazeTarget = nil
                recover(dt)
            }
            return nil
        }
        absentTime = 0

        let d = cursor.position.distance(to: observer) / size
        // Closest approach along the pointer's path since the last update, so a
        // fast flick isn't missed at low frame rates.
        let dPath = Self.segmentDistance(observer, lastCursor ?? cursor.position, cursor.position) / size
        lastCursor = cursor.position
        cursorDistance = d
        let speed = cursor.speed / size
        let moving = cursor.isMoving
        let movedAfterPause = moving && lastStill > 1.5
        lastStill = cursor.stillTime

        // Startle: a fast flick close by, more so when it comes toward the observer.
        let closing = cursor.velocity.dot((observer - cursor.position).normalized()) > 0
        let radius = T.startleRadius * (closing ? 1 : 0.6) * (0.6 + 0.4 * sensitivity)
        let flick = moving && speed >= T.startleSpeed && dPath < radius && sensitivity > 0
        if flick && !flickActive {
            flickActive = true
            if startleRefractory <= 0 && rng.chance(T.startleChance) {
                startleRefractory = 2.5
                if !isEngaged { engage(&rng) }
                boredom += 0.1
                gazeTarget = cursor.position
                return .startled(from: cursor.position)
            }
            alertness += 1  // too quick to flinch, but it certainly saw that
        } else if !flick {
            flickActive = false
        }

        if !isEngaged {
            recover(dt)
            let R = T.awarenessRadius * (0.5 + 0.5 * sensitivity)
            let inside = d < R
            if inside && moving {
                let proximity = 1 - d / R
                let motion = GMath.clamp(0.4 + speed / 4, 0.4, 1)
                var gain = (0.5 + 2.0 * proximity * proximity) * motion * sensitivity
                if cooldownRemaining > 0 { gain *= 0.25 }
                alertness += gain * dt
                if !wasInside { alertness += 0.15 * sensitivity }
                if movedAfterPause { alertness += 0.3 * sensitivity }
            }
            wasInside = inside
            alertness = max(0, alertness - 0.2 * dt)
            // Before it really notices, the eyes already flick toward the movement.
            gazeTarget = inside && alertness > 0.2 && sensitivity >= 0.5 ? cursor.position : nil
            if alertness >= threshold && sensitivity > 0 {
                engage(&rng)
                gazeTarget = cursor.position
                return .noticed
            }
            return nil
        }

        // Engaged.
        engagedTime += dt
        gazeTarget = cursor.position + cursor.velocity * 0.08  // a little ahead of a moving pointer
        var rate = 1 / span
        if drive == .follow { rate *= 1.4 }                     // chasing is tiring
        if moving && d < comfortDistance + 1.5 { rate *= 0.6 }  // a lively pointer close by is fascinating
        if cursor.stillTime > 6 && !wantsPounce { rate *= 2 }  // a dead pointer is dull
        boredom += rate * dt
        farTime = d > T.loseRadius ? farTime + dt : 0
        if boredom >= 1 || farTime > 3 { return disengage(&rng) }

        // Drive, with hysteresis so it doesn't flicker at the boundaries.
        let c = comfortDistance
        if moving && speed >= T.followMinSpeed && d > c + 0.6 {
            drive = .follow
        } else if drive == .follow && cursor.stillTime < 0.6 && d > c + 0.3 {
            drive = .follow
        } else if d > c + (drive == .approach || drive == .follow ? 0.25 : 0.9) {
            drive = .approach
        } else {
            drive = .watch
        }
        wantsPounce = drive == .watch && cursor.stillTime >= pounceDelay && d < T.pounceRadius
            && d > 0.3 && pounceRefractory <= 0
        return nil
    }

    /// The pet acted on `wantsPounce`.
    public mutating func didPounce(rng: inout SeededRandom) {
        wantsPounce = false
        pounceRefractory = rng.range(tuning.pounceRefractory.lowerBound, tuning.pounceRefractory.upperBound)
        pounceDelay = rng.range(tuning.pounceDelay.lowerBound, tuning.pounceDelay.upperBound)
        boredom += 0.18
    }

    private mutating func engage(_ rng: inout SeededRandom) {
        let T = tuning
        isEngaged = true
        alertness = 0
        engagedTime = 0
        farTime = 0
        drive = .watch
        threshold = rng.range(T.noticeThreshold.lowerBound, T.noticeThreshold.upperBound)
        comfortDistance = rng.range(T.comfortDistance.lowerBound, T.comfortDistance.upperBound)
        span = rng.range(T.attentionSpan.lowerBound, T.attentionSpan.upperBound)
        pounceDelay = rng.range(T.pounceDelay.lowerBound, T.pounceDelay.upperBound)
        pounceRefractory = max(pounceRefractory, 1.5)
    }

    private mutating func disengage(_ rng: inout SeededRandom) -> Event {
        isEngaged = false
        drive = .none
        wantsPounce = false
        gazeTarget = nil
        alertness = 0
        boredom = max(boredom, 0.6)
        cooldownRemaining = rng.range(tuning.cooldown.lowerBound, tuning.cooldown.upperBound)
        return .lostInterest
    }

    private mutating func recover(_ dt: Double) {
        boredom = max(0, boredom - dt / tuning.boredomRecovery)
    }

    static func segmentDistance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let ab = b - a
        let l2 = ab.lengthSquared
        guard l2 > 1e-9 else { return p.distance(to: a) }
        let t = GMath.clamp((p - a).dot(ab) / l2, 0, 1)
        return p.distance(to: a + ab * t)
    }
}
