import XCTest
@testable import GeckoCore

/// Phase 4: the species-agnostic scene / surface model.
final class SceneTests: XCTestCase {
    // Front to back: a small window over a big one.
    let small = SceneWindow(id: 2, frame: Rect(x: 300, y: 300, width: 300, height: 200))
    let big = SceneWindow(id: 1, frame: Rect(x: 100, y: 100, width: 800, height: 600))
    var scene: DesktopScene { DesktopScene(windows: [small, big]) }

    func testLayersAndOcclusion() {
        XCTAssertEqual(scene.frontmost(at: Vec2(400, 400)), .window(2))
        XCTAssertEqual(scene.frontmost(at: Vec2(200, 200)), .window(1))
        XCTAssertEqual(scene.frontmost(at: Vec2(50, 50)), .desktop)
        XCTAssertEqual(scene.frontmost(at: Vec2(400, 400), behind: 0), .window(1))
        XCTAssertEqual(scene.frontmost(at: Vec2(200, 200), behind: 1), .desktop)
        XCTAssertEqual(scene.depth(of: .desktop), 2)
        XCTAssertEqual(scene.occluders(of: .window(1)), [small.frame])
        XCTAssertEqual(scene.occluders(of: .desktop).count, 2)
        XCTAssertFalse(scene.isVisible(Vec2(400, 400), on: .window(1)))
        XCTAssertTrue(scene.isVisible(Vec2(200, 200), on: .window(1)))
        XCTAssertTrue(scene.isVisible(Vec2(400, 400), on: .window(2)))
        let world = World(areas: [Rect(x: 0, y: 0, width: 1200, height: 900)])
        let out = scene.nearestVisiblePoint(to: Vec2(320, 400), on: .window(1), margin: 20, maxDistance: 200, inside: world)
        XCTAssertEqual(out, Vec2(280, 400))  // left of the small window, still on the big one
    }

    private func tracker(on scene: DesktopScene, at p: Vec2) -> SurfaceTracker {
        var t = SurfaceTracker()
        _ = t.update(scene: scene, dt: 0.1, anchor: p)
        return t
    }

    func testFirstSceneSeatsOnFrontmost() {
        XCTAssertEqual(tracker(on: scene, at: Vec2(400, 400)).surface, .window(2))
        XCTAssertEqual(tracker(on: scene, at: Vec2(50, 50)).surface, .desktop)
    }

    func testWalkingIntoAWindowClimbsOnUnlessSneaking() {
        var t = tracker(on: scene, at: Vec2(50, 400))
        XCTAssertEqual(t.moved(from: Vec2(95, 400), to: Vec2(105, 400), body: [], sneaking: false), .climbed(onto: .window(1)))
        XCTAssertEqual(t.surface, .window(1))
        var s = tracker(on: scene, at: Vec2(50, 400))
        XCTAssertNil(s.moved(from: Vec2(95, 400), to: Vec2(105, 400), body: [], sneaking: true))
        XCTAssertEqual(s.surface, .desktop)
        XCTAssertEqual(s.occluders.count, 2)  // drawn behind both windows
    }

    func testWalkingOffTheEdgeStepsDownAndKeepsDrawingAboveWhileStraddling() {
        var t = tracker(on: scene, at: Vec2(400, 400))
        XCTAssertEqual(t.moved(from: Vec2(595, 400), to: Vec2(605, 400), body: [Vec2(590, 400)], sneaking: false),
                       .steppedDown(onto: .window(1)))
        XCTAssertEqual(t.drawSurface, .window(2))  // tail still on the small window
        _ = t.moved(from: Vec2(605, 400), to: Vec2(700, 400), body: [Vec2(650, 400)], sneaking: false)
        XCTAssertEqual(t.drawSurface, .window(1))
    }

    func testWindowMovedOverThePetCoversIt() {
        var t = tracker(on: DesktopScene(windows: [big]), at: Vec2(950, 400))
        XCTAssertEqual(t.surface, .desktop)
        var moved = big
        moved.frame.origin.x += 200  // now covers the pet
        _ = t.update(scene: DesktopScene(windows: [moved]), dt: 0.1, anchor: Vec2(950, 400))
        XCTAssertNil(t.moved(from: Vec2(950, 400), to: Vec2(951, 400), body: [], sneaking: false))
        XCTAssertEqual(t.surface, .desktop)
        XCTAssertFalse(t.scene.isVisible(Vec2(951, 400), on: t.surface))
    }

