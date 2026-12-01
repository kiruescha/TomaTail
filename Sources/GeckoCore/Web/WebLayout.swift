import Foundation

/// What a strand is for. Also the order a spider builds them in.
public enum StrandKind: Int, Sendable, Comparable {
    /// The two edge threads, along the walls from the corner.
    case frame
    /// Spokes fanning out from the corner.
    case radial
    /// Capture threads: scalloped rows between neighbouring spokes, laid from the outside in.
    case spiral

    public static func < (a: StrandKind, b: StrandKind) -> Bool { a.rawValue < b.rawValue }
}

/// The plan of a corner web, before any physics: where every particle goes
/// (relative to the corner) and which strands join them, in the order a
/// spider lays them.
///
/// The classic corner web: the hub is the corner itself. Spokes fan out
/// across the quadrant; the two outermost lie along the walls and reach
/// furthest, the inner ones are a little shorter and ragged. Capture rows at
/// growing distances cross the spokes; each piece between two spokes is its
/// own scallop, bowing in toward the corner (a midpoint particle carries the
/// sag). The outermost row stops short of the spoke tips.
///
/// Coordinates: the corner is the origin, its walls are the lines x = 0 and
/// y = 0, and the web lies on the side given by `inward` (top-left screen
/// corner: (+1, -1)).
public struct WebLayout: Sendable {
    public struct Strand: Sendable, Equatable {
        /// Laid from `a` to `b`.
        public var a: Int
        public var b: Int
        public var kind: StrandKind
    }

    /// Particle positions relative to the corner.
    public var design: [Vec2]
    /// Particles fixed to a wall (the corner and the edge threads).
    public var isAnchor: [Bool]
    /// In build order: edge threads, spokes (corner outward), capture rows (outside in).
    public var strands: [Strand]
    /// The corner particle every spoke starts from.
    public var hub: Int
    public var spokes: Int
    public var turns: Int
    /// Particle chains drawn as one smooth curve each: every spoke and edge
    /// thread (corner to tip), and every capture scallop (node, sag, node).
    public var chains: [[Int]]
    /// spokeNodes[j][k]: where row k crosses spoke j (spoke 0 and the last are the edge threads).
    public var spokeNodes: [[Int]]
    /// Capture rows: the sag particle of each gap, rows[k][gap].
    public var rows: [[Int]]

    /// - Parameters:
    ///   - inward: (±1, ±1), which side of each wall the web is on.
    ///   - radius: the length of the longer edge thread.
    ///   - edgeInset: how far the edge threads sit from the walls (points), so they show.
    public static func corner(inward: Vec2, radius R: Double, spokes inner: Int = 8, rows K: Int = 11,
                              edgeInset: Double = 1.0, rng: inout SeededRandom) -> WebLayout {
        let sx = inward.x >= 0 ? 1.0 : -1.0, sy = inward.y >= 0 ? 1.0 : -1.0
        // Spokes: the two edges plus `inner` fanned between them.
        let n = inner + 2
        var angles: [Double] = []
        var lengths: [Double] = []
        for j in 0..<n {
            if j == 0 { angles.append(0); lengths.append(R * rng.range(0.97, 1.0)) }
            else if j == n - 1 { angles.append(.pi / 2); lengths.append(R * rng.range(0.92, 0.97)) }
            else {
                let step = (Double.pi / 2) / Double(n - 1)
                angles.append(Double(j) * step + rng.range(-0.12, 0.12) * step)
                lengths.append(R * rng.range(0.78, 0.93))
            }
        }
        func point(_ j: Int, _ r: Double) -> Vec2 {
            if j == 0 { return Vec2(sx * r, sy * edgeInset) }
            if j == n - 1 { return Vec2(sx * edgeInset, sy * r) }
            return Vec2(sx * cos(angles[j]), sy * sin(angles[j])) * r
        }
        // Rows: denser near the corner, the last one short of the shortest tip.
        let shortest = lengths.min()!
        let radii = (0..<K).map { k in R * 0.09 + (shortest * 0.9 - R * 0.09) * pow(Double(k) / Double(K - 1), 1.15) }

        var design: [Vec2] = [.zero], isAnchor = [true]
        var spokeNodes: [[Int]] = []
        for j in 0..<n {
            var nodes: [Int] = []
            let wall = j == 0 || j == n - 1
            for k in 0..<K {
                // Slightly uneven rows, as hand-spun ones are.
                let r = radii[k] * (wall ? 1 : rng.range(0.97, 1.03))
                design.append(point(j, r)); isAnchor.append(wall)
                nodes.append(design.count - 1)
            }
            design.append(point(j, lengths[j])); isAnchor.append(wall)  // tip
            nodes.append(design.count - 1)
            spokeNodes.append(nodes)
        }
        var rows: [[Int]] = []
        for k in 0..<K {
            var row: [Int] = []
            for g in 0..<(n - 1) {
                let a = design[spokeNodes[g][k]], b = design[spokeNodes[g + 1][k]]
                let mid = (a + b) / 2
                // The scallop bows in toward the corner by about a fifth of its length.
                let sag = mid.normalized() * (-0.2 * a.distance(to: b))
                design.append(mid + sag); isAnchor.append(false)
                row.append(design.count - 1)
            }
            rows.append(row)
        }

        var strands: [Strand] = []
        var chains: [[Int]] = []
        func spokeChain(_ j: Int) -> [Int] { [0] + spokeNodes[j] }
        // 1. The edge threads, from the corner out along each wall.
        for j in [0, n - 1] {
            let c = spokeChain(j)
            for i in 0..<(c.count - 1) { strands.append(.init(a: c[i], b: c[i + 1], kind: .frame)) }
            chains.append(c)
        }
        // 2. Spokes from the corner outward, middle first, then alternating sides.
        var order: [Int] = []
        let middle = n / 2
        for step in 0..<(2 * n) {
            let j = step % 2 == 0 ? middle + step / 2 : middle - (step + 1) / 2
            if j > 0, j < n - 1, !order.contains(j) { order.append(j) }
        }
        for j in order {
            let c = spokeChain(j)
            for i in 0..<(c.count - 1) { strands.append(.init(a: c[i], b: c[i + 1], kind: .radial)) }
            chains.append(c)
        }
        // 3. Capture rows from the outside in, back and forth, edge to edge.
        for (m, k) in (0..<K).reversed().enumerated() {
            var gaps = Array(0..<(n - 1))
            if m % 2 == 1 { gaps.reverse() }
            for g in gaps {
                let (from, to) = m % 2 == 0 ? (spokeNodes[g][k], spokeNodes[g + 1][k]) : (spokeNodes[g + 1][k], spokeNodes[g][k])
                strands.append(.init(a: from, b: rows[k][g], kind: .spiral))
                strands.append(.init(a: rows[k][g], b: to, kind: .spiral))
                chains.append([spokeNodes[g][k], rows[k][g], spokeNodes[g + 1][k]])
            }
        }
        return WebLayout(design: design, isAnchor: isAnchor, strands: strands, hub: 0, spokes: n, turns: K,
                         chains: chains, spokeNodes: spokeNodes, rows: rows)
    }
}
