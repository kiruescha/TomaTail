import XCTest
@testable import GeckoCore

/// Phase 3: attention (species-agnostic) and the gecko's cursor behaviours.
/// Everything is seeded and stepped with a fixed dt, so runs are deterministic.
final class AttentionTests: XCTestCase {
    private let size = 100.0
    private let dt = 1.0 / 60

    /// Steps `attention` with a scripted pointer; returns the first event and when it happened.
    private func run(_ a: inout CursorAttention, seconds: Double, seed: UInt64 = 1, from t0: Double = 0,
                     cursor: (Double) -> CursorInput?) -> (event: CursorAttention.Event, time: Double)? {
        var rng = SeededRandom(seed: seed)
        var t = t0
        while t < t0 + seconds {
            t += dt
            if let e = a.update(dt: dt, cursor: cursor(t), observer: .zero, size: size, rng: &rng) { return (e, t) }
        }
        return nil
    }

    /// A pointer circling at `radius` sizes, `speed` sizes per second.
    private func circling(_ radius: Double, speed: Double) -> (Double) -> CursorInput {
        { t in
            let w = speed / radius
            let p = Vec2.fromAngle(w * t, length: radius * self.size)
            return CursorInput(position: p, velocity: Vec2.fromAngle(w * t + .pi / 2, length: speed * self.size))
        }
    }

    func testNoticesPointerMovingNearby() {
        for seed: UInt64 in 1...5 {
            var a = CursorAttention()
            let r = run(&a, seconds: 4, seed: seed, cursor: circling(2.5, speed: 2))
            XCTAssertEqual(r?.event, .noticed, "seed \(seed)")
            XCTAssertLessThan(r?.time ?? 99, 3, "seed \(seed)")
            XCTAssertTrue(a.isEngaged)
            XCTAssertNotNil(a.gazeTarget)
        }
    }

    func testIgnoresPointerFarAway() {
        var a = CursorAttention()
        XCTAssertNil(run(&a, seconds: 30, cursor: circling(8, speed: 3)))
        XCTAssertFalse(a.isEngaged)
    }

    func testIgnoresStillPointerThenNoticesWhenItMovesAgain() {
        var a = CursorAttention()
        let still = CursorInput(position: Vec2(250, 0), stillTime: 10)
        XCTAssertNil(run(&a, seconds: 10, cursor: { _ in still }))
        // A small, slow movement after the pause is enough.
        let r = run(&a, seconds: 3, from: 10, cursor: { t in
            CursorInput(position: Vec2(250, 40 * (t - 10)), velocity: Vec2(0, 40))
        })
        XCTAssertEqual(r?.event, .noticed)
        XCTAssertLessThan((r?.time ?? 99) - 10, 1.5)
    }

    func testFastFlickNearbyStartles() {
        var tuning = CursorAttention.Tuning()
        tuning.startleChance = 1
        var a = CursorAttention(tuning: tuning)
        // Sweeps past 1 size from the observer at 25 sizes/s, sampled at 20 fps
        // (the app's rate while the gecko rests): the path test must still catch it.
        var rng = SeededRandom(seed: 3)
        var event: CursorAttention.Event?
        for i in 0..<12 {
            let x = -6.0 + Double(i) * 1.25
            let c = CursorInput(position: Vec2(x * size, size), velocity: Vec2(25 * size, 0))
            event = a.update(dt: 0.05, cursor: c, observer: .zero, size: size, rng: &rng) ?? event
        }
        guard case .startled = event else { return XCTFail("expected a startle, got \(String(describing: event))") }
        XCTAssertTrue(a.isEngaged)
    }

    func testSlowPassDoesNotStartle() {
        var a = CursorAttention()
        let r = run(&a, seconds: 6, cursor: { t in
            CursorInput(position: Vec2((-3 + t) * self.size, 0.8 * self.size), velocity: Vec2(self.size, 0))
        })
        XCTAssertEqual(r?.event, .noticed)
    }

    func testStillPointerCloseByInvitesPounce() {
        var a = CursorAttention()
        XCTAssertEqual(run(&a, seconds: 4, cursor: circling(1.6, speed: 2))?.event, .noticed)
        var rng = SeededRandom(seed: 4)
        var still = 0.0, wanted: Double?
        while still < 8 {
            still += dt
            _ = a.update(dt: dt, cursor: CursorInput(position: Vec2(160, 0), stillTime: still), observer: .zero,
                         size: size, rng: &rng)
            if a.wantsPounce { wanted = still; break }
        }
        XCTAssertNotNil(wanted)
        XCTAssertGreaterThanOrEqual(wanted ?? 0, CursorAttention.Tuning().pounceDelay.lowerBound)
        a.didPounce(rng: &rng)
        XCTAssertFalse(a.wantsPounce)
    }

