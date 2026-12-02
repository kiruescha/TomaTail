import XCTest
@testable import GeckoCore

/// The snake: a body that follows its own path, the hunt, and staying on screen.
final class SnakeTests: XCTestCase {
    private let dt = 1.0 / 60
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])

    private func makePet(seed: UInt64 = 1, head: Vec2 = Vec2(600, 500), heading: Double = 0) -> SnakePet {
        let s = SnakePet(length: 110, displays: world.areas, start: head, seed: seed)
        s.place(head: head, heading: heading)
        return s
    }

    private func run(_ s: SnakePet, seconds: Double, cursor: ((Double) -> CursorInput?)? = nil,
                     check: ((SnakePet) -> Void)? = nil) {
        var t = 0.0
        while t < seconds {
            s.update(dt: dt, context: PetContext(cursor: cursor?(t), displays: world.areas))
            check?(s)
            t += dt
        }
    }

    // MARK: Body

    func testBodyKeepsItsLengthAndNeverSlidesSideways() {
        let s = makePet()
        s.force(.glide)
        var prev = s.body.points
        var worstSlide = 0.0
        var worstStretch = 0.0
        run(s, seconds: 8) { s in
            let pts = s.body.points
            let seg = s.body.segment
            for i in 1..<pts.count { worstStretch = max(worstStretch, abs(pts[i].distance(to: pts[i - 1]) - seg) / seg) }
            // Each body point moves along the body, not across it.
            for i in stride(from: SnakePlan.neckJoints + 2, to: pts.count - 2, by: 3) {
                let move = pts[i] - prev[i]
                guard move.length > 0.3 else { continue }
                let along = s.body.forward(at: i)
                worstSlide = max(worstSlide, abs(move.cross(along)) / move.length)
            }
            prev = pts
        }
        XCTAssertLessThan(worstStretch, 0.02, "segments keep their length")
        XCTAssertLessThan(worstSlide, 0.35, "no sideways sliding (sin of the angle off the body's direction)")
    }

    func testGlideIsAnSWave() {
        let s = makePet()
        s.force(.glide)
        run(s, seconds: 4)
        // The body bends both ways (an S), not one big arc.
        let turns = s.body.pathTurns()
        let left = turns.filter { $0 > 0.02 }.count, right = turns.filter { $0 < -0.02 }.count
        XCTAssertGreaterThan(left, 8)
        XCTAssertGreaterThan(right, 8)
    }

    func testCoilsUpCompactly() {
        let s = makePet()
        s.force(.glide)
        run(s, seconds: 2)
        s.force(.coilUp)
        run(s, seconds: 12)
        XCTAssertEqual(s.state, .rest)
        let b = Rect.bounding(s.body.points)!
        XCTAssertLessThan(max(b.width, b.height), 0.45 * s.length, "a tight coil")
    }

    // MARK: Hunt

    func testHuntWrapsSqueezesAndLetsGoWhenThePointerMoves() {
        let s = makePet(head: Vec2(500, 500), heading: 0)
        s.force(.idle)
        let still = Vec2(500 + 1.2 * s.length, 520)
        var moveAt: Double?
        var seen: [SnakeState] = []
        var squeezeStart: Double?
        var wrappedRadius = 0.0
        let script: (Double) -> CursorInput? = { t in
            if let m = moveAt, t > m {
                let p = still + Vec2(300 * (t - m), 0)
                return CursorInput(position: p, velocity: Vec2(300, 0), stillTime: 0)
            }
            return CursorInput(position: still, stillTime: 5 + t)
        }
        var t = 0.0
        run(s, seconds: 30, cursor: { tt in t = tt; return script(tt) }) { s in
            if seen.last != s.state { seen.append(s.state) }
            if s.state == .squeeze, squeezeStart == nil { squeezeStart = t }
            if let q = squeezeStart, moveAt == nil, t > q + 4 {
                moveAt = t
                let hole = still + s.tuning.cursorCentre
                wrappedRadius = s.body.points.prefix(Int(Double(s.body.count) * 0.6))
                    .map { $0.distance(to: hole) }.reduce(0, +) / (Double(s.body.count) * 0.6)
            }
        }
        for st in [SnakeState.notice, .windup, .strike, .wrap, .squeeze, .release, .glide] {
            XCTAssertTrue(seen.contains(st), "went through \(st): \(seen)")
        }
        XCTAssertLessThan(wrappedRadius, 0.25 * s.length, "the front of the body lay around the pointer")
    }

    func testReleaseHasNoJumps() {
        let s = makePet(head: Vec2(500, 500))
        s.force(.idle)
        let still = Vec2(500 + 1.0 * s.length, 480)
        var moved = false
        var worst = 0.0
        var prev = s.body.points
        var t = 0.0
        run(s, seconds: 26, cursor: { tt in
            t = tt
            return moved ? CursorInput(position: still + Vec2(200, 0), velocity: .zero, stillTime: 0.05)
                         : CursorInput(position: still, stillTime: 5 + tt)
        }) { s in
            if s.state == .squeeze && t > 12 { moved = true }
            if [.release, .squeeze].contains(s.state) {
                for (a, b) in zip(prev, s.body.points) { worst = max(worst, a.distance(to: b)) }
            }
            prev = s.body.points
        }
        XCTAssertTrue(moved)
        // At 60 fps no point moves more than ~2 body lengths per second while letting go.
        XCTAssertLessThan(worst, 2.2 * s.length / 60)
    }

    func testRushingPointerMakesItDefend() {
        let s = makePet(head: Vec2(600, 500), heading: 0)
        s.force(.idle)
        run(s, seconds: 0.5)
        var defended = false
        run(s, seconds: 1, cursor: { t in
            let p = Vec2(600 + 260 - 1500 * t, 500)
            return CursorInput(position: p, velocity: Vec2(-1500, 0), stillTime: 0)
        }) { if $0.state == .defend { defended = true } }
        XCTAssertTrue(defended)
    }

    func testNapsAfterManyHunts() {
        let s = makePet(head: Vec2(500, 500))
        s.tuning.huntsBeforeNap = 1
        s.force(.idle)
        let still = Vec2(500 + 1.1 * s.length, 500)
        var phase = 0  // 0 still, 1 moved
        var phaseStart = 0.0
        var t = 0.0
        var napped = false
        run(s, seconds: 40, cursor: { tt in
            t = tt
            return phase == 0 ? CursorInput(position: still, stillTime: 5 + tt - phaseStart)
                              : CursorInput(position: still + Vec2(400, 300), stillTime: tt - phaseStart)
        }) { s in
            if phase == 0, s.state == .squeeze { phase = 1; phaseStart = t }
            if s.statusLabel.contains("tired") { napped = true }
        }
        XCTAssertTrue(napped)
    }

    // MARK: Screen

    func testStaysOnScreen() {
        for seed in [UInt64(1), 7, 42] {
            let s = makePet(seed: seed, head: Vec2(300, 300), heading: .pi)
            s.force(.glide)
            var worst = 0.0
            run(s, seconds: 180) { s in
                if !self.world.contains(s.head) {
                    worst = max(worst, self.world.nearestValidPoint(to: s.head, margin: 0).distance(to: s.head))
                }
            }
            XCTAssertLessThan(worst, 0.1 * s.length, "seed \(seed)")
        }
    }

    func testPaintsWithoutNaNs() {
        let s = makePet()
        s.force(.glide)
        run(s, seconds: 3)
        let pose = s.makePose()
        XCTAssertTrue(pose.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        let b = pose.bounds
        XCTAssertTrue(b.width.isFinite && b.width > 0)
    }
}
