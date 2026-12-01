import XCTest
@testable import GeckoCore

/// The gecko never leaves the visible screen (except walking in on a new
/// desktop), on any display arrangement.
final class ContainmentTests: XCTestCase {
    private let L = 110.0
    private let dt = 1.0 / 60

    // MARK: Usable area

    func testUsableAreaLeavesOutMenuBarNotchAndDock() {
        // 14" MacBook Pro: 1512×982 points, notch menu bar 37 pt, Dock at the bottom (70 pt).
        let mbp = Rect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(World.usableArea(frame: mbp, visible: Rect(x: 0, y: 70, width: 1512, height: 875),
                                        safeInsets: (37, 0, 0, 0)),
                       Rect(x: 0, y: 70, width: 1512, height: 875))
        // A safe-area inset bigger than the menu bar wins.
        XCTAssertEqual(World.usableArea(frame: mbp, visible: Rect(x: 0, y: 0, width: 1512, height: 960),
                                        safeInsets: (40, 0, 0, 0)).maxY, 942)
        // Dock on the left / right of a 2560×1440 display, menu bar 25 pt.
        let big = Rect(x: 0, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(World.usableArea(frame: big, visible: Rect(x: 80, y: 0, width: 2480, height: 1415), safeInsets: (0, 0, 0, 0)),
                       Rect(x: 80, y: 0, width: 2480, height: 1415))
        XCTAssertEqual(World.usableArea(frame: big, visible: Rect(x: 0, y: 0, width: 2480, height: 1415), safeInsets: (0, 0, 0, 0)).maxX, 2480)
        // A secondary display to the left with negative coordinates and an auto-hiding Dock.
        let left = Rect(x: -1920, y: 200, width: 1920, height: 1080)
        XCTAssertEqual(World.usableArea(frame: left, visible: Rect(x: -1920, y: 200, width: 1920, height: 1055), safeInsets: (0, 0, 0, 0)),
                       Rect(x: -1920, y: 200, width: 1920, height: 1055))
    }

    func testDiscTestUsesTheUnionOfDisplays() {
        // A big display and a smaller one to its right, bottoms aligned: a dead zone above the small one.
        let world = World(areas: [Rect(x: 0, y: 0, width: 2560, height: 1415), Rect(x: 2560, y: 0, width: 1512, height: 900)])
        XCTAssertTrue(world.containsDisc(Vec2(2560, 400), radius: 30))        // on the seam: fine
        XCTAssertFalse(world.containsDisc(Vec2(2580, 890), radius: 30))       // pokes into the dead zone
        XCTAssertNil(world.pushInside([Vec2(2550, 400), Vec2(2570, 400)], radius: 20))
        let push = world.pushInside([Vec2(2700, 1000)], radius: 10)!          // in the dead zone
        XCTAssertTrue(world.containsDisc(Vec2(2700, 1000) + push, radius: 9.9))
        XCTAssertLessThan(push.length, 120)
    }

    // MARK: The gecko

    /// Furthest any body point is off screen (0 when all are on).
    private func overflow(_ sim: GeckoSimulation, _ world: World) -> Double {
        world.pushInside(sim.spine.points + sim.gait.legs.map(\.foot), radius: 0)?.length ?? 0
    }

    func testStaysOnScreenOnAnyDisplayArrangement() {
        let arrangements: [[Rect]] = [
            [Rect(x: 0, y: 0, width: 1512, height: 945)],                          // MacBook, Dock hidden
            [Rect(x: 80, y: 0, width: 1200, height: 775)],                          // small display, Dock left
            [Rect(x: 0, y: 0, width: 2560, height: 1415), Rect(x: 2560, y: 0, width: 1512, height: 900)],
            [Rect(x: 0, y: 0, width: 1440, height: 875), Rect(x: -1920, y: 300, width: 1920, height: 1055)],
            [Rect(x: 0, y: 0, width: 640, height: 420)],                             // tiny
        ]
        for (n, areas) in arrangements.enumerated() {
            let world = World(areas: areas)
            for seed: UInt64 in [1, 2] {
                let sim = GeckoSimulation(settings: .init(length: L), world: world, start: areas[0].center, seed: seed)
                var worst = 0.0, last = sim.locomotion.position
                for _ in 0..<(60 * 60 * 3) {  // 3 simulated minutes
                    sim.step(dt: dt)
                    worst = max(worst, overflow(sim, world))
                    XCTAssertLessThan(sim.locomotion.position.distance(to: last), 15, "jump, arrangement \(n)")
                    last = sim.locomotion.position
                }
                // A stray toe for a frame or two is eased back in; nothing more.
                XCTAssertLessThan(worst, 0.12 * L, "arrangement \(n), seed \(seed)")
            }
        }
    }

    func testLetsGoOfAWindowDraggedOffScreen() {
        let screen = Rect(x: 0, y: 0, width: 1600, height: 1000)
        let world = World(areas: [screen])
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(1300, 600), seed: 3)
        var w = SceneWindow(id: 1, frame: Rect(x: 1000, y: 300, width: 500, height: 500))
        sim.step(dt: dt, scene: DesktopScene(windows: [w]))
        sim.force(.idle)
        XCTAssertEqual(sim.surface, .window(1))
        var worst = 0.0
        for _ in 0..<(60 * 3) {  // dragged right, off the screen, at 300 pt/s
            w.frame.origin.x += 5
            sim.step(dt: dt, scene: DesktopScene(windows: [w]))
            worst = max(worst, overflow(sim, world))
        }
        XCTAssertNotEqual(sim.surface, .window(1), "should have let go")
        XCTAssertLessThan(worst, 0.12 * L)
        XCTAssertLessThan(overflow(sim, world), 1)
    }

    func testWalkingInIsTheOnlyTimeItMayBeOffScreenAndNothingStopsIt() {
        let screen = Rect(x: 0, y: 0, width: 1600, height: 1000)
        let world = World(areas: [screen])
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500), seed: 5)
        sim.walkIn(to: screen, fromRight: true)
        XCTAssertGreaterThan(overflow(sim, world), 0.5 * L)  // the body starts beyond the edge
        XCTAssertTrue(sim.isArriving)
        // The pointer flicks right past it while it walks in: it keeps coming.
        var t = 0.0
        for _ in 0..<(60 * 4) {
            t += dt
            let x = 1300 + 2500 * (t.truncatingRemainder(dividingBy: 0.5) - 0.25)
            sim.step(dt: dt, cursor: CursorInput(position: Vec2(x, 520), velocity: Vec2(2500, 0)))
        }
        XCTAssertFalse(sim.isArriving)
        XCTAssertEqual(overflow(sim, world), 0, accuracy: 1)
        XCTAssertLessThan(sim.locomotion.position.x, screen.maxX - 0.9 * L)
    }

    func testDisplayChangeBringsItBackOnScreen() {
        let sim = GeckoSimulation(settings: .init(length: L), world: World(areas: [Rect(x: 0, y: 0, width: 2560, height: 1415)]),
                                  start: Vec2(2400, 1300), seed: 8)
        for _ in 0..<30 { sim.step(dt: dt) }
        let small = World(areas: [Rect(x: 0, y: 0, width: 1440, height: 875)])
        sim.setWorld(small)
        for _ in 0..<(60 * 2) { sim.step(dt: dt) }
        XCTAssertEqual(overflow(sim, small), 0, accuracy: 1)
    }
}
