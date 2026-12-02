import Foundation

/// Proportions of the snake, as fractions of its length L (snout to tail tip).
public enum SnakePlan {
    /// Body points along the spine (segments = points - 1).
    public static let segments = 64
    /// Head length and half-width.
    public static let headLength = 0.072
    public static let headHalfWidth = 0.033
    /// Joints the neck can bend on its own while the body lies still (about a quarter of the body).
    public static let neckJoints = 16

    /// Half-width of the body at fraction t along it: slim neck, thick middle,
    /// a short tapering tail behind the vent (about the last fifth).
    static let halfWidthKeys: [(Double, Double)] = [
        (0.000, 0.017), (0.060, 0.0175), (0.100, 0.0195), (0.200, 0.0250), (0.330, 0.0283),
        (0.500, 0.0292), (0.640, 0.0272), (0.760, 0.0220), (0.840, 0.0152), (0.930, 0.0072), (1.000, 0.0012),
    ]

    public static func halfWidth(at t: Double) -> Double { GMath.profile(halfWidthKeys, at: t) }
}

/// The snake's body: a chain of points that follows exactly the path the head
/// has taken (`trail`), so no part of it ever slides sideways, the way a real
/// snake pushes off the ground. On top of the path, joints can be bent on
/// purpose (`offsets`): the neck turns the head to look, pulls back into an S
/// before a strike. `bake()` turns whatever shape the body has into its new
/// path, so path following can carry on from any pose without a jump.
public struct SnakeBody: Sendable {
    public private(set) var length: Double
    public let count: Int
    public var segment: Double { length / Double(count - 1) }

    /// The head's path, oldest first; the last point is where the head is.
    public private(set) var trail: [Vec2]
    /// Points written to the trail since `markTrail()`.
    public private(set) var newPoints = 0

    // Serpenoid steering. The head's heading along the path is
    // θ(s) = mean + amplitude·cos(phase), with phase advancing 2π per wavelength:
    // its curvature is sinusoidal in arc length, the curve real snakes trace.
    public private(set) var meanHeading: Double
    public private(set) var phase = Double.pi / 2
    public private(set) var amplitude = 0.0
    /// Distance the head has moved in total (drives small details).
    public private(set) var travelled = 0.0

    /// Extra bend per joint on top of the path (radians), headward of `anchor`.
    public var offsets: [Double]
    /// The joint that stays on the path while the neck bends.
    public var anchor = SnakePlan.neckJoints

    /// Points from snout tip (0) to tail tip, path plus offsets.
    public private(set) var points: [Vec2] = []
    /// The same without offsets.
    public private(set) var pathPoints: [Vec2] = []

    public init(length L: Double, head: Vec2, heading: Double, curve: Double = 0) {
        length = L
        count = SnakePlan.segments + 1
        meanHeading = heading
        offsets = Array(repeating: 0, count: SnakePlan.segments + 1)
        // A relaxed body: a gentle bend behind the head, written as a path.
        var pts = [head]
        var dir = heading + .pi
        let step = L / Double(SnakePlan.segments) / 2
        for i in 0..<(Int(1.6 * L / step)) {
            dir += curve * step / L * sin(Double(i) * step / L * 2 * .pi * 1.2) * 2.4
            pts.append(pts.last! + Vec2.fromAngle(dir) * step)
        }
        trail = pts.reversed()
        resample()
    }

    // MARK: Moving along the path

    public var head: Vec2 { points[0] }
    public var pathHead: Vec2 { trail[trail.count - 1] }
    /// The direction the path's head points.
    public var pathHeading: Double { meanHeading + amplitude * cos(phase) }
    /// How far the head's heading swings off the mean right now (the wave).
    public var waveDeviation: Double { amplitude * cos(phase) }

    /// Moves the head `distance` along the path. `steer` returns the extra
    /// curvature (1/points) wanted at the head's position and mean heading;
    /// `wave` is the undulation (amplitude in radians, wavelength in points).
    public mutating func crawl(_ distance: Double, wave: (amplitude: Double, wavelength: Double),
                               steer: (Vec2, Double) -> Double) {
        guard distance > 0 else { return }
        let steps = max(1, Int(ceil(distance / 1.2)))
        let ds = distance / Double(steps)
        var p = pathHead
        for _ in 0..<steps {
            // Amplitude changes over distance, not time, so the path's shape
            // doesn't depend on speed.
            amplitude += (wave.amplitude - amplitude) * (1 - exp(-ds / (0.22 * length)))
            phase += 2 * .pi * ds / max(wave.wavelength, 1)
            meanHeading += steer(p, meanHeading) * ds
            p += Vec2.fromAngle(pathHeading) * ds
            trail.append(p)
            newPoints += 1
            travelled += ds
        }
        trim()
        resample()
    }

    /// Starts the wave from the current head direction (heading straight on).
    public mutating func restartWave(heading: Double? = nil) {
        let h = heading ?? Vec2(head.x - points[3].x, head.y - points[3].y).angle
        phase = .pi / 2
        amplitude = 0
        meanHeading = h
    }

    /// Stops the undulation where it is: the path carries on straight from here.
    public mutating func flattenWave() {
        meanHeading = pathHeading
        amplitude = 0
    }

