import Foundation

/// What a strand is for. Also the order a spider builds them in.
public enum StrandKind: Int, Sendable, Comparable {
    /// Threads along the open side of the web, between wall anchors.
    case frame
    /// Spokes from the hub out to the frame or a wall.
    case radial
    /// The sticky capture spiral, laid from the outside in.
    case spiral

    public static func < (a: StrandKind, b: StrandKind) -> Bool { a.rawValue < b.rawValue }
}

/// The plan of an orb web built into a corner, before any physics: where
/// every particle goes (relative to the corner) and which strands join them,
/// in the order a spider lays them.
///
/// Coordinates: the corner is the origin, its two walls are the lines x = 0
/// and y = 0, and the web lies on the side given by `inward` (for a top-left
/// screen corner, inward is (+1, -1): right and down).
public struct WebLayout: Sendable {
    public struct Strand: Sendable, Equatable {
        /// Laid from `a` to `b`.
        public var a: Int
        public var b: Int
        public var kind: StrandKind
    }

    /// Particle positions relative to the corner.
    public var design: [Vec2]
    /// Particles that sit on a wall and are pinned to it.
    public var isAnchor: [Bool]
    /// In build order: frame, radials (one spoke at a time, hub outward), spiral (outside in).
    public var strands: [Strand]
    public var hub: Int
    /// Spoke count and spiral turns.
    public var spokes: Int
    public var turns: Int

    /// - Parameters:
    ///   - inward: (±1, ±1), which side of each wall the web is on.
    ///   - radius: rough distance from the hub to the open edge of the web.
    public static func corner(inward: Vec2, radius R: Double, spokes N: Int = 16, turns K: Int = 8,
                              rng: inout SeededRandom) -> WebLayout {
        let sx = inward.x >= 0 ? 1.0 : -1.0, sy = inward.y >= 0 ? 1.0 : -1.0
        let hub = Vec2(sx * R * rng.range(0.56, 0.64), sy * R * rng.range(0.56, 0.64))
        let phase = rng.range(0, 2 * .pi)
        var junction: [Vec2] = [], anchored: [Bool] = []
        for j in 0..<N {
            let theta = phase + 2 * .pi * (Double(j) + rng.range(-0.22, 0.22)) / Double(N)
            let d = Vec2.fromAngle(theta)
            // Distance along the spoke to each wall it heads toward.
            var wall = Double.infinity
            if d.x * sx < -1e-6 { wall = min(wall, -hub.x / d.x) }
            if d.y * sy < -1e-6 { wall = min(wall, -hub.y / d.y) }
            let reach = R * rng.range(0.88, 1.04)
            if wall < reach {
                var p = hub + d * wall
                // Exactly on the wall it hit.
                if abs(p.x) < abs(p.y) { p.x = 0 } else { p.y = 0 }
                junction.append(p); anchored.append(true)
            } else {
                junction.append(hub + d * reach); anchored.append(false)
            }
        }

        // Particles: hub, then for each spoke its spiral crossings and its end.
        let f0 = 0.22, f1 = 0.92
        func idx(_ j: Int, _ k: Int) -> Int { 1 + j * (K + 1) + k }
        func end(_ j: Int) -> Int { 1 + j * (K + 1) + K }
        var design = [hub], isAnchor = [false]
        for j in 0..<N {
            for k in 0..<K {
                let f = f0 + (Double(k) + Double(j) / Double(N)) * (f1 - f0) / Double(K)
                design.append(Vec2.lerp(hub, junction[j], f)); isAnchor.append(false)
            }
            design.append(junction[j]); isAnchor.append(anchored[j])
        }

        var strands: [Strand] = []
        // 1. Frame: each run of free spoke ends, from the wall anchor before
        //    it to the wall anchor after it. Two neighbouring anchors need no
        //    thread: the wall is between them.
        var firstRadial: Int?
        if let start = (0..<N).first(where: { anchored[$0] && !anchored[($0 + 1) % N] }) {
            var j = start
            for _ in 0..<N {
                let next = (j + 1) % N
                if !(anchored[j] && anchored[next]) {
                    strands.append(.init(a: end(j), b: end(next), kind: .frame))
                    if anchored[next] { firstRadial = firstRadial ?? next }
                }
                j = next
            }
        }
        // 2. Radials. The first one comes in from the frame to the hub; the
        //    rest go out from the hub, around the web.
        let first = firstRadial ?? 0
        strands.append(.init(a: end(first), b: idx(first, K - 1), kind: .radial))
        for k in stride(from: K - 1, to: 0, by: -1) { strands.append(.init(a: idx(first, k), b: idx(first, k - 1), kind: .radial)) }
        strands.append(.init(a: idx(first, 0), b: 0, kind: .radial))
        // Alternate sides of the web, as real spiders do to keep it balanced.
        var order: [Int] = []
        for step in 1..<N {
            let j = step % 2 == 1 ? (first + (step + 1) / 2) % N : (first - step / 2 + N) % N
            if !order.contains(j), j != first { order.append(j) }
        }
        for j in (0..<N) where !order.contains(j) && j != first { order.append(j) }
        for j in order {
            strands.append(.init(a: 0, b: idx(j, 0), kind: .radial))
            for k in 1..<K { strands.append(.init(a: idx(j, k - 1), b: idx(j, k), kind: .radial)) }
            strands.append(.init(a: idx(j, K - 1), b: end(j), kind: .radial))
        }
        // 3. Capture spiral, from the outermost turn inward.
        var path: [Int] = []
        for k in 0..<K { for j in 0..<N { path.append(idx(j, k)) } }
        path.reverse()
        for i in 0..<(path.count - 1) { strands.append(.init(a: path[i], b: path[i + 1], kind: .spiral)) }

        return WebLayout(design: design, isAnchor: isAnchor, strands: strands, hub: 0, spokes: N, turns: K)
    }
}
