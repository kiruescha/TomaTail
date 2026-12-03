import XCTest
@testable import GeckoCore

/// A file picked up anywhere on screen: the gecko eases to a stop (no dead
/// stop), watches it, turns to face it, and goes back to its life once it's gone.
final class AttendTests: XCTestCase {
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1440, height: 870)])
    private let L = 110.0
    private let dt = 1.0 / 60

    /// Steps until the gecko walks or runs at a good pace.
    private func movingGecko(seed: UInt64) -> GeckoSimulation? {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(700, 450), seed: seed)
        for _ in 0..<(60 * 120) {
            sim.step(dt: dt)
            if [.walk, .run].contains(sim.state), sim.locomotion.speed > 1.0 * L { return sim }
        }
        return nil
    }

    func testSlowsDownSmoothlyAndWatches() throws {
        for seed: UInt64 in [2, 5, 11] {
            let sim = try XCTUnwrap(movingGecko(seed: seed), "never got moving (seed \(seed))")
            let start = sim.locomotion.speed
            let point = sim.locomotion.position + Vec2.fromAngle(sim.locomotion.heading + 2.2) * (3 * L)
            var speeds: [Double] = []
            for _ in 0..<(60 * 3) {
                sim.attend(point)
                sim.step(dt: dt)
                speeds.append(sim.locomotion.speed)
            }
            XCTAssertEqual(sim.state, .attend)
            // Not a dead stop: after 0.15 s it is still moving at a fair part of its pace.
            XCTAssertGreaterThan(speeds[8], 0.35 * start, "stopped dead (seed \(seed))")
            // No speed-up while braking.
            for i in 1..<speeds.count { XCTAssertLessThanOrEqual(speeds[i], speeds[i - 1] + 0.02 * L) }
            // Still within a second and a half, then stands.
            let stopped = try XCTUnwrap(speeds.firstIndex { $0 < 0.02 * L })
            XCTAssertLessThan(Double(stopped) * dt, 1.6, "took too long to stop (seed \(seed))")
            XCTAssertEqual(sim.behaviour.lookTarget, point)
            // It turned round to face the thing (2.2 rad off at the start).
            let off = abs(GMath.wrapAngle((point - sim.locomotion.position).angle - sim.locomotion.heading))
            XCTAssertLessThan(off, 0.9, "didn't turn toward it (seed \(seed))")
        }
    }

    /// Reaching for the stack on its back: it stops and stays exactly as it
    /// stands (no pivot), so the cards don't slide away.
    func testStandsStillWithoutTurningWhenAsked() throws {
        let sim = try XCTUnwrap(movingGecko(seed: 2))
        let point = sim.locomotion.position + Vec2.fromAngle(sim.locomotion.heading + 2.4) * (1.5 * L)
        for _ in 0..<60 { sim.attend(point, turns: false); sim.step(dt: dt) }
        let heading = sim.locomotion.heading, pos = sim.locomotion.position
        for _ in 0..<(60 * 3) { sim.attend(point, turns: false); sim.step(dt: dt) }
        XCTAssertEqual(sim.state, .attend)
        XCTAssertLessThan(abs(GMath.wrapAngle(sim.locomotion.heading - heading)), 0.05, "it turned")
        XCTAssertLessThan(sim.locomotion.position.distance(to: pos), 2, "it moved")
    }

    func testGoesBackToItsLifeWhenTheThingIsGone() throws {
        let sim = try XCTUnwrap(movingGecko(seed: 4))
        let point = sim.locomotion.position + Vec2(2 * L, L)
        for _ in 0..<60 { sim.attend(point); sim.step(dt: dt) }
        XCTAssertEqual(sim.state, .attend)
        sim.attend(nil)
        var t = 0.0
        while sim.state == .attend, t < 5 { sim.attend(nil); sim.step(dt: dt); t += dt }
        XCTAssertNotEqual(sim.state, .attend)
        XCTAssertGreaterThan(t, 0.5, "let go too quickly")
        XCTAssertLessThan(t, 1.5)
    }

    func testDoesNotCutAFallShort() {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(700, 700), seed: 3)
        sim.force(.fall)
        sim.attend(Vec2(300, 300))
        XCTAssertEqual(sim.state, .fall)
    }

    func testPointerDoesNotStartleItWhileWatching() throws {
        let sim = try XCTUnwrap(movingGecko(seed: 7))
        var p = sim.locomotion.position + Vec2(2.5 * L, 0)
        for i in 0..<(60 * 2) {
            // A quick drag right past it.
            let v = Vec2(i % 40 < 20 ? 1400 : -1400, 0)
            p = p + v * dt
            sim.attend(p)
            sim.step(dt: dt, cursor: CursorInput(position: p, velocity: v, stillTime: 0, onSameDisplay: true))
            XCTAssertEqual(sim.state, .attend)
        }
    }
}