    func testRidingAndDropping() {
        var t = tracker(on: scene, at: Vec2(400, 400))
        var moved = small
        moved.frame.origin += Vec2(30, -10)
        let events = t.update(scene: DesktopScene(windows: [moved, big]), dt: 0.05, anchor: Vec2(400, 400))
        guard case .carried(let d, let speed)? = events.first else { return XCTFail("\(events)") }
        XCTAssertEqual(d, Vec2(30, -10))
        XCTAssertEqual(speed, Vec2(30, -10).length / 0.05, accuracy: 1e-6)
        // Closed: drops onto the big window behind.
        XCTAssertEqual(t.update(scene: DesktopScene(windows: [big]), dt: 0.05, anchor: Vec2(430, 390)), [.dropped(onto: .window(1))])
    }

    func testSpaceSwitchReseatsQuietly() {
        var t = tracker(on: scene, at: Vec2(400, 400))
        let other = DesktopScene(windows: [SceneWindow(id: 7, frame: Rect(x: 0, y: 0, width: 500, height: 500)),
                                           SceneWindow(id: 8, frame: Rect(x: 600, y: 0, width: 300, height: 300))])
        XCTAssertEqual(t.update(scene: other, dt: 0.1, anchor: Vec2(400, 400)), [.reseated(onto: .window(7))])
    }
}