    func testLosesInterestEventuallyAndCoolsDown() {
        var a = CursorAttention()
        let lively = circling(1.8, speed: 1.5)
        XCTAssertEqual(run(&a, seconds: 4, cursor: lively)?.event, .noticed)
        // Even a lively pointer gets boring.
        let r = run(&a, seconds: 120, from: 4, cursor: lively)
        XCTAssertEqual(r?.event, .lostInterest)
        XCTAssertFalse(a.isEngaged)
        XCTAssertGreaterThan(a.cooldownRemaining, 0)
        // Right after, the same stimulus takes much longer to notice.
        let again = run(&a, seconds: 60, from: r!.time, cursor: lively)
        XCTAssertGreaterThan((again?.time ?? .infinity) - r!.time, 4)
    }

    func testLosesInterestWhenPointerLeavesTheDisplayOrSensingStops() {
        var a = CursorAttention()
        XCTAssertEqual(run(&a, seconds: 4, cursor: circling(2, speed: 2))?.event, .noticed)
        let away = run(&a, seconds: 5, from: 4, cursor: { _ in CursorInput(position: Vec2(5000, 0), onSameDisplay: false) })
        XCTAssertEqual(away?.event, .lostInterest)
        XCTAssertGreaterThan((away?.time ?? 0) - 4, 1)  // not instantly: it may come back

        var b = CursorAttention()
        XCTAssertEqual(run(&b, seconds: 4, cursor: circling(2, speed: 2))?.event, .noticed)
        var rng = SeededRandom(seed: 1)
        XCTAssertEqual(b.update(dt: dt, cursor: nil, observer: .zero, size: size, rng: &rng), .lostInterest)
    }

    func testDriveFollowsMovingPointerAndApproachesStillOne() {
        var a = CursorAttention()
        XCTAssertEqual(run(&a, seconds: 4, cursor: circling(2, speed: 2))?.event, .noticed)
        var rng = SeededRandom(seed: 2)
        // Moving away at a moderate pace, 5 sizes off: follow.
        _ = a.update(dt: dt, cursor: CursorInput(position: Vec2(500, 0), velocity: Vec2(200, 0)), observer: .zero,
                     size: size, rng: &rng)
        XCTAssertEqual(a.drive, .follow)
        // Stopped for a while, still 5 sizes off: approach.
        for i in 0..<60 {
            _ = a.update(dt: dt, cursor: CursorInput(position: Vec2(500, 0), stillTime: 1 + Double(i) * dt),
                         observer: .zero, size: size, rng: &rng)
        }
        XCTAssertEqual(a.drive, .approach)
        // Close: watch.
        _ = a.update(dt: dt, cursor: CursorInput(position: Vec2(120, 0), stillTime: 2), observer: .zero, size: size, rng: &rng)
        XCTAssertEqual(a.drive, .watch)
    }
}

