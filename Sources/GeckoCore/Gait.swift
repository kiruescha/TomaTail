import Foundation

/// How the legs are coordinated.
public enum GaitMode: Sendable, Equatable {
    /// Diagonal pairs step together (walking and running).
    case trot
    /// One foot at a time, the other three planted: slow and deliberate
    /// (climbing; later used on window edges).
    case crawl
}

public enum LegID: Int, CaseIterable, Sendable {
    case frontLeft, frontRight, backLeft, backRight

    public var isFront: Bool { self == .frontLeft || self == .frontRight }
    /// +1 for the left side of the body, -1 for the right.
    public var side: Double { (self == .frontLeft || self == .backLeft) ? 1 : -1 }
    /// Lizards walk with a diagonal (trot-like) gait: these pairs move together.
    public var diagonalGroup: Int { (self == .frontLeft || self == .backRight) ? 0 : 1 }
}

/// One leg. The foot is stored in world coordinates, so while it is planted it
/// stays glued to the desktop while the body moves over it.
public struct Leg: Sendable {
    public let id: LegID
    public var foot: Vec2
    public var stepStart: Vec2
    /// nil while the foot is planted; 0…1 while stepping.
    public var stepProgress: Double?

    public var isPlanted: Bool { stepProgress == nil }
    /// 0 when planted, peaks at 1 mid-step. Used to draw the foot "lifted".
    public var lift: Double { stepProgress.map { sin(.pi * $0) } ?? 0 }
}

/// Procedural gait: decides when each foot steps and where it lands.
public struct Gait: Sendable {
    public private(set) var legs: [Leg]
    public var mode: GaitMode = .trot
    private var lastGroup = 1
    private var stillTime = 0.0
    /// Next leg in the crawl sequence (index into `crawlOrder`).
    private var crawlIndex = 0
    /// Lateral-sequence crawl, as lizards do: hind, fore on one side, then the other.
    private static let crawlOrder: [LegID] = [.backLeft, .frontLeft, .backRight, .frontRight]

    public init(feet: [LegID: Vec2]) {
        legs = LegID.allCases.map { Leg(id: $0, foot: feet[$0]!, stepStart: feet[$0]!, stepProgress: nil) }
    }

    /// - Parameters:
    ///   - ideal: where each foot would rest for the current body pose.
    ///   - velocity: body velocity, used to place feet ahead of the body.
    ///   - length: body length, scales step thresholds.
    ///   - attach: shoulder/hip points and `reach` the full limb length. When
    ///     given, landing spots stay within reach and over-stretched feet step.
    public mutating func update(dt: Double, ideal: [LegID: Vec2], velocity: Vec2, length: Double,
                                attach: [LegID: Vec2] = [:], reach: Double = .infinity) {
        let speed = velocity.length
        let speedFactor = GMath.clamp(speed / (3.0 * length), 0, 1)
        // Cap the swing time so the body never travels more than a stride
        // while a foot is in the air; otherwise planted feet trail far behind.
        let stepDuration = mode == .crawl
            ? GMath.clamp(0.028 * length / max(speed, 1e-6), 0.12, 0.22)
            : max(0.04, min(GMath.lerp(0.20, 0.085, speedFactor), 0.1 * length / max(speed, 1e-6)))
        // Land a little ahead of the rest position, but never beyond what the
        // limb can reach (an unclamped lead put the front feet out of reach).
        // A crawling foot stays down for three steps, so it lands further ahead.
        let rawLead = velocity * (stepDuration * (mode == .crawl ? 3 : 0.5))
        let lead = rawLead.normalized(or: .zero) * min(rawLead.length, (mode == .crawl ? 0.09 : 0.05) * length)

        stillTime = speed < 0.05 * length ? stillTime + dt : 0

        func landing(_ id: LegID) -> Vec2 {
            let t = ideal[id]! + lead
            guard let a = attach[id] else { return t }
            let d = t - a
            return d.length > 0.92 * reach ? a + d.normalized() * (0.92 * reach) : t
        }

        // Advance steps in progress. The landing spot tracks the moving body.
        for i in legs.indices {
            guard var p = legs[i].stepProgress else { continue }
            p += dt / stepDuration
            let target = landing(legs[i].id)
            if p >= 1 {
                legs[i].foot = target
                legs[i].stepProgress = nil
            } else {
                var foot = Vec2.lerp(legs[i].stepStart, target, GMath.easeInOut(p))
                // A foot in the air is carried by the leg: keep it within reach
                // while the body moves on from where the step started.
                if let a = attach[legs[i].id], foot.distance(to: a) > reach {
                    foot = a + (foot - a).normalized() * reach
                }
                legs[i].foot = foot
                legs[i].stepProgress = p
            }
        }

        if mode == .crawl {
            crawlStep(ideal: ideal, speed: speed, length: length, attach: attach, reach: reach)
            return
        }

        let stepping = Set(legs.filter { !$0.isPlanted }.map { $0.id.diagonalGroup })
        let trigger = (stillTime > 0.12 ? 0.018 : 0.075) * length
        let maxStretch = 0.16 * length

        // Pick the group that most needs to step, alternating when tied.
        var need = [0.0, 0.0]
        var forced = [false, false]
        // Measured from the rest position, so the stance is centred on it:
        // feet land ahead of it and lift once they have fallen behind it.
        for leg in legs where leg.isPlanted {
            let err = leg.foot.distance(to: ideal[leg.id]!)
            need[leg.id.diagonalGroup] = max(need[leg.id.diagonalGroup], err)
            let overReach = attach[leg.id].map { leg.foot.distance(to: $0) > reach } ?? false
            if err > maxStretch || overReach { forced[leg.id.diagonalGroup] = true }
        }
        let preferred = 1 - lastGroup
        for g in [preferred, 1 - preferred] {
            let otherBusy = stepping.contains(1 - g)
            guard !stepping.contains(g), need[g] > trigger, !otherBusy || forced[g] else { continue }
            for i in legs.indices where legs[i].id.diagonalGroup == g && legs[i].isPlanted {
                let err = legs[i].foot.distance(to: ideal[legs[i].id]!)
                // In a stopped pose only feet that are noticeably off move.
                if err > trigger * 0.35 || forced[g] {
                    legs[i].stepStart = legs[i].foot
                    legs[i].stepProgress = 0
                }
            }
            lastGroup = g
            break
        }
        // Rescue: a planted foot the body has swung out of reach (a quick turn
        // on the spot) steps even while its diagonal partner is still in the air.
        for i in legs.indices where legs[i].isPlanted {
            if let a = attach[legs[i].id], legs[i].foot.distance(to: a) > reach {
                legs[i].stepStart = legs[i].foot
                legs[i].stepProgress = 0
            }
        }
    }

