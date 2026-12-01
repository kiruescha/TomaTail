import XCTest
@testable import GeckoCore

final class GeckoCoreTests: XCTestCase {
    func testSpineKeepsSegmentLengths() {
        var spine = Spine(head: .zero, heading: 0, plan: BodyPlan(length: 110))
        for i in 0..<300 {
            let a = Double(i) * 0.05
            spine.follow(head: Vec2(cos(a) * 80, sin(a * 1.3) * 60), heading: a + 1)
        }
        for i in 1..<spine.count {
            XCTAssertEqual(spine.points[i].distance(to: spine.points[i - 1]), spine.segmentLengths[i - 1], accuracy: 1e-6)
        }
    }

    func testIKReachesFootWhenInRange() {
        let knee = LimbIK.joint(root: .zero, end: Vec2(10, 0), upper: 7, lower: 7, bendHint: Vec2(0, 1))
        XCTAssertEqual(knee.length, 7, accuracy: 1e-6)
        XCTAssertEqual(knee.distance(to: Vec2(10, 0)), 7, accuracy: 1e-6)
        XCTAssertGreaterThan(knee.y, 0)
    }

    func testLocomotionArrivesWithoutTeleporting() {
        var loco = Locomotion(position: .zero, heading: 0)
        var arrived = false
        var maxStep = 0.0
        for _ in 0..<(60 * 10) {
            let before = loco.position
            arrived = loco.update(dt: 1.0 / 60, target: Vec2(300, 200), cruiseSpeed: 150, length: 110)
            maxStep = max(maxStep, loco.position.distance(to: before))
            if arrived { break }
        }
        XCTAssertTrue(arrived)
        XCTAssertLessThan(loco.position.distance(to: Vec2(300, 200)), 10)
        XCTAssertLessThan(maxStep, 150.0 / 60 + 0.5)
    }

    /// The gecko must stay on the desktop, including across two displays.
    func testStaysInsideWorldAndLegsStayAttached() {
        let world = World(areas: [Rect(x: 0, y: 0, width: 800, height: 500),
                                  Rect(x: 800, y: 100, width: 600, height: 400)])
        let sim = GeckoSimulation(settings: .init(length: 110, speedMultiplier: 1.4), world: world,
                                  start: Vec2(400, 250), seed: 7)
        let reach = (BodyPlan.upperLimb + BodyPlan.lowerLimb) * 110
        for _ in 0..<(60 * 120) {
            sim.step(dt: 1.0 / 60)
            XCTAssertTrue(world.contains(sim.locomotion.position, margin: -20), "left the desktop at \(sim.locomotion.position)")
            let pose = sim.pose()
            for leg in pose.legs {
                // Feet may trail a little during a step but never fly off.
                XCTAssertLessThan(leg.attach.distance(to: leg.foot), reach * 1.6)
            }
        }
    }

    func testPoseBoundsContainEverything() {
        let sim = GeckoSimulation(world: World(areas: [Rect(x: 0, y: 0, width: 600, height: 400)]))
        for _ in 0..<600 { sim.step(dt: 1.0 / 60) }
        let pose = sim.pose()
        let b = pose.bounds
        for s in pose.body { XCTAssertTrue(b.contains(s.point)) }
        for l in pose.legs { XCTAssertTrue(b.contains(l.foot)); XCTAssertTrue(b.contains(l.knee)) }
    }

    func testRemovedDisplayRelocatesGecko() {
        let sim = GeckoSimulation(world: World(areas: [Rect(x: 0, y: 0, width: 600, height: 400),
                                                       Rect(x: 600, y: 0, width: 600, height: 400)]),
                                  start: Vec2(900, 200))
        sim.setWorld(World(areas: [Rect(x: 0, y: 0, width: 600, height: 400)]))
        XCTAssertTrue(sim.world.contains(sim.locomotion.position))
    }
}
