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

    /// A corner web: a quarter of an orb fanned out from the corner. The hub
    /// sits a little way out from the corner on the diagonal, tied to both
    /// walls and the corner itself; the spokes fan across the quadrant; a
    /// frame thread runs across the open side from wall to wall; and the
    /// capture threads are arcs centred on the corner, each running from one
    /// wall to the other.
    ///
    /// - Parameters:
    ///   - inward: (±1, ±1), which side of each wall the web is on.
    ///   - radius: distance from the corner to the frame thread.
    ///   - hubInset: distance of the hub from each wall (default 0.28 × radius).
    ///   - spokes: spokes across the quadrant; `arcs`: capture arcs.
    public static func corner(inward: Vec2, radius R: Double, hubInset: Double? = nil, spokes N: Int = 8, arcs K: Int = 9,
                              rng: inout SeededRandom) -> WebLayout {
        let sx = inward.x >= 0 ? 1.0 : -1.0, sy = inward.y >= 0 ? 1.0 : -1.0
        let inset = hubInset ?? 0.28 * R
        let hub = Vec2(sx * inset, sy * inset)
        // Direction at angle phi (0 = along the first wall, the x axis; pi/2 = along the second).
        func dir(_ phi: Double) -> Vec2 { Vec2(sx * cos(phi), sy * sin(phi)) }
        let spacing = (Double.pi / 2) / Double(N)
        let phis = (0..<N).map { (Double($0) + 0.5) * spacing + rng.range(-0.18, 0.18) * spacing }
        let ends = phis.map { dir($0) * (R * rng.range(0.95, 1.05)) }
        // Arc radii, from just outside the hub to just inside the frame.
        let r0 = inset * 1.414 + 0.1 * R, r1 = 0.88 * R
        let radii = (0..<K).map { r0 + (r1 - r0) * Double($0) / Double(K - 1) }

        // Particles: hub; each spoke's arc crossings and its end; the wall
        // anchors of every arc (and of the frame) on both walls; the hub's ties.
        func idx(_ j: Int, _ k: Int) -> Int { 1 + j * (K + 1) + k }
        func end(_ j: Int) -> Int { 1 + j * (K + 1) + K }
        let wallBase = 1 + N * (K + 1)
        func wall(_ w: Int, _ k: Int) -> Int { wallBase + w * (K + 1) + k }  // k == K: the frame's anchor
        var design = [hub], isAnchor = [false]
        for j in 0..<N {
            for k in 0..<K { design.append(dir(phis[j]) * radii[k]); isAnchor.append(false) }
            design.append(ends[j]); isAnchor.append(false)
        }
        for w in 0..<2 {
            for k in 0...K {
                let r = k < K ? radii[k] : R
                design.append(w == 0 ? Vec2(sx * r, 0) : Vec2(0, sy * r)); isAnchor.append(true)
            }
        }
        let ties = design.count
        design += [Vec2(0, hub.y), Vec2(hub.x, 0), Vec2(0, 0)]
        isAnchor += [true, true, true]

        var strands: [Strand] = []
        // 1. Frame: from one wall, across the spoke ends, to the other wall.
        var chain = [wall(0, K)] + (0..<N).map(end) + [wall(1, K)]
        for i in 0..<(chain.count - 1) { strands.append(.init(a: chain[i], b: chain[i + 1], kind: .frame)) }
        // 2. The first spoke comes in from the middle of the frame to the hub;
        //    then the hub is tied to the walls and the corner; then the other
        //    spokes go out from the hub, alternating sides.
        let first = N / 2
        strands.append(.init(a: end(first), b: idx(first, K - 1), kind: .radial))
        for k in stride(from: K - 1, to: 0, by: -1) { strands.append(.init(a: idx(first, k), b: idx(first, k - 1), kind: .radial)) }
        strands.append(.init(a: idx(first, 0), b: 0, kind: .radial))
        for t in 0..<3 { strands.append(.init(a: 0, b: ties + t, kind: .radial)) }
        var order: [Int] = []
        for step in 1..<(2 * N) {
            let j = step % 2 == 1 ? first + (step + 1) / 2 : first - step / 2
            if (0..<N).contains(j), !order.contains(j) { order.append(j) }
        }
        for j in order {
            strands.append(.init(a: 0, b: idx(j, 0), kind: .radial))
            for k in 1..<K { strands.append(.init(a: idx(j, k - 1), b: idx(j, k), kind: .radial)) }
            strands.append(.init(a: idx(j, K - 1), b: end(j), kind: .radial))
        }
        // 3. Capture arcs from the outside in, back and forth, wall to wall.
        for (n, k) in (0..<K).reversed().enumerated() {
            chain = [wall(0, k)] + (0..<N).map { idx($0, k) } + [wall(1, k)]
            if n % 2 == 1 { chain.reverse() }
            for i in 0..<(chain.count - 1) { strands.append(.init(a: chain[i], b: chain[i + 1], kind: .spiral)) }
        }
        return WebLayout(design: design, isAnchor: isAnchor, strands: strands, hub: 0, spokes: N, turns: K)
    }
}
