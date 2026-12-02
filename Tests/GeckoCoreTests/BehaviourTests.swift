import XCTest
@testable import GeckoCore

final class BehaviourTests: XCTestCase {
    private let reach = (BodyPlan.upperLimb + BodyPlan.lowerLimb) * 110

    /// A long seeded run: every state shows up, none gets stuck, the gecko
    /// stays on the desktop, nothing jumps and the pose never snaps.
    func testLongRunReachesEveryStateSafely() {
        let world = World(areas: [Rect(x: 0, y: 0, width: 1440, height: 870),
                                  Rect(x: 1440, y: 100, width: 1000, height: 700)])
        var seen = Set<BehaviourState>()
        for seed: UInt64 in [3, 8] {
            let sim = GeckoSimulation(settings: .init(length: 110), world: world, start: Vec2(700, 500), seed: seed)
            var lastHead = sim.pose().body[0].point
            var lastToe = sim.pose().toeSpread
            var stateSince = 0.0, longest: [BehaviourState: Double] = [:]
            var current = sim.state
            let dt = 1.0 / 60
            for _ in 0..<(60 * 60 * 12) {  // 12 simulated minutes per seed
                sim.step(dt: dt)
                let pose = sim.pose()
                let head = pose.body[0].point
                XCTAssertLessThan(head.distance(to: lastHead), 15, "jump in \(sim.state)")
                XCTAssertLessThan(abs(pose.toeSpread - lastToe), 0.15, "toe spread snapped in \(sim.state)")
                lastHead = head; lastToe = pose.toeSpread
                XCTAssertTrue(world.contains(sim.locomotion.position, margin: -20), "left the desktop in \(sim.state)")
                XCTAssertTrue(world.contains(pose.bounds.center, margin: -60), "body off screen in \(sim.state)")
                for leg in pose.legs { XCTAssertLessThan(leg.attach.distance(to: leg.foot), reach * 1.6, "\(sim.state) \(leg.id)") }

                if sim.state != current {
                    current = sim.state
                    stateSince = 0
                } else {
                    stateSince += dt
                    longest[current] = max(longest[current] ?? 0, stateSince)
                }
            }
            seen.formUnion(sim.behaviour.entries.keys)
            for (s, t) in longest { XCTAssertLessThan(t, 50, "stuck in \(s) for \(t) s (seed \(seed))") }
        }
        // Cursor-driven states need a pointer; CursorBehaviourTests covers them.
        XCTAssertEqual(Set(BehaviourState.allCases).subtracting(BehaviourState.cursorDriven)
                        .subtracting(BehaviourState.windowDriven).subtracting(BehaviourState.appDriven)
                        .subtracting(seen), [],
                       "never reached")
        XCTAssertTrue(seen.isDisjoint(with: BehaviourState.cursorDriven), "cursor state without a cursor")
    }

    func testFallStaysOnScreenAndRegrips() {
        let world = World(areas: [Rect(x: 0, y: 0, width: 800, height: 500)])
        for startY in [130.0, 420.0] {
            let sim = GeckoSimulation(world: world, start: Vec2(400, startY), seed: 5)
            sim.force(.fall)
            var states: [BehaviourState] = []
            for _ in 0..<(60 * 4) {
                sim.step(dt: 1.0 / 60)
                XCTAssertTrue(world.contains(sim.locomotion.position, margin: 0))
                if states.last != sim.state { states.append(sim.state) }
            }
            XCTAssertEqual(Array(states.prefix(3)), [.fall, .grip, .look], "start y \(startY)")
            XCTAssertLessThanOrEqual(sim.locomotion.position.y, startY)
        }
    }

    func testCrawlLiftsOneFootAtATime() {
        let sim = GeckoSimulation(world: World(areas: [Rect(x: 0, y: 0, width: 1200, height: 800)]), seed: 9)
        sim.force(.climb)
        for _ in 0..<90 { sim.step(dt: 1.0 / 60) }  // feet leave the trot stance
        var frames = 0, single = 0
        for _ in 0..<(60 * 5) where sim.state == .climb {
            sim.step(dt: 1.0 / 60)
            frames += 1
            if sim.gait.legs.filter({ !$0.isPlanted }).count <= 1 { single += 1 }
        }
        XCTAssertGreaterThan(frames, 60)
        XCTAssertGreaterThan(Double(single) / Double(frames), 0.95)
    }

    func testSleepIsCalmWithEyesClosedAndTailCurled() {
        let sim = GeckoSimulation(world: World(areas: [Rect(x: 0, y: 0, width: 1200, height: 800)]), seed: 2)
        sim.force(.sleep)
        for _ in 0..<(60 * 3) { sim.step(dt: 1.0 / 60) }  // settling in
        var calm = 0
        for _ in 0..<(60 * 14) {
            sim.step(dt: 1.0 / 60)
            if sim.isCalm { calm += 1 }
        }
        XCTAssertEqual(sim.state, .sleep)
        XCTAssertGreaterThan(Double(calm) / (60 * 14), 0.75)  // not calm only during a stretch
        XCTAssertLessThan(sim.pose().eyes[0].openness, 0.05)
        // The tail bends one way along its whole length.
        let s = sim.spine
        let bends = (BodyPlan.tailStartIndex..<(s.count - 1)).map { s.forward(at: $0).signedAngle(to: s.forward(at: $0 + 1)) }
        XCTAssertGreaterThan(abs(bends.reduce(0, +)), 2.0)
    }
}
