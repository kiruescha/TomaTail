import XCTest
@testable import GeckoCore

final class WebTests: XCTestCase {
    let L = 50.0
    let corner = Vec2(0, 1000)  // a top-left screen corner
    let inward = Vec2(1, -1)
    var R: Double { 5.6 * L }

    func makeWeb(base: WebBase? = nil, origin: Vec2? = nil, seed: UInt64 = 3) -> WebSimulation {
        var rng = SeededRandom(seed: seed)
        let layout = WebLayout.corner(inward: inward, radius: R, rng: &rng)
        return WebSimulation(layout: layout, base: base ?? WebBase(.screen(corner: corner), inward: inward),
                             origin: origin ?? corner, scale: L)
    }

    /// Lays every strand and lets the finished web settle.
    func finishedWeb(base: WebBase? = nil, origin: Vec2? = nil, scene: DesktopScene? = nil) -> WebSimulation {
        let web = makeWeb(base: base, origin: origin)
        for s in web.strands.indices { web.lay(s) }
        web.release()
        for _ in 0..<120 { web.step(dt: 1.0 / 60, scene: scene) }
        return web
    }

    /// A point in the web, by fractions of the radius along the two walls.
    func at(_ u: Double, _ v: Double) -> Vec2 { corner + Vec2(u * R, -v * R) }

    func strain(_ web: WebSimulation, _ s: Int) -> Double {
        let st = web.strands[s]
        return (web.particles[st.a].position.distance(to: web.particles[st.b].position) - st.rest) / st.rest
    }

    func testLayoutLikeTheReference() {
        let web = makeWeb()
        let layout = web.layout
        XCTAssertTrue((150...260).contains(web.particles.count), "\(web.particles.count) particles")
        XCTAssertTrue((250...360).contains(web.strands.count), "\(web.strands.count) strands")
        // The hub is the corner itself.
        XCTAssertEqual(web.particles[web.hub].design, .zero)
        XCTAssertTrue(web.particles[web.hub].isAnchor)
        // Every spoke and edge thread starts at the corner.
        for nodes in layout.spokeNodes {
            XCTAssertNotNil(web.strand(between: web.hub, nodes[0]))
        }
        // The edge threads lie along the walls and reach furthest.
        let lengths = layout.spokeNodes.map { web.particles[$0.last!].design.length }
        XCTAssertEqual(lengths.firstIndex(of: lengths.max()!), 0)
        XCTAssertTrue(lengths.dropFirst().dropLast().allSatisfy { $0 < lengths[0] && $0 < lengths.last! })
        for i in layout.spokeNodes[0] { XCTAssertLessThan(abs(web.particles[i].design.y), 1.5) }
        for i in layout.spokeNodes.last! { XCTAssertLessThan(abs(web.particles[i].design.x), 1.5) }
        // Scallops bow in toward the corner.
        for (k, row) in layout.rows.enumerated() {
            for (g, mid) in row.enumerated() {
                let a = web.particles[layout.spokeNodes[g][k]].design, b = web.particles[layout.spokeNodes[g + 1][k]].design
                XCTAssertLessThan(web.particles[mid].design.length, ((a + b) / 2).length)
            }
        }
        // Rows stop short of the spoke tips.
        let outer = layout.spokeNodes.map { web.particles[$0[$0.count - 2]].design.length }
        for (j, o) in outer.enumerated() { XCTAssertLessThan(o, lengths[j] - 0.03 * R) }
        // Everything is inside the corner.
        for p in web.particles {
            XCTAssertGreaterThanOrEqual(p.design.x, -1e-6)
            XCTAssertLessThanOrEqual(p.design.y, 1e-6)
        }
    }

    func testFinishedWebHasEverySegment() {
        let web = finishedWeb()
        let layout = web.layout
        for (k, row) in layout.rows.enumerated() {
            for (g, mid) in row.enumerated() {
                for end in [layout.spokeNodes[g][k], layout.spokeNodes[g + 1][k]] {
                    let s = web.strand(between: mid, end)
                    XCTAssertNotNil(s, "row \(k) gap \(g)")
                    XCTAssertTrue(s.map { web.strands[$0].isIntact } ?? false, "row \(k) gap \(g) missing")
                }
            }
        }
        // And the drawing has them all: every chain is drawn whole.
        XCTAssertEqual(web.visibleChains().count, layout.chains.count)
        XCTAssertTrue(web.isComplete)
    }

    func testRestWebIsStill() {
        let web = finishedWeb()
        XCTAssertTrue(web.isAsleep, "a web left alone goes to sleep")
        XCTAssertEqual(web.maxSpeed, 0)
        // Pixel-still: exactly on its built shape.
        for p in web.particles where p.alive { XCTAssertLessThan(p.position.distance(to: corner + p.design), 1e-9) }
        let v = web.version
        for _ in 0..<120 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertEqual(web.version, v, "nothing to redraw")
        for s in web.strands.indices { XCTAssertLessThan(abs(strain(web, s)), 0.01) }
        XCTAssertEqual(web.totalBreaks, 0)
    }

