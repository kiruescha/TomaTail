import XCTest
@testable import GeckoCore

/// Phase 4 polish: native layering (draw layers), full-screen "walls", the
/// click-raise prediction, uncovering and walking in on a new desktop.
final class LayeringTests: XCTestCase {
    private let L = 110.0
    private let display = Rect(x: 0, y: 0, width: 1600, height: 1000)
    private let small = SceneWindow(id: 2, frame: Rect(x: 300, y: 300, width: 300, height: 200))
    private let big = SceneWindow(id: 1, frame: Rect(x: 100, y: 100, width: 800, height: 600))

    func testWallsAreSplitOffAndHideWhatIsBehindThem() {
        let full = SceneWindow(id: 9, frame: Rect(x: 0, y: 0, width: 1600, height: 1000))
        let other = Rect(x: 1600, y: 0, width: 1200, height: 800)
        let onOther = SceneWindow(id: 5, frame: Rect(x: 1800, y: 100, width: 400, height: 300))
        // Front to back: small, full-screen window, big (behind the wall), a window on the other display.
        let split = DesktopScene.separatingWalls([small, full, big, onOther], displays: [display, other])
        XCTAssertEqual(split.walls.map(\.id), [9])
        XCTAssertEqual(split.scene.windows.map(\.id), [2, 5])
        // A nearly full window (2 pt short) still counts; a smaller one doesn't.
        let almost = SceneWindow(id: 3, frame: Rect(x: 1, y: 0, width: 1598, height: 999))
        XCTAssertEqual(DesktopScene.separatingWalls([almost], displays: [display]).walls.map(\.id), [3])
        XCTAssertEqual(DesktopScene.separatingWalls([big], displays: [display]).walls, [])
    }

    func testRaisingMovesAWindowToTheFront() {
        let scene = DesktopScene(windows: [small, big])
        XCTAssertEqual(scene.raising(1).windows.map(\.id), [1, 2])
        XCTAssertEqual(scene.raising(2), scene)
        XCTAssertEqual(scene.raising(42), scene)
    }

    func testDrawLayerFollowsTheSurface() {
        var t = SurfaceTracker()
        XCTAssertEqual(t.drawLayer, .top)  // no windows: above everything
        _ = t.update(scene: DesktopScene(windows: [small, big]), dt: 0.1, anchor: Vec2(400, 400))
        XCTAssertEqual(t.drawLayer, .top)  // on the frontmost window
        _ = t.update(scene: DesktopScene(windows: [big, small]), dt: 0.1, anchor: Vec2(400, 400))
        XCTAssertEqual(t.drawLayer, .above(2))  // its window went behind the big one
        t.seat(on: .desktop)
        XCTAssertEqual(t.drawLayer, .desktop)
    }

    func testUncoveredSleepingGeckoWakesUp() {
        let world = World(areas: [display])
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(1200, 500), seed: 4)
        let cover = SceneWindow(id: 3, frame: Rect(x: 1000, y: 300, width: 500, height: 400))
        sim.step(dt: 1.0 / 60, scene: DesktopScene(windows: []))
        sim.force(.sleep)
        // A window is dragged over the sleeping gecko, then away again after a second.
        var states: [BehaviourState] = []
        for i in 0..<180 {
            let covered = i >= 10 && i < 70
            sim.step(dt: 1.0 / 60, scene: DesktopScene(windows: covered ? [cover] : []))
            if states.last != sim.state { states.append(sim.state) }
        }
        XCTAssertEqual(sim.surface, .desktop)  // it stayed under the window, didn't hop on top
        XCTAssertEqual(Array(states.prefix(2)), [.sleep, .waking])
    }

    func testEntersFromTheSideOfTheDesktopItLeft() {
        XCTAssertFalse(DesktopSwitch.entersFromRight(direction: 1))  // next desktop: old one left to the left
        XCTAssertTrue(DesktopSwitch.entersFromRight(direction: -1))  // previous desktop
        XCTAssertFalse(DesktopSwitch.entersFromRight(direction: 0))
    }

    func testWalksInFromTheEdgeOfANewDesktop() {
        let world = World(areas: [display])
        for fromRight in [true, false] {
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 420), seed: 7)
            sim.step(dt: 1.0 / 60)
            sim.walkIn(to: display, fromRight: fromRight)
            let start = sim.locomotion.position
            XCTAssertEqual(start.y, 420, accuracy: 1e-6)
            XCTAssertEqual(start.x, fromRight ? display.maxX : display.minX, accuracy: 0.05 * L)
            // The body starts beyond the edge.
            let tail = sim.spine.points[sim.spine.count - 1]
            XCTAssertTrue(fromRight ? tail.x > display.maxX : tail.x < display.minX)
            XCTAssertEqual(sim.state, .walk)
            var lastHead = start
            for _ in 0..<(60 * 4) {
                sim.step(dt: 1.0 / 60)
                XCTAssertLessThan(sim.locomotion.position.distance(to: lastHead), 15)
                lastHead = sim.locomotion.position
            }
            let inward = fromRight ? start.x - lastHead.x : lastHead.x - start.x
            XCTAssertGreaterThan(inward, 1.3 * L, "walked in from the \(fromRight ? "right" : "left")")
        }
        // Another display adjoining on the right: comes in from the left instead.
        let two = World(areas: [display, Rect(x: 1600, y: 0, width: 1000, height: 1000)])
        let sim = GeckoSimulation(settings: .init(length: L), world: two, start: Vec2(800, 420), seed: 7)
        sim.walkIn(to: display, fromRight: true)
        XCTAssertEqual(sim.locomotion.position.x, display.minX, accuracy: 0.05 * L)
    }
}