/// Phase 4: the gecko with windows.
final class WindowBehaviourTests: XCTestCase {
    private let L = 110.0
    private let dt = 1.0 / 60
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])

    /// Steps with a scripted scene; returns the states entered.
    @discardableResult
    private func run(_ sim: GeckoSimulation, seconds: Double, from t0: Double = 0,
                     check: ((Double, GeckoSimulation) -> Void)? = nil,
                     scene: (Double) -> DesktopScene) -> [BehaviourState] {
        var states = [sim.state]
        var t = t0
        while t < t0 + seconds {
            t += dt
            sim.step(dt: dt, scene: scene(t))
            if states.last != sim.state { states.append(sim.state) }
            check?(t, sim)
        }
        return states
    }

    private func headVisible(_ sim: GeckoSimulation) -> Bool {
        let head = sim.spine.points[1]
        return !sim.occluders.contains { $0.contains(head) }
    }

    func testRidesAWindowThatIsDragged() {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(500, 500), heading: 0, seed: 3)
        let w = Rect(x: 200, y: 200, width: 700, height: 500)
        let still = { (_: Double) in DesktopScene(windows: [SceneWindow(id: 9, frame: w)]) }
        run(sim, seconds: 0.5, scene: still)
        XCTAssertEqual(sim.surface, .window(9))
        sim.force(.idle)
        let startOffset = sim.locomotion.position - w.origin
        var maxDrift = 0.0
        // Dragged right and up at 300 pt/s for 1.5 s.
        let states = run(sim, seconds: 1.5, from: 0.5, check: { t, sim in
            let o = w.origin + Vec2(300, 120) * (t - 0.5)
            maxDrift = max(maxDrift, (sim.locomotion.position - o).distance(to: startOffset))
        }) { t in
            var f = w
            f.origin += Vec2(300, 120) * (t - 0.5)
            return DesktopScene(windows: [SceneWindow(id: 9, frame: f)])
        }
        XCTAssertTrue(states.contains(.ride), "\(states)")
        XCTAssertLessThan(maxDrift, 0.3 * L, "slid on its window")
        XCTAssertEqual(sim.surface, .window(9))
    }

    func testDropsWhenItsWindowCloses() {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(500, 500), heading: 0, seed: 4)
        let w = SceneWindow(id: 9, frame: Rect(x: 200, y: 200, width: 700, height: 500))
        run(sim, seconds: 0.5) { _ in DesktopScene(windows: [w]) }
        sim.force(.idle)
        let states = run(sim, seconds: 3, from: 0.5) { _ in .empty }
        XCTAssertEqual(Array(states.dropFirst().prefix(3)), [.fall, .grip, .look], "\(states)")
        XCTAssertEqual(sim.surface, .desktop)
    }

    func testCanBeShakenOffAFastWindow() {
        var shaken = 0
        for seed: UInt64 in 1...6 {
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500), heading: 0, seed: seed)
            let w = Rect(x: 500, y: 300, width: 600, height: 400)
            run(sim, seconds: 0.3) { _ in DesktopScene(windows: [SceneWindow(id: 5, frame: w)]) }
            sim.force(.idle)
            // Shaken left and right, ~3000 pt/s.
            let states = run(sim, seconds: 2, from: 0.3) { t in
                var f = w
                f.origin.x += 150 * sin(20 * (t - 0.3))
                return DesktopScene(windows: [SceneWindow(id: 5, frame: f)])
            }
            XCTAssertTrue(states.contains(.ride), "seed \(seed)")
            if states.contains(.fall) {
                shaken += 1
                XCTAssertNotEqual(sim.surface, .window(5))
            }
        }
        XCTAssertGreaterThan(shaken, 0, "never shaken off")
        XCTAssertLessThan(shaken, 6, "always shaken off")
    }

    func testComesOutFromUnderAWindowOpenedOverIt() {
        for seed: UInt64 in [1, 2, 3] {
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(500, 500), heading: 0, seed: seed)
            run(sim, seconds: 0.5) { _ in .empty }
            sim.force(.idle)
            let cover = DesktopScene(windows: [SceneWindow(id: 3, frame: Rect(x: 250, y: 250, width: 600, height: 500))])
            var hiddenSince: Double?
            var visibleAgain: Double?
            run(sim, seconds: 12, from: 0.5, check: { t, sim in
                if !self.headVisible(sim) { hiddenSince = hiddenSince ?? t } else if hiddenSince != nil, visibleAgain == nil {
                    visibleAgain = t
                }
            }) { _ in cover }
            XCTAssertNotNil(hiddenSince, "seed \(seed): never covered")
            XCTAssertNotNil(visibleAgain, "seed \(seed): stayed under the window")
            XCTAssertEqual(sim.surface, .desktop, "seed \(seed): should have sneaked out, not hopped on top")
        }
    }

    func testHopsOnTopWhenTheWholeScreenIsCovered() {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500), heading: 0, seed: 2)
        run(sim, seconds: 0.5) { _ in .empty }
        sim.force(.idle)
        let full = DesktopScene(windows: [SceneWindow(id: 4, frame: Rect(x: 0, y: 0, width: 1600, height: 1000))])
        run(sim, seconds: 8, from: 0.5) { _ in full }
        XCTAssertEqual(sim.surface, .window(4))
        XCTAssertTrue(sim.occluders.isEmpty)
    }

    func testHidesBehindAWindowAndPeeksOut() {
        var peeked = 0
        for seed: UInt64 in [1, 2, 3, 4] {
            // Gecko on the desktop, left of a big window.
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(300, 500), heading: 0, seed: seed)
            let scene = DesktopScene(windows: [SceneWindow(id: 6, frame: Rect(x: 600, y: 200, width: 700, height: 600))])
            run(sim, seconds: 0.5) { _ in scene }
            XCTAssertEqual(sim.surface, .desktop)
            sim.force(.hide)
            XCTAssertEqual(sim.state, .hide, "seed \(seed): no hiding plan")
            var hidden = false, peek = false
            let states = run(sim, seconds: 30, from: 0.5, check: { _, sim in
                guard sim.state == .hide else { return }
                let headIn = !self.headVisible(sim)
                let tailOut = !sim.occluders.contains { $0.contains(sim.spine.points[sim.spine.count - 1]) }
                if headIn { hidden = true }
                // Peeking: head out, trunk still behind the window.
                if hidden, !headIn, sim.occluders.contains(where: { $0.contains(sim.spine.sample(at: 0.4).point) }) { peek = true }
                _ = tailOut
            }) { _ in scene }
            XCTAssertTrue(hidden, "seed \(seed): never went behind: \(states)")
            if peek { peeked += 1 }
            XCTAssertTrue(states.dropFirst().contains { $0 != .hide }, "seed \(seed): stuck hiding: \(states)")
        }
        XCTAssertGreaterThanOrEqual(peeked, 3)
    }

    /// Long run among windows that open, close, move and get shaken: no jumps
    /// (apart from being carried), stays on the desktop, legs attached, nothing
    /// stuck, and it spends time both on windows and on the desktop.
    func testLongRunAmongRestlessWindowsStaysSmoothAndSafe() {
        let world = World(areas: [Rect(x: 0, y: 0, width: 1440, height: 870), Rect(x: 1440, y: 100, width: 1000, height: 700)])
        let reach = (BodyPlan.upperLimb + BodyPlan.lowerLimb) * L
        for seed: UInt64 in [21, 22] {
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(700, 450), seed: seed)
            var rng = SeededRandom(seed: seed)
            var windows: [SceneWindow] = []
            var velocity: [UInt32: Vec2] = [:]
            var nextID: UInt32 = 1
            var lastHead = sim.pose().body[0].point
            var onWindow = 0, onDesktop = 0, longest = 0.0, stateSince = 0.0
            var current = sim.state
            for i in 0..<(60 * 60 * 6) {
                let prevSurface = sim.surface
                let carriedBefore: Vec2? = { if case .window(let id) = prevSurface { return windows.first { $0.id == id }?.frame.origin }; return nil }()
                // Scene script: now and then open, close, start or stop moving a window.
                if rng.chance(1.0 / 180) {
                    switch Int(rng.range(0, 4)) {
                    case 0 where windows.count < 6:
                        let w = rng.range(300, 900), h = rng.range(200, 650)
                        windows.insert(SceneWindow(id: nextID, frame: Rect(x: rng.range(0, 2400 - w), y: rng.range(0, 860 - h),
                                                                         width: w, height: h)), at: 0)
                        nextID += 1
                    case 1 where !windows.isEmpty:
                        windows.remove(at: Int(rng.range(0, Double(windows.count) - 0.01)))
                    case 2 where !windows.isEmpty:
                        let id = windows[Int(rng.range(0, Double(windows.count) - 0.01))].id
                        velocity[id] = Vec2.fromAngle(rng.range(0, 6.3), length: rng.range(100, 2800))
                    default:
                        velocity = [:]
                    }
                }
                for k in windows.indices {
                    if let v = velocity[windows[k].id] {
                        windows[k].frame.origin += v * dt
                        let f = windows[k].frame
                        if f.minX < -200 || f.maxX > 2600 || f.minY < -200 || f.maxY > 1000 { velocity[windows[k].id] = nil }
                    }
                }
                sim.step(dt: dt, scene: DesktopScene(windows: windows))
                let pose = sim.pose()
                let head = pose.body[0].point
                var carried = Vec2.zero
                if let o = carriedBefore, case .window(let id) = prevSurface, let now = windows.first(where: { $0.id == id }) {
                    carried = now.frame.origin - o
                }
                // Either carried with its window, or it let go (shaken off, dragged off screen).
                XCTAssertLessThan(min((head - lastHead - carried).length, (head - lastHead).length), 15, "jump in \(sim.state)")
                lastHead = head
                XCTAssertTrue(world.contains(sim.locomotion.position, margin: -30), "left the desktop in \(sim.state)")
                if i % 3 == 0 {
                    for leg in pose.legs { XCTAssertLessThan(leg.attach.distance(to: leg.foot), reach * 1.6, "\(sim.state)") }
                }
                if case .window = sim.surface { onWindow += 1 } else { onDesktop += 1 }
                if sim.state != current { current = sim.state; stateSince = 0 } else {
                    stateSince += dt
                    if current != .sleep { longest = max(longest, stateSince) }
                }
            }
            XCTAssertLessThan(longest, 50, "seed \(seed): stuck")
            XCTAssertGreaterThan(onWindow, 60 * 20, "seed \(seed): hardly ever on a window")
            XCTAssertGreaterThan(onDesktop, 60 * 20, "seed \(seed): hardly ever on the desktop")
        }
    }
}