    /// Crawl: at most one foot in the air (except to rescue an over-stretched
    /// leg). While moving the feet cycle in a fixed order; when stopped only
    /// feet that are noticeably off their rest spot step.
    private mutating func crawlStep(ideal: [LegID: Vec2], speed: Double, length: Double,
                                    attach: [LegID: Vec2], reach: Double) {
        let anyStepping = legs.contains { !$0.isPlanted }
        for i in legs.indices where legs[i].isPlanted {
            if let a = attach[legs[i].id], legs[i].foot.distance(to: a) > reach {
                legs[i].stepStart = legs[i].foot
                legs[i].stepProgress = 0
            }
        }
        guard !anyStepping, !legs.contains(where: { !$0.isPlanted }) else { return }
        let trigger = 0.03 * length
        let moving = speed > 0.02 * length
        let id = Self.crawlOrder[crawlIndex]
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return }
        let err = legs[i].foot.distance(to: ideal[id]!)
        if moving || err > trigger {
            legs[i].stepStart = legs[i].foot
            legs[i].stepProgress = 0
        }
        // Skip feet that are already in place when standing still.
        crawlIndex = (crawlIndex + 1) % Self.crawlOrder.count
    }

    /// Lifts every foot and holds it at the given position (flailing in a fall).
    public mutating func setAirborne(feet: [LegID: Vec2]) {
        for i in legs.indices {
            legs[i].foot = feet[legs[i].id]!
            legs[i].stepStart = legs[i].foot
            legs[i].stepProgress = 0.5
        }
    }

    /// Plants every foot where it is (re-gripping after a fall).
    /// Moves every foot rigidly (the gecko is carried by a moving window).
    public mutating func translate(by d: Vec2) {
        for i in legs.indices {
            legs[i].foot += d
            legs[i].stepStart += d
        }
    }

    public mutating func plantAll() {
        for i in legs.indices {
            legs[i].stepStart = legs[i].foot
            legs[i].stepProgress = nil
        }
    }

    /// Instantly re-plants every foot (used after a teleport, e.g. a display change).
    public mutating func reset(feet: [LegID: Vec2]) {
        for i in legs.indices {
            legs[i].foot = feet[legs[i].id]!
            legs[i].stepStart = legs[i].foot
            legs[i].stepProgress = nil
        }
    }
}

public enum LimbIK {
    /// Two-bone inverse kinematics in 2D. Returns the elbow/knee position.
    /// `bendHint` is a direction the joint should bulge toward.
    public static func joint(root: Vec2, end: Vec2, upper a: Double, lower b: Double, bendHint: Vec2) -> Vec2 {
        let d = GMath.clamp(root.distance(to: end), abs(a - b) + 1e-4, a + b - 1e-4)
        let dir = (end - root).normalized()
        let cosA = GMath.clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1)
        let alpha = acos(cosA)
        let k1 = root + dir.rotated(by: alpha) * a
        let k2 = root + dir.rotated(by: -alpha) * a
        return (k1 - root).dot(bendHint) >= (k2 - root).dot(bendHint) ? k1 : k2
    }
}
