import XCTest
@testable import GeckoCore

final class WebTests: XCTestCase {
    let L = 50.0
    let corner = Vec2(0, 1000)  // a top-left screen corner
    let inward = Vec2(1, -1)

    func makeWeb(base: WebBase? = nil, origin: Vec2? = nil, seed: UInt64 = 3) -> WebSimulation {
        var rng = SeededRandom(seed: seed)
        let layout = WebLayout.corner(inward: inward, radius: 4.2 * L, rng: &rng)
        return WebSimulation(layout: layout, base: base ?? WebBase(.screen(corner: corner), inward: inward),
                             origin: origin ?? corner, scale: L)
    }

    /// Lays every strand and lets the finished web settle.
    func finishedWeb(base: WebBase? = nil, origin: Vec2? = nil, scene: DesktopScene? = nil) -> WebSimulation {
        let web = makeWeb(base: base, origin: origin)
        for s in web.strands.indices { web.lay(s) }
        web.release()
        for _ in 0..<180 { web.step(dt: 1.0 / 60, scene: scene) }
        return web
    }

    func strain(_ web: WebSimulation, _ s: Int) -> Double {
        let st = web.strands[s]
        return (web.particles[st.a].position.distance(to: web.particles[st.b].position) - st.rest) / st.rest
    }

    func testLayoutSize() {
        let web = makeWeb()
        XCTAssertTrue((130...170).contains(web.particles.count), "\(web.particles.count) particles")
        XCTAssertTrue((250...320).contains(web.strands.count), "\(web.strands.count) strands")
        // Anchors sit on the two walls and everything is inside the corner.
        for p in web.particles {
            XCTAssertGreaterThanOrEqual(p.design.x, -1e-6)
            XCTAssertLessThanOrEqual(p.design.y, 1e-6)
            if p.isAnchor { XCTAssertTrue(abs(p.design.x) < 1e-6 || abs(p.design.y) < 1e-6) }
        }
    }

    func testVerletKeepsRestLengths() {
        // A simple chain between two pins: after relaxation every link is near its rest length.
        let web = finishedWeb()
        for _ in 0..<600 { web.step(dt: 1.0 / 60, scene: nil) }
        var worst = 0.0
        for s in web.strands.indices where web.strands[s].isIntact { worst = max(worst, abs(strain(web, s))) }
        XCTAssertLessThan(worst, 0.05, "worst strain \(worst)")
        XCTAssertEqual(web.totalBreaks, 0)
        XCTAssertTrue(web.isAsleep, "a still web goes to sleep (moved \(web.lastMaxMove))")
        // Gravity only sags it a little.
        let hub = web.particles[web.hub]
        XCTAssertLessThan(hub.position.distance(to: corner + hub.design), 0.15 * L)
    }

    func testBuildOrderIsAnchorsThenSpokesThenSpiral() {
        let web = makeWeb()
        let kinds = web.strands.map(\.kind)
        XCTAssertEqual(kinds, kinds.sorted(), "frame, then radials, then spiral")
        XCTAssertEqual(kinds.first, .frame)
        XCTAssertTrue(kinds.contains(.radial) && kinds.contains(.spiral))
        // The frame starts at a wall anchor.
        XCTAssertTrue(web.particles[web.strands[0].a].isAnchor)
        // The first radial comes in from the frame; the hub is reached right after.
        let radials = web.strands.filter { $0.kind == .radial }
        let firstHub = radials.firstIndex { $0.b == web.hub || $0.a == web.hub }!
        XCTAssertEqual(radials[firstHub].b, web.hub)
        XCTAssertTrue(radials[(firstHub + 1)...].allSatisfy { $0.a == web.hub || $0.b != web.hub })
        // Every strand only joins particles that are already part of the web
        // (or a wall anchor): a spider can lay them one after another.
        var built: Set<Int> = []
        for (i, s) in web.strands.enumerated() {
            let ok = i == 0 || built.contains(s.a) || web.particles[s.a].isAnchor
            XCTAssertTrue(ok, "strand \(i) starts from nothing")
            built.insert(s.a); built.insert(s.b)
        }
        // The spiral is laid from the outside in.
        let spiral = web.strands.filter { $0.kind == .spiral }
        let d0 = web.particles[spiral.first!.a].design.distance(to: web.particles[web.hub].design)
        let d1 = web.particles[spiral.last!.b].design.distance(to: web.particles[web.hub].design)
        XCTAssertGreaterThan(d0, d1)
    }

