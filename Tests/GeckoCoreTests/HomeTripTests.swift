import XCTest
@testable import GeckoCore

/// The pet walks to the notch, climbs in under its edge, and climbs back out.
final class HomeTripTests: XCTestCase {
    private let desk = Rect(x: 0, y: 0, width: 1440, height: 862)  // under the menu bar
    private let door = Vec2(720, 862)
    private let dt = 1.0 / 60

    private func run(_ sim: GeckoSimulation, until done: (GeckoSimulation) -> Bool, max seconds: Double,
                     file: StaticString = #filePath, line: UInt = #line) -> Double {
        var t = 0.0, last = sim.pose().body[0].point
        while !done(sim), t < seconds {
            sim.step(dt: dt)
            let head = sim.pose().body[0].point
            if sim.homeTrip != .home {
                XCTAssertLessThan(head.distance(to: last), 15, "jump in \(sim.homeTrip) \(sim.state)", file: file, line: line)
            }
            last = head
            t += dt
        }
        return t
    }

    func testWalksHomeClimbsInAndComesBackOut() {
        for (seed, start) in [(UInt64(3), Vec2(200, 150)), (9, Vec2(1300, 700)), (21, Vec2(720, 500))] {
            let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [desk]), start: start, seed: seed)
            for _ in 0..<60 { sim.step(dt: dt) }
            sim.goHome(door: door)
            XCTAssertEqual(sim.homeTrip, .toDoor)
            var sawEntering = false
            let t = run(sim, until: { s in
                if s.homeTrip == .entering { sawEntering = true }
                return s.homeTrip == .home
            }, max: 30)
            XCTAssertEqual(sim.homeTrip, .home, "never got home (seed \(seed))")
            XCTAssertTrue(sawEntering)
            XCTAssertLessThan(t, 20, "too slow to get home (seed \(seed))")
            // Inside: the whole body went past the door, through the narrow way.
            for p in sim.pose().body.map(\.point) {
                XCTAssertGreaterThan(p.y, door.y - 2, "part still below the door (seed \(seed))")
                XCTAssertLessThan(abs(p.x - door.x), 70, "not through the door (seed \(seed))")
            }

            sim.comeOut(door: door)
            XCTAssertEqual(sim.homeTrip, .leaving)
            let t2 = run(sim, until: { $0.homeTrip == .none }, max: 15)
            XCTAssertEqual(sim.homeTrip, .none, "never came out (seed \(seed))")
            XCTAssertLessThan(t2, 8)
            // Out and fully on the desktop again within a moment.
            for _ in 0..<60 { sim.step(dt: dt) }
            for p in sim.pose().body.map(\.point) { XCTAssertTrue(desk.insetBy(-6).contains(p), "\(p) off the desktop") }
        }
    }

    func testPeeksOutAndDucksBackIn() {
        let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [desk]), start: Vec2(700, 400), seed: 8)
        sim.settleAtHome(door: door)
        sim.peek(door: door)
        XCTAssertEqual(sim.homeTrip, .peeking)
        var lowest = Double.infinity, t = 0.0
        while sim.homeTrip == .peeking, t < 15 {
            sim.step(dt: dt)
            lowest = min(lowest, sim.pose().body[0].point.y)
            t += dt
        }
        XCTAssertEqual(sim.homeTrip, .home)
        XCTAssertLessThan(lowest, door.y - 30, "the head never came out")
        XCTAssertGreaterThan(lowest, door.y - 75, "came too far out")
        XCTAssertGreaterThan(t, 5)
        XCTAssertLessThan(t, 10)
    }

    func testChangingItsMindOnTheWayOut() {
        let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [desk]), start: Vec2(700, 400), seed: 5)
        sim.settleAtHome(door: door)
        sim.comeOut(door: door)
        for _ in 0..<20 { sim.step(dt: dt) }
        sim.goHome(door: door)
        _ = run(sim, until: { $0.homeTrip == .home }, max: 10)
        XCTAssertEqual(sim.homeTrip, .home)
    }
}