    /// Turns the current shape (offsets included) into the path and clears the offsets.
    public mutating func bake() {
        var pts = points.reversed() as [Vec2]
        // Continue straight behind the tail tip, so the tail has path to slide into.
        let n = pts.count
        let back = (pts[0] - pts[1]).normalized()
        var ext: [Vec2] = []
        let step = segment
        for i in stride(from: Int(0.6 * length / step), through: 1, by: -1) { ext.append(pts[0] + back * (Double(i) * step)) }
        pts = ext + Array(pts[0..<n])
        trail = pts
        for i in offsets.indices { offsets[i] = 0 }
        restartWave()
        resample()
    }

    /// Replaces the path (oldest first, head last). Used for squeezing coils.
    public mutating func setTrail(_ t: [Vec2]) {
        trail = t
        resample()
    }

    public mutating func markTrail() { newPoints = 0 }

    /// Moves everything rigidly (desktop switches, displays changing).
    public mutating func translate(by d: Vec2) {
        trail = trail.map { $0 + d }
        resample()
    }

    public mutating func resize(_ L: Double) {
        guard abs(L - length) > 0.5 else { return }
        let k = L / length
        let h = pathHead
        trail = trail.map { h + ($0 - h) * k }
        length = L
        resample()
    }

    /// Recomputes the points (call after changing `offsets`).
    public mutating func resample() {
        pathPoints = sample()
        points = applyOffsets(pathPoints)
    }

    private mutating func trim() {
        // Keep 1.6 body lengths of path.
        var acc = 0.0
        var i = trail.count - 1
        while i > 0 && acc < 1.6 * length {
            acc += trail[i].distance(to: trail[i - 1])
            i -= 1
        }
        if i > 0 { trail.removeFirst(i) }
    }

    /// Points at equal arc lengths from the head back along the trail.
    private func sample() -> [Vec2] {
        var out: [Vec2] = []
        out.reserveCapacity(count)
        let seg = segment
        var i = trail.count - 1
        var p = trail[i]
        out.append(p)
        var need = seg
        while out.count < count {
            if i == 0 {
                // Ran out of path: carry on straight.
                let dir = out.count > 1 ? (out[out.count - 1] - out[out.count - 2]).normalized() : Vec2(-1, 0)
                out.append(out[out.count - 1] + dir * seg)
                continue
            }
            let q = trail[i - 1]
            let d = p.distance(to: q)
            if d >= need {
                p = Vec2.lerp(p, q, need / d)
                out.append(p)
                need = seg
            } else {
                need -= d
                p = q
                i -= 1
            }
        }
        return out
    }

    /// Bends the joints headward of the anchor by `offsets`, keeping segment lengths.
    private func applyOffsets(_ base: [Vec2]) -> [Vec2] {
        let a = min(max(anchor, 1), count - 1)
        guard offsets[0...a].contains(where: { abs($0) > 1e-5 }) else { return base }
        var out = base
        var turn = 0.0
        for k in stride(from: a - 1, through: 0, by: -1) {
            // Segment k runs from point k+1 to point k; joint k+1 bends it.
            turn += offsets[k + 1]
            let v = base[k] - base[k + 1]
            out[k] = out[k + 1] + v.rotated(by: turn)
        }
        return out
    }

    // MARK: Shape queries

    /// Unit direction toward the head at point i.
    public func forward(at i: Int) -> Vec2 {
        let i = min(max(i, 0), count - 1)
        if i == 0 { return (points[0] - points[1]).normalized() }
        if i == count - 1 { return (points[i - 1] - points[i]).normalized() }
        return (points[i - 1] - points[i + 1]).normalized()
    }

    /// Relative bend at each joint of the path, headward positive = left.
    public func pathTurns() -> [Double] {
        var t = Array(repeating: 0.0, count: count)
        for j in 1..<(count - 1) {
            let a = pathPoints[j - 1] - pathPoints[j], b = pathPoints[j] - pathPoints[j + 1]
            t[j] = b.signedAngle(to: a)
        }
        return t
    }
}

// MARK: Coils

extension SnakeBody {
    /// Scales the coiled part of the path around `centre` by `factor` (radially),
    /// leaving points further than `radius` alone and blending in between.
    /// The newest `exclude` trail points stay put. Arc length is not kept: the
    /// body slides along its path as the coils tighten or loosen, as a real
    /// constrictor's does.
    public mutating func scaleCoil(around centre: Vec2, by factor: Double, radius: Double, exclude: Int = 0) {
        guard abs(factor - 1) > 1e-6 else { return }
        let end = max(0, trail.count - exclude)
        for i in 0..<end {
            let v = trail[i] - centre
            let r = v.length
            let w = 1 - GMath.smoothstep(radius, radius * 1.45, r)
            guard w > 0 else { continue }
            trail[i] = centre + v * (1 + (factor - 1) * w)
        }
        resample()
    }
}

/// Head steering helpers (curvature in 1/points).
public enum SnakeSteer {
    /// Turns the mean heading toward `direction`, at most `maxCurvature`.
    public static func toward(_ direction: Double, from heading: Double, gain: Double, maxCurvature: Double) -> Double {
        GMath.clamp(GMath.wrapAngle(direction - heading) * gain, -maxCurvature, maxCurvature)
    }

    /// Direction that follows a spiral around `centre` (`sign` +1 counter-clockwise)
    /// at the wanted `radius`.
    public static func spiralDirection(at p: Vec2, centre: Vec2, radius: Double, sign: Double, stiffness: Double) -> Double {
        let v = p - centre
        let r = max(v.length, 1e-3)
        let tangent = v.perpendicular.normalized() * sign
        // Too far out: lean inward; too close: lean out.
        let lean = atan((r - radius) * stiffness)
        return tangent.angle + sign * GMath.clamp(lean, -1.1, 1.1)
    }
}