    func testFastCursorCutsSlowCursorDoesNot() {
        let fast = finishedWeb()
        let hub = fast.particles[fast.hub].position
        let a = hub + Vec2(-2.5 * L, 0.3 * L), b = hub + Vec2(2.5 * L, -0.3 * L)
        // 5 L in one frame: 300 L/s.
        fast.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: a, to: b, dt: 1.0 / 60))
        XCTAssertGreaterThan(fast.lastBreaks.count, 3)
        XCTAssertTrue(fast.lastBreaks.allSatisfy { $0.cause == .cut })

        // The same path at 3 L/s: the web stretches but nothing snaps.
        let slow = finishedWeb()
        let steps = Int(5.0 / 3.0 * 60)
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
        XCTAssertGreaterThan(moved, 3, "the web was pushed and stretched")
    }

    func testStrainBreaksWhenWindowIsYanked() {
        let frame = Rect(x: 100, y: 100, width: 900, height: 700)
        let base = WebBase(.window(7), inward: inward)
        let origin = WebBase.corner(of: frame, inward: inward)
        func scene(_ f: Rect) -> DesktopScene { DesktopScene(windows: [SceneWindow(id: 7, frame: f)]) }

        // A steady drag at 400 pt/s: the web follows with a wobble.
        let calm = finishedWeb(base: base, origin: origin, scene: scene(frame))
        var f = frame
        for _ in 0..<90 {
            f.origin.x += 400.0 / 60
            calm.step(dt: 1.0 / 60, scene: scene(f))
        }
        XCTAssertEqual(calm.totalBreaks, 0)
        let hub = calm.particles[calm.hub]
        XCTAssertLessThan(hub.position.distance(to: WebBase.corner(of: f, inward: inward) + hub.design), 0.6 * L, "the web came along")

        // A yank (500 pt in two frames, then back): strands snap.
        let yanked = finishedWeb(base: base, origin: origin, scene: scene(frame))
        var g = frame
        for i in 0..<20 {
            g.origin.x += i < 2 ? 250 : (i < 4 ? -250 : 0)
            yanked.step(dt: 1.0 / 60, scene: scene(g))
        }
        XCTAssertGreaterThan(yanked.totalBreaks, 0)
    }

    func testUnpinnedAnchorsCollapseTheWeb() {
        let frame = Rect(x: 100, y: 100, width: 900, height: 700)
        let base = WebBase(.window(7), inward: inward)
        let scene = DesktopScene(windows: [SceneWindow(id: 7, frame: frame)])
        let web = finishedWeb(base: base, origin: WebBase.corner(of: frame, inward: inward), scene: scene)
        let hubBefore = web.particles[web.hub].position
        // The window closes. A short absence is tolerated (a desktop switch).
        for _ in 0..<20 { web.step(dt: 1.0 / 60, scene: .empty) }
        XCTAssertFalse(web.isUnpinned)
        for _ in 0..<90 { web.step(dt: 1.0 / 60, scene: .empty) }
        XCTAssertTrue(web.isUnpinned)
        XCTAssertTrue(web.particles.allSatisfy { !$0.pinned })
        XCTAssertLessThan(web.particles[web.hub].position.y, hubBefore.y - 5, "the web falls")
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
        // Cut every strand around one spiral particle: it is left alone and fades.
        let lonely = web.strands[web.strands.count - 40].a
        for s in web.neighbours[lonely] { web.cut(s) }
        XCTAssertTrue(web.particles[lonely].loose)
        for _ in 0..<150 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertFalse(web.particles[lonely].alive)
        XCTAssertFalse(web.isDestroyed)
    }

    func testPathfindingFollowsIntactStrands() {
        let web = finishedWeb()
        let anchor = web.particles.indices.first { web.particles[$0].isAnchor && web.neighbours[$0].contains(where: web.isWalkable) }!
        let path = web.path(from: anchor, to: web.hub)!
        XCTAssertEqual(path.first, anchor)
        XCTAssertEqual(path.last, web.hub)
        for (u, v) in zip(path, path.dropFirst()) {
            XCTAssertTrue(web.neighbours[u].contains { web.isWalkable($0) && web.other($0, from: u) == v })
        }
        // A spoke straight to the hub is shorter than going round the spiral.
        let direct = web.particles[anchor].position.distance(to: web.particles[web.hub].position)
        let walked = zip(path, path.dropFirst()).reduce(0.0) { $0 + web.particles[$1.0].position.distance(to: web.particles[$1.1].position) }
        XCTAssertLessThan(walked, direct * 1.3)
        // Cut off a particle: no path.
        let target = path[path.count / 2]
        for s in web.neighbours[target] { web.cut(s) }
        XCTAssertNil(web.path(from: web.hub, to: target))
        XCTAssertNotNil(web.nearestNode(to: web.particles[web.hub].position))
    }

    func testRepairRestoresBrokenStrands() {
        let web = finishedWeb()
        let hub = web.particles[web.hub].position
        web.step(dt: 1.0 / 60, scene: nil, cursor: CursorSweep(from: hub + Vec2(-3 * L, 0.2 * L), to: hub + Vec2(3 * L, -0.2 * L), dt: 1.0 / 60))
        for _ in 0..<200 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertFalse(web.toDo.isEmpty)
        for s in web.toDo { web.lay(s) }
        for _ in 0..<300 { web.step(dt: 1.0 / 60, scene: nil) }
        XCTAssertTrue(web.isComplete)
        XCTAssertTrue(web.particles.allSatisfy(\.alive))
    }

    func testSegmentIntersection() {
        XCTAssertTrue(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 10), Vec2(0, 10), Vec2(10, 0)))
        XCTAssertFalse(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(4, 4), Vec2(0, 10), Vec2(10, 0)))
        XCTAssertFalse(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 0), Vec2(0, 1), Vec2(10, 1)))
        XCTAssertTrue(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(10, 0), Vec2(5, 0), Vec2(15, 0)))
    }
}