final class CursorBehaviourTests: XCTestCase {
    private let L = 110.0
    private let dt = 1.0 / 60
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])

    /// Runs the gecko with a scripted pointer. The script gets the time and the
    /// simulation. Returns the states in the order they were entered.
    @discardableResult
    private func run(_ sim: GeckoSimulation, seconds: Double, from t0: Double = 0,
                     check: ((GeckoSimulation) -> Void)? = nil,
                     cursor: (Double, GeckoSimulation) -> CursorInput?) -> [BehaviourState] {
        var states: [BehaviourState] = [sim.state]
        var t = t0
        while t < t0 + seconds {
            t += dt
            sim.step(dt: dt, cursor: cursor(t, sim))
            if states.last != sim.state { states.append(sim.state) }
            check?(sim)
        }
        return states
    }

    private func makeSim(seed: UInt64) -> GeckoSimulation {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500), heading: 0, seed: seed)
        for _ in 0..<30 { sim.step(dt: dt) }
        return sim
    }

    /// Wiggles around `center` (sizes from the snout handled by the caller).
    private func wiggle(_ center: Vec2, _ t: Double) -> CursorInput {
        let p = center + Vec2(cos(3 * t), sin(3 * t)) * 30
        return CursorInput(position: p, velocity: Vec2(-sin(3 * t), cos(3 * t)) * 90)
    }

    func testNoticesThenWatchesWithHeadTowardThePointer() {
        for seed: UInt64 in [1, 2, 3] {
            let sim = makeSim(seed: seed)
            // To the gecko's left, beyond what the neck alone can reach.
            let spot = Vec2(800 + 0.5 * L, 500 + 2.2 * L)
            let states = run(sim, seconds: 4) { t, _ in self.wiggle(spot, t) }
            XCTAssertTrue(states.contains(.notice), "seed \(seed): \(states)")
            XCTAssertTrue(sim.behaviour.attention.isEngaged)
            // Let the pointer rest; within a second the head points at it.
            let still = CursorInput(position: spot, stillTime: 1)
            run(sim, seconds: 1.2, from: 4) { _, _ in still }
            let pose = sim.pose()
            let neck = pose.body[3].point
            let off = abs(pose.heading.signedAngle(to: spot - neck))
            XCTAssertLessThan(off, 0.35, "seed \(seed): head off target by \(off) rad in \(sim.state)")
            XCTAssertTrue(sim.state.isCursorDriven, "seed \(seed): \(sim.state)")
        }
    }

    func testFastFlickMakesItDartAwayThenLookBack() {
        var startles = 0
        for seed: UInt64 in 5...9 {
            let sim = makeSim(seed: seed)
            // A flick sweeping past just in front of the snout at 2750 pt/s.
            var flickStart: Double?
            var startledAt: Vec2?
            var line = 0.0
            let end = { (t: Double) in CursorInput(position: Vec2(800 + 5 * self.L, line), stillTime: t - (flickStart ?? t)) }
            let states = run(sim, seconds: 4, check: { sim in
                if sim.state == .startle && startledAt == nil { startledAt = sim.locomotion.position }
            }) { t, sim in
                if t < 0.5 { return CursorInput(position: Vec2(100, 900), stillTime: 5) }
                if flickStart == nil { flickStart = t; line = sim.locomotion.position.y + 0.4 * self.L }
                let x = sim.locomotion.position.x - 4 * self.L + (t - flickStart!) * 25 * self.L
                if t - flickStart! > 0.36 { return end(t) }
                return CursorInput(position: Vec2(x, line), velocity: Vec2(25 * self.L, 0))
            }
            // Most flicks startle; the rest (by design) are only noticed.
            guard let from = startledAt else {
                XCTAssertTrue(states.contains(.notice), "seed \(seed): ignored the flick: \(states)")
                continue
            }
            startles += 1
            XCTAssertFalse(states.prefix { $0 != .startle }.contains(.notice), "seed \(seed): noticed before the flick")
            XCTAssertGreaterThan(sim.locomotion.position.distance(to: from), 1.2 * L, "seed \(seed): didn't dart away")
            // It ends up looking back at the pointer.
            run(sim, seconds: 3, from: 4) { t, _ in end(t) }
            let pose = sim.pose()
            let off = abs(pose.heading.signedAngle(to: end(0).position - pose.body[3].point))
            XCTAssertLessThan(off, 0.5, "seed \(seed): not looking back (\(sim.state))")
        }
        XCTAssertGreaterThanOrEqual(startles, 3)
    }

    func testStillPointerCloseByLeadsToAPounceThatStopsShort() {
        for seed: UInt64 in [1, 4, 9] {
            let sim = makeSim(seed: seed)
            let spot = Vec2(800 + 1.7 * L, 520)  // in front of the snout
            run(sim, seconds: 2.5) { t, _ in self.wiggle(spot, t) }
            XCTAssertTrue(sim.behaviour.attention.isEngaged, "seed \(seed)")
            var closest = Double.infinity, before = sim.locomotion.position.distance(to: spot)
            let states = run(sim, seconds: 12, from: 2.5, check: { sim in
                if sim.state == .pounce { closest = min(closest, sim.locomotion.position.distance(to: spot)) }
            }) { t, _ in CursorInput(position: spot, stillTime: t - 2.5) }
            XCTAssertTrue(states.contains(.pounce), "seed \(seed): \(states)")
            XCTAssertLessThan(closest, before - 0.2 * L, "seed \(seed): no lunge")
            XCTAssertGreaterThan(closest, 0.08 * L, "seed \(seed): ran into the pointer")
        }
    }

    func testFollowsAMovingPointer() {
        let sim = makeSim(seed: 6)
        // Notice nearby, then the pointer drifts off to the right at a walking pace.
        let states = run(sim, seconds: 9) { t, _ in
            if t < 2 { return self.wiggle(Vec2(800 + 2 * self.L, 500), t) }
            return CursorInput(position: Vec2(800 + 2 * self.L + (t - 2) * 1.5 * self.L, 500), velocity: Vec2(1.5 * self.L, 0))
        }
        XCTAssertTrue(states.contains(.follow), "\(states)")
        XCTAssertGreaterThan(sim.locomotion.position.x, 800 + 3 * L)
    }

    func testLosesInterestAndGoesBackToWandering() {
        let sim = makeSim(seed: 7)
        let spot = Vec2(800 + 1.8 * L, 600)
        run(sim, seconds: 2.5) { t, _ in self.wiggle(spot, t) }
        XCTAssertTrue(sim.behaviour.attention.isEngaged)
        // The pointer keeps twitching nearby now and then; boredom wins in the end.
        var lostAt: Double?
        let states = run(sim, seconds: 150, from: 2.5, check: { sim in
            if lostAt == nil && !sim.behaviour.attention.isEngaged { lostAt = sim.time }
        }) { t, _ in
            let phase = t.truncatingRemainder(dividingBy: 8)
            return phase < 1 ? self.wiggle(spot, t) : CursorInput(position: spot, stillTime: phase - 1)
        }
        XCTAssertNotNil(lostAt, "never got bored: \(states.suffix(10))")
        let normal = states.drop { $0.isCursorDriven || $0 == .idle }
        XCTAssertTrue(normal.contains { [.walk, .run, .look, .climb, .curious, .idle].contains($0) }, "\(states.suffix(12))")
    }

    func testFollowCursorOffIgnoresThePointer() {
        let sim = makeSim(seed: 2)
        sim.followsCursor = false
        let states = run(sim, seconds: 30) { t, _ in self.wiggle(Vec2(800 + 1.5 * self.L, 500), t) }
        XCTAssertTrue(Set(states).isDisjoint(with: BehaviourState.cursorDriven), "\(states)")
        XCTAssertFalse(sim.behaviour.attention.isEngaged)
    }

    /// Long run with a restless scripted pointer (wanders, parks, flicks, leaves
    /// the display): no jumps, stays on the desktop, legs attached, pose never
    /// snaps, and it keeps alternating between cursor play and its own life.
    func testLongRunWithRestlessPointerStaysSmoothAndSafe() {
        let world = World(areas: [Rect(x: 0, y: 0, width: 1440, height: 870), Rect(x: 1440, y: 100, width: 1000, height: 700)])
        let reach = (BodyPlan.upperLimb + BodyPlan.lowerLimb) * L
        for seed: UInt64 in [11, 12] {
            let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(700, 450), seed: seed)
            var lastHead = sim.pose().body[0].point
            var lastToe = sim.pose().toeSpread
            var rng = SeededRandom(seed: seed)
            var p = Vec2(300, 300), v = Vec2.zero, still = 0.0, segment = 0.0
            var mode = 0
            for i in 0..<(60 * 60 * 6) {  // 6 simulated minutes
                segment -= dt
                if segment <= 0 {
                    mode = Int(rng.range(0, 5))
                    segment = mode == 2 ? 0.25 : rng.range(1, 8)
                    let target = mode == 3 ? sim.locomotion.position + Vec2(rng.range(-200, 200), rng.range(-200, 200))
                                           : Vec2(rng.range(0, 2440), rng.range(0, 870))
                    v = (target - p) / segment  // mode 2: a flick
                }
                if mode == 1 { v = .zero }  // parked
                let next = p + v * dt
                still = next == p ? still + dt : 0
                p = next
                let onMain = world.areas[0].contains(p) == world.areas[0].contains(sim.locomotion.position)
                sim.step(dt: dt, cursor: mode == 4 ? nil : CursorInput(position: p, velocity: v, stillTime: still,
                                                                       onSameDisplay: onMain))
                if i % 2 == 0 {
                    let pose = sim.pose()
                    let head = pose.body[0].point
                    XCTAssertLessThan(head.distance(to: lastHead), 30, "jump in \(sim.state)")
                    XCTAssertLessThan(abs(pose.toeSpread - lastToe), 0.25, "toe spread snapped in \(sim.state)")
                    lastHead = head; lastToe = pose.toeSpread
                    XCTAssertTrue(world.contains(sim.locomotion.position, margin: -20), "left the desktop in \(sim.state)")
                    for leg in pose.legs { XCTAssertLessThan(leg.attach.distance(to: leg.foot), reach * 1.6, "\(sim.state)") }
                }
            }
            let entries = sim.behaviour.entries
            XCTAssertGreaterThan(entries[.notice] ?? 0, 0, "seed \(seed)")
            XCTAssertGreaterThan((entries[.walk] ?? 0) + (entries[.run] ?? 0) + (entries[.look] ?? 0), 0, "seed \(seed)")
        }
    }
}
