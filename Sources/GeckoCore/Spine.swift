import Foundation

/// Proportions of the gecko, all expressed as fractions of its total length
/// (snout to tail tip). Changing `length` scales the whole creature.
public struct BodyPlan: Sendable {
    public var length: Double

    /// Segment lengths along the spine as fractions of `length`, snout first.
    /// 2 head segments, 6 trunk segments, 13 tail segments.
    public static let segmentFractions: [Double] =
        [0.05, 0.05] + Array(repeating: 0.06, count: 6) + Array(repeating: 0.54 / 13, count: 13)

    /// Maximum bend at each spine joint (radians). Joint 1 is rigid with the
    /// head, joint 2 is the neck, the tail is the most flexible.
    public static let maxBend: [Double] = {
        var b = [Double](repeating: 0.32, count: segmentFractions.count + 1)
        b[0] = 0; b[1] = 0; b[2] = 0.55
        for i in 9..<b.count { b[i] = 0.42 }
        return b
    }()

    /// Half-width of the body outline at a fraction t along the spine.
    public static let halfWidthKeys: [(Double, Double)] = [
        (0.000, 0.030), (0.030, 0.068), (0.062, 0.076), (0.110, 0.046),
        (0.150, 0.052), (0.240, 0.088), (0.320, 0.084), (0.410, 0.056),
        (0.470, 0.044), (0.700, 0.021), (1.000, 0.004),
    ]

    // Landmarks (fractions along the spine).
    public static let eyeT = 0.058
    /// Where the head turns relative to the trunk.
    public static let neckT = 0.12
    public static let shoulderT = 0.195
    public static let hipT = 0.405
    public static let tailStartIndex = 9

    // Limb dimensions (fractions of length).
    public static let upperLimb = 0.074
    public static let lowerLimb = 0.068
    public static let limbReach = 0.118
    public static let toeLength = 0.034
    public static let eyeRadius = 0.034

    public init(length: Double) { self.length = length }

    public var segmentLengths: [Double] { Self.segmentFractions.map { $0 * length } }
    public func halfWidth(at t: Double) -> Double { GMath.profile(Self.halfWidthKeys, at: t) * length }
}

/// A chain of points from snout to tail tip that follows the head
/// ("follow the leader"). Each point is dragged behind its predecessor at a
/// fixed distance, and joint angles are limited so the body never folds.
/// This gives the tail natural, inertia-like trailing for free.
public struct Spine: Sendable {
    public private(set) var points: [Vec2]
    public let segmentLengths: [Double]
    public let maxBend: [Double]
    /// Cumulative arc length at each point, normalised to [0, 1].
    public let fractions: [Double]

    public init(head: Vec2, heading: Double, plan: BodyPlan) {
        segmentLengths = plan.segmentLengths
        maxBend = BodyPlan.maxBend
        let back = -Vec2.fromAngle(heading)
        var pts = [head]
        for l in segmentLengths { pts.append(pts.last! + back * l) }
        points = pts
        let total = segmentLengths.reduce(0, +)
        var acc = 0.0
        var f = [0.0]
        for l in segmentLengths { acc += l; f.append(acc / total) }
        fractions = f
    }

    public var count: Int { points.count }

    /// Moves the head to `head` facing `heading` and drags the rest along.
    ///
    /// - Parameters:
    ///   - curl: preferred relative angle per joint (used for idle tail poses).
    ///   - curlWeight: 0…1, how strongly joints move toward `curl` this frame.
    ///   - hold: 0…1, how much joints keep their current bend instead of being
    ///     dragged. Dragging alone turns any bend change into a kink that
    ///     travels down the tail, so a resting gecko holds its shape.
    public mutating func follow(head: Vec2, heading: Double, curl: [Double]? = nil, curlWeight: Double = 0,
                                hold: Double = 0) {
        var held = [Double](repeating: 0, count: points.count)
        if hold > 0 {
            var ref = (points[1] - points[0]).normalized(or: -Vec2.fromAngle(heading))
            for i in 1..<points.count {
                let dir = (points[i] - points[i - 1]).normalized(or: ref)
                held[i] = ref.signedAngle(to: dir)
                ref = dir
            }
        }
        points[0] = head
        var reference = -Vec2.fromAngle(heading)  // direction pointing toward the tail
        for i in 1..<points.count {
            let natural = (points[i] - points[i - 1]).normalized(or: reference)
            var a = reference.signedAngle(to: natural)
            if hold > 0 { a += (held[i] - a) * hold }
            if let curl, curlWeight > 0, i < curl.count {
                a += (curl[i] - a) * curlWeight
            }
            a = GMath.clamp(a, -maxBend[i], maxBend[i])
            let dir = reference.rotated(by: a)
            points[i] = points[i - 1] + dir * segmentLengths[i - 1]
            reference = dir
        }
    }

    /// Moves the whole chain rigidly (used while the gecko slides down).
    public mutating func translate(by d: Vec2) {
        for i in points.indices { points[i] += d }
    }

    /// Rotates the whole chain rigidly about `pivot`.
    public mutating func rotate(by a: Double, around pivot: Vec2) {
        for i in points.indices { points[i] = pivot + (points[i] - pivot).rotated(by: a) }
    }

    /// Position and forward direction (toward the head) at fraction t.
    public func sample(at t: Double) -> (point: Vec2, forward: Vec2) {
        let t = GMath.clamp(t, 0, 1)
        var i = 1
        while i < fractions.count - 1 && fractions[i] < t { i += 1 }
        let f0 = fractions[i - 1], f1 = fractions[i]
        let u = f1 > f0 ? (t - f0) / (f1 - f0) : 0
        let p = Vec2.lerp(points[i - 1], points[i], u)
        let fwd = (points[i - 1] - points[i]).normalized()
        return (p, fwd)
    }

    /// Forward direction at point index i.
    public func forward(at i: Int) -> Vec2 {
        if i == 0 { return (points[0] - points[1]).normalized() }
        return (points[i - 1] - points[i]).normalized()
    }
}