    func testRippleSettlesWithoutBuzzing() {
        let web = finishedWeb()
        // A slow poke through the middle of the web.
        var last = at(0.55, 0.05)
        for i in 1...12 {
            let p = Vec2.lerp(at(0.55, 0.05), at(0.45, 0.4), Double(i) / 12)
            web.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: last, to: p, dt: 1.0 / 60))
            last = p
        }
        XCTAssertEqual(web.totalBreaks, 0)
        XCTAssertGreaterThan(web.kineticEnergy, 0)
        // It springs back once and dies away: after a quarter of a second the
        // motion never comes back above a quarter of its peak (no ping-pong).
        var peak = web.kineticEnergy, late = 0.0
        var series: [Int] = []
        var t = 0.0
        while t < 1.0 {
            web.step(dt: 1.0 / 60, scene: nil)
            t += 1.0 / 60
            series.append(Int(web.kineticEnergy))
            if t < 0.25 { peak = max(peak, web.kineticEnergy) } else { late = max(late, web.kineticEnergy) }
        }
        XCTAssertLessThan(late, 0.25 * peak, "\(series)")
        XCTAssertLessThan(web.maxSpeed, 1.0, "settled within a second")
        for _ in 0..<60 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertTrue(web.isAsleep)
    }

    func testFastCursorCutsSlowCursorDoesNot() {
        let fast = finishedWeb()
        let a = at(0.65, 0.12), b = at(0.12, 0.65)
        fast.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: a, to: b, dt: 1.0 / 60))
        XCTAssertGreaterThan(fast.lastBreaks.count, 3)
        XCTAssertTrue(fast.lastBreaks.allSatisfy { $0.cause == .cut })

        let slow = finishedWeb()
        let steps = Int(a.distance(to: b) / (3 * L) * 60)
        var last = a
        var moved = 0.0
        let before = slow.particles.map(\.position)
        for i in 1...steps {
            let p = Vec2.lerp(a, b, Double(i) / Double(steps))
            slow.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: last, to: p, dt: 1.0 / 60))
            last = p
            moved = max(moved, zip(before, slow.particles.map(\.position)).map { $0.distance(to: $1) }.max() ?? 0)
        }
        XCTAssertEqual(slow.totalBreaks, 0)
        XCTAssertGreaterThan(moved, 2, "the web gave way a little")
    }

    func testBrokenEndsHangAndNothingExplodes() {
        let web = finishedWeb()
        var rng = SeededRandom(seed: 9)
        for frame in 0..<(60 * 40) {
            var sweep: CursorSweep?
            if frame % 30 == 0 {
                let a = at(rng.range(-0.1, 1), rng.range(-0.1, 1)), b = at(rng.range(-0.1, 1), rng.range(-0.1, 1))
                sweep = CursorSweep(from: a, to: b, dt: 1.0 / 60)
            }
            if frame % 300 == 299 { for s in web.toDo { web.lay(s) } }
            web.step(dt: 1.0 / 60, scene: nil, cursor: sweep)
            for p in web.particles where p.alive {
                XCTAssertTrue(p.position.x.isFinite && p.position.y.isFinite)
                // (Loose pieces fall as they fade; everything else stays near the web.)
                if !p.loose { XCTAssertLessThan(p.position.distance(to: corner), 2 * R, "nothing flies off") }
                XCTAssertLessThan(p.velocity.length, 60 * L, "no explosions")
            }
        }
        XCTAssertGreaterThan(web.totalBreaks, 10)
    }

    func testBuildOrder() {
        let web = makeWeb()
        let kinds = web.strands.map(\.kind)
        XCTAssertEqual(kinds, kinds.sorted(), "edge threads, then spokes, then capture rows")
        XCTAssertEqual(kinds.first, .frame)
        // Spokes are laid from the corner outward.
        let radials = web.strands.filter { $0.kind == .radial }
        XCTAssertTrue(radials.filter { $0.a == web.hub || $0.b == web.hub }.allSatisfy { $0.a == web.hub })
        // Every strand starts from silk already laid (or a wall anchor).
        var built: Set<Int> = []
        for (i, s) in web.strands.enumerated() {
            XCTAssertTrue(built.contains(s.a) || web.particles[s.a].isAnchor, "strand \(i) starts from nothing")
            built.insert(s.a); built.insert(s.b)
        }
        // Capture rows from the outside in.
        let spiral = web.strands.filter { $0.kind == .spiral }
        XCTAssertGreaterThan(web.particles[spiral.first!.a].design.length, web.particles[spiral.last!.b].design.length)
    }

    func testStrainBreaksWhenWindowIsYanked() {
        let frame = Rect(x: 100, y: 100, width: 1200, height: 900)
        let base = WebBase(.window(7), inward: inward)
        let origin = WebBase.corner(of: frame, inward: inward)
        func scene(_ f: Rect) -> DesktopScene { DesktopScene(windows: [SceneWindow(id: 7, frame: f)]) }
        // A steady drag at 400 pt/s: the web trails a little and comes along.
        let calm = finishedWeb(base: base, origin: origin, scene: scene(frame))
        var f = frame
        for _ in 0..<90 {
            f.origin.x += 400.0 / 60
            calm.step(dt: 1.0 / 60, scene: scene(f))
        }
        for _ in 0..<30 { calm.step(dt: 1.0 / 60, scene: scene(f)) }
        XCTAssertEqual(calm.totalBreaks, 0)
        let mid = calm.layout.rows[5][4]
        XCTAssertLessThan(calm.particles[mid].position.distance(to: WebBase.corner(of: f, inward: inward) + calm.particles[mid].design), 2)
        // A yank (500 pt in two frames): strands snap.
        let yanked = finishedWeb(base: base, origin: origin, scene: scene(frame))
        var g = frame
        for i in 0..<20 {
            g.origin.x += i < 2 ? 250 : 0
            yanked.step(dt: 1.0 / 60, scene: scene(g))
        }
        XCTAssertGreaterThan(yanked.totalBreaks, 0)
    }

    func testUnpinnedAnchorsCollapseTheWeb() {
        let frame = Rect(x: 100, y: 100, width: 1200, height: 900)
        let base = WebBase(.window(7), inward: inward)
        let scene = DesktopScene(windows: [SceneWindow(id: 7, frame: frame)])
        let web = finishedWeb(base: base, origin: WebBase.corner(of: frame, inward: inward), scene: scene)
        let mid = web.layout.rows[5][4]
        let before = web.particles[mid].position
        for _ in 0..<20 { web.step(dt: 1.0 / 60, scene: .empty) }
        XCTAssertFalse(web.isUnpinned, "a short absence is tolerated (a desktop switch)")
        for _ in 0..<90 { web.step(dt: 1.0 / 60, scene: .empty) }
        XCTAssertTrue(web.isUnpinned)
        XCTAssertLessThan(web.particles[mid].position.y, before.y - 5, "the web falls")
        XCTAssertTrue(web.isDestroyed)
        for _ in 0..<240 { web.step(dt: 1.0 / 60, scene: .empty) }
        XCTAssertTrue(web.particles.allSatisfy { !$0.alive }, "and fades away")
        XCTAssertNil(web.bounds)
    }

    func testScreenWebStaysWhenWindowsComeAndGo() {
        let web = finishedWeb()
        let w = SceneWindow(id: 9, frame: Rect(x: 600, y: 200, width: 400, height: 300))
        for i in 0..<120 { web.step(dt: 1.0 / 60, scene: i % 40 < 20 ? DesktopScene(windows: [w]) : .empty) }
        XCTAssertFalse(web.isUnpinned)
        XCTAssertEqual(web.totalBreaks, 0)
    }

    func testCutPieceFallsAndFades() {
        let web = finishedWeb()
        let lonely = web.layout.rows[6][3]
        for s in web.neighbours[lonely] { web.cut(s) }
        web.step(dt: 1.0 / 60, scene: nil)
        XCTAssertTrue(web.particles[lonely].loose)
        for _ in 0..<150 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertFalse(web.particles[lonely].alive)
        XCTAssertFalse(web.isDestroyed)
    }

    func testPathfindingFollowsIntactStrands() {
        let web = finishedWeb()
        let tip = web.layout.spokeNodes[4].last!
        let path = web.path(from: tip, to: web.hub)!
        XCTAssertEqual(path.first, tip)
        XCTAssertEqual(path.last, web.hub)
        for (u, v) in zip(path, path.dropFirst()) {
            XCTAssertTrue(web.neighbours[u].contains { web.isWalkable($0) && web.other($0, from: u) == v })
        }
        let direct = web.particles[tip].position.distance(to: web.particles[web.hub].position)
        let walked = zip(path, path.dropFirst()).reduce(0.0) { $0 + web.particles[$1.0].position.distance(to: web.particles[$1.1].position) }
        XCTAssertLessThan(walked, direct * 1.1, "straight down the spoke")
        let target = path[path.count / 2]
        for s in web.neighbours[target] { web.cut(s) }
        XCTAssertNil(web.path(from: web.hub, to: target))
    }

    func testRepairRestoresBrokenStrands() {
        let web = finishedWeb()
        web.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: at(0.7, 0.1), to: at(0.1, 0.7), dt: 1.0 / 60))
        for _ in 0..<200 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertFalse(web.toDo.isEmpty)
        for s in web.toDo { web.lay(s) }
        for _ in 0..<300 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertTrue(web.isComplete)
        XCTAssertTrue(web.particles.allSatisfy(\.alive))
        for p in web.particles { XCTAssertLessThan(p.position.distance(to: corner + p.design), 0.5, "back in shape") }
    }

    func testSegmentIntersection() {
        XCTAssertTrue(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 10), Vec2(0, 10), Vec2(10, 0)))
        XCTAssertFalse(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(4, 4), Vec2(0, 10), Vec2(10, 0)))
        XCTAssertFalse(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 0), Vec2(0, 1), Vec2(10, 1)))
        XCTAssertTrue(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 0), Vec2(5, 0), Vec2(15, 0)))
    }
}
