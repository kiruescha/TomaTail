import XCTest
@testable import GeckoCore

final class CorgiTests: XCTestCase {
    private func corgi(den: Bool = false, seed: UInt64 = 5) -> CorgiPet {
        let area = den ? Rect(x: 0, y: 0, width: 350, height: 240) : Rect(x: 0, y: 0, width: 1400, height: 900)
        let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [area.insetBy(6)]),
                                  start: area.center, heading: 0.4, seed: seed)
        let c = CorgiPet(simulation: sim, seed: seed)
        if den {
            let L = c.simulation.settings.length
            c.furnishDen(bowl: Vec2(area.maxX - 0.7 * L, area.minY + 0.6 * L), toy: Vec2(area.minX + L, area.minY + L))
        }
        return c
    }

    private func run(_ c: CorgiPet, _ seconds: Double, cursor: ((Double) -> CursorInput?)? = nil, until: (() -> Bool)? = nil) {
        var t = 0.0
        while t < seconds {
            c.update(dt: 1.0 / 60, context: PetContext(cursor: cursor?(t)))
            t += 1.0 / 60
            if until?() == true { return }
        }
    }

    /// A pointer going round and round near `centre`.
    private func circling(_ centre: Vec2, radius: Double, speed: Double = 2.5) -> (Double) -> CursorInput? {
        { t in
            let a = t * speed
            return CursorInput(position: centre + Vec2.fromAngle(a) * radius,
                               velocity: Vec2.fromAngle(a + .pi / 2) * (radius * speed), stillTime: 0)
        }
    }

    func testNoLizardMovesAndHisOwnSize() {
        let c = corgi()
        XCTAssertEqual(c.simulation.behaviour.excludedStates, [.fall, .climb])
        XCTAssertFalse(c.simulation.followsCursor, "he decides about the pointer himself")
        XCTAssertEqual(c.simulation.settings.length, 110 * c.tuning.lengthFactor, accuracy: 1e-9)
        run(c, 300)
        XCTAssertNil(c.simulation.behaviour.entries[.fall])
        XCTAssertNil(c.simulation.behaviour.entries[.climb])
    }

    func testLyingDownIsAMovementChestFirstThenRumpThenHindLegs() {
        let c = corgi()
        c.lieDownNow()
        run(c, 1.0 / 60)
        var frontLeads = false, firstHindAhead = false
        var last = c.look
        var biggestJump = 0.0
        for _ in 0..<(3 * 60) {
            run(c, 1.0 / 60)
            let l = c.look
            if l.restFront > l.restRear + 0.2 { frontLeads = true }
            if abs(l.legOut[2] - l.legOut[3]) > 0.2 { firstHindAhead = true }
            biggestJump = max(biggestJump, abs(l.restFront - last.restFront), abs(l.restRear - last.restRear),
                              abs(l.legOut[2] - last.legOut[2]), abs(l.legOut[0] - last.legOut[0]))
            last = l
        }
        XCTAssertEqual(c.look.rest, 1, accuracy: 1e-3, "lies flat (frog pose)")
        XCTAssertEqual(c.look.legOut, [1, 1, 1, 1])
        XCTAssertTrue(frontLeads, "the chest goes down before the rump")
        XCTAssertTrue(firstHindAhead, "one hind leg slides out before the other")
        XCTAssertLessThan(biggestJump, 0.1, "no snapping from one pose to the other")
    }

    func testLyingHeStaysPutWhateverThePointerDoes() {
        let c = corgi()
        c.sleepNow()
        run(c, 0.5)
        let centre = c.mammalPose.centre.map(\.point)
        let start = c.simulation.locomotion.position
        // The pointer sweeps around him (not close enough to wake him often).
        run(c, 8, cursor: circling(start + Vec2(0, 30), radius: 400, speed: 1.2)) { c.activityNow != .nap }
        if c.activityNow == .nap {
            XCTAssertLessThan(c.simulation.locomotion.position.distance(to: start), 0.5)
            for (a, b) in zip(centre, c.mammalPose.centre.map(\.point)) { XCTAssertLessThan(a.distance(to: b), 0.5) }
        }
        // Awake and lying flat, he only turns his head.
        let s = corgi(seed: 9)
        s.lieDownNow()
        run(s, 2)
        XCTAssertEqual(s.posture.to, .sploot)
        let p0 = s.simulation.locomotion.position
        var moved = 0.0
        run(s, 6, cursor: { t in CursorInput(position: p0 + Vec2(300 * cos(t), 200), velocity: Vec2(-300 * sin(t), 0), stillTime: 0) }) {
            s.posture.to != .sploot
        }
        moved = s.simulation.locomotion.position.distance(to: p0)
        if s.posture.to == .sploot { XCTAssertLessThan(moved, 0.5, "no sliding while lying") }
    }

    func testGetsUpBeforeWalkingOff() {
        let c = corgi()
        c.sleepNow()
        run(c, 0.3)
        let start = c.simulation.locomotion.position
        c.zoomiesNow()  // snaps up: use a real get-up instead
        let d = corgi(seed: 7)
        d.sleepNow()
        run(d, 0.3)
        let p0 = d.simulation.locomotion.position
        d.getUpNow()
        run(d, 0.4)
        XCTAssertGreaterThan(d.look.rest, 0.2, "still getting up")
        XCTAssertLessThan(d.simulation.locomotion.position.distance(to: p0), 0.5, "doesn't move off while getting up")
        run(d, 3)
        XCTAssertEqual(d.look.rest, 0, accuracy: 1e-3)
        _ = start
    }

    func testRumpWigglesAtAWalkAndHardlyAtAGallop() {
        func sideSwing(pace: Double, run runIt: Bool) -> Double {
            let c = corgi()
            let far = c.simulation.locomotion.position + Vec2.fromAngle(0.4) * 690
            c.goTo(far, pace: pace, run: runIt)
            run(c, 1.6)  // up to speed (he eases into it), not yet slowing down
            var sides: [Double] = []
            for _ in 0..<60 {
                run(c, 1.0 / 60)
                let p = c.mammalPose
                let neck = p.frame(at: 0.2).point, mid = p.frame(at: 0.5).point, rump = p.frame(at: 1).point
                sides.append((mid - neck).normalized().cross(rump - mid) / p.length)
            }
            return sides.max()! - sides.min()!
        }
        let walk = sideSwing(pace: 1.25, run: false)
        let gallop = sideSwing(pace: 2.9, run: true)
        XCTAssertGreaterThan(walk, 0.03, "a clear waddle at a walk")
        XCTAssertLessThan(gallop, walk * 0.45, "a steadier back at a gallop")
    }

    func testBreathesSlowerAsleep() {
        func breathsPerTenSeconds(_ c: CorgiPet) -> Int {
            var n = 0, last = c.look.breath
            for _ in 0..<600 {
                run(c, 1.0 / 60)
                if last < 0, c.look.breath >= 0 { n += 1 }
                last = c.look.breath
            }
            return n
        }
        let awake = corgi()
        run(awake, 3)
        let asleep = corgi()
        asleep.sleepNow()
        run(asleep, 3)
        XCTAssertGreaterThan(breathsPerTenSeconds(awake), breathsPerTenSeconds(asleep))
    }

    func testLapsFromTheBowlAndTheWaterGoesDown() {
        let c = corgi(den: true)
        c.fillBowl(0.8)
        c.thirsty = true
        run(c, 25) { !c.thirsty }
        XCTAssertFalse(c.thirsty, "had a drink")
        XCTAssertLessThan(c.den!.water, 0.65)
        XCTAssertGreaterThan(c.laps, 5)
    }

    func testSnoresAndDreamsAsleepInTheDen() {
        let c = corgi(den: true)
        c.sleepNow()
        var twitched = false
        for _ in 0..<(20 * 60) {
            run(c, 1.0 / 60)
            if c.activityNow != .nap { c.sleepNow() }
            if c.look.twitch.contains(where: { abs($0) > 0.05 }) { twitched = true }
        }
        XCTAssertGreaterThanOrEqual(c.snores, 3)
        XCTAssertTrue(twitched, "paws twitch in his sleep")
    }

    func testZoomiesRunALapAndEndInASploot() {
        let c = corgi()
        c.zoomiesNow()
        run(c, 1.5)
        XCTAssertTrue(c.zooming)
        XCTAssertEqual(c.statusLabel, "zoomies")
        run(c, 25) { !c.zooming }
        XCTAssertFalse(c.zooming)
        XCTAssertEqual(c.posture.to, .sploot, "lies flat to cool down after")
    }

    /// Kirill: he must not follow the pointer all over the screen.
    func testDoesNotChaseThePointerAcrossTheScreen() {
        for seed: UInt64 in [3, 11, 21] {
            let c = corgi(seed: seed)
            c.needs.energy = 0.95
            c.needs.boredom = 0.9
            let L = c.simulation.settings.length
            // A pointer sweeping back and forth across the whole screen.
            var near = 0, frames = 0
            run(c, 120, cursor: { t in
                let p = Vec2(700 + 600 * sin(t * 0.5), 450 + 380 * sin(t * 0.37))
                return CursorInput(position: p, velocity: Vec2(300 * cos(t * 0.5), 140 * cos(t * 0.37)), stillTime: 0)
            }) {
                frames += 1
                let t = Double(frames) / 60
                let p = Vec2(700 + 600 * sin(t * 0.5), 450 + 380 * sin(t * 0.37))
                if c.head.distance(to: p) < 2 * L { near += 1 }
                return false
            }
            XCTAssertLessThan(Double(near) / Double(frames), 0.1, "seed \(seed): he keeps to himself")
        }
    }

    /// Smooth, not clunky: few stops, eased speed changes, curved turns,
    /// and not a new activity every few seconds.
    func testMovesSmoothly() {
        let c = corgi(seed: 5)
        let L = c.simulation.settings.length
        var lastSpeed = 0.0, jerks = 0, stops = 0, moving = false, switches = 0
        var last = c.activityNow
        let seconds = 180.0
        var lastDir = c.bodyDirection, sharpTurns = 0
        run(c, seconds) {
            let sp = c.simulation.locomotion.speed
            if abs(sp - lastSpeed) > 0.12 * L { jerks += 1 }  // (the last creep to a halt is fine)
            if moving, sp < 0.05 * L { stops += 1 }
            moving = sp > 0.05 * L
            lastSpeed = sp
            if abs(lastDir.signedAngle(to: c.bodyDirection)) * 60 > 2.6 { sharpTurns += 1 }
            lastDir = c.bodyDirection
            if c.activityNow != last { switches += 1; last = c.activityNow }
            return false
        }
        XCTAssertEqual(jerks, 0, "speed eases in and out")
        XCTAssertLessThan(Double(stops) / (seconds / 60), 6, "few stops a minute")
        XCTAssertLessThan(Double(switches) / (seconds / 60), 6, "not restless")
        XCTAssertLessThan(sharpTurns, 10, "turns in curves")
    }

    func testBodyAndHeadStayWithinLimitsWhileThePointerDartsAround() {
        let c = corgi(seed: 3)
        c.needs.energy = 0.9
        c.needs.boredom = 0.8
        let L = c.simulation.settings.length
        let home = c.simulation.locomotion.position
        var worstBend = 0.0, worstHead = 0.0
        run(c, 40, cursor: { t in
            // Zig-zags right around him.
            let p = home + Vec2(180 * sin(t * 3.1), 140 * sin(t * 4.7))
            return CursorInput(position: p, velocity: Vec2(560 * cos(t * 3.1), 650 * cos(t * 4.7)), stillTime: 0)
        }) {
            let p = c.mammalPose
            let neck = p.frame(at: 0.2).point, mid = p.frame(at: 0.55).point, rump = p.frame(at: 1).point
            if abs(c.look.curl) < 0.01 {
                worstBend = max(worstBend, abs((mid - neck).signedAngle(to: rump - mid)))
            }
            let body = (neck - mid).normalized()
            worstHead = max(worstHead, abs(body.signedAngle(to: p.headDirection)))
            return false
        }
        XCTAssertLessThan(worstBend, c.tuning.maxBend + 0.2, "the back bends only so far")
        XCTAssertLessThan(worstHead, c.tuning.headLimit + 0.25, "the head stays within the neck's reach")
        _ = L
    }

    func testTiredHeNapsAndRecovers() {
        let c = corgi(seed: 21)
        c.needs.energy = 0.05
        c.needs.curiosity = 0
        var napped = false
        run(c, 60) { napped = napped || c.activityNow == .nap; return napped }
        XCTAssertTrue(napped, "worn out, he takes a nap")
        let before = c.needs.energy
        run(c, 20)
        XCTAssertGreaterThan(c.needs.energy, before)
    }

    func testStaysOnScreen() {
        let c = corgi()
        let area = c.simulation.world.areas[0]
        for _ in 0..<(120 * 60) {
            c.update(dt: 1.0 / 60, context: PetContext())
            for p in c.mammalPose.centre.map(\.point) {
                XCTAssertTrue(area.insetBy(-0.3 * c.simulation.settings.length).contains(p))
            }
        }
    }

    // MARK: Painted body

    private let leoDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Art/PaintedPets/leo/mesh")

    /// Leo's painting, sizes from the PNG headers (no pixels needed).
    private func leoRig() throws -> MammalRig {
        let rig = MammalRig.load(from: leoDir, poses: ["walk", "rest"]) { url in
            guard let d = try? Data(contentsOf: url), d.count > 24 else { return nil }
            func be32(_ o: Int) -> Int { d[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } }
            return PetImage(width: be32(16), height: be32(20), backing: NSNull())
        }
        return try XCTUnwrap(rig, "Art/PaintedPets/leo/mesh should load")
    }

    /// How long the painted body is: along the middle of the body strip.
    private func paintedBodyLength(_ c: CorgiPet, _ rig: MammalRig) -> Double? {
        guard let painter = c.meshPainter else { return nil }
        let bodies = [rig.walk.body] + (rig.rest.map { [$0.body] } ?? [])
        let strips = painter.layout(c.mammalPose).meshes.filter { m in bodies.contains { $0 === m.image } && m.opacity > 0.5 }
        guard let strip = strips.first else { return nil }
        let mid = stride(from: 2, to: strip.positions.count, by: 5).map { strip.positions[$0] }
        return zip(mid, mid.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// Kirill: no squashed, shortened body when the pointer is near him (it
    /// was a sit). Whatever he does — herding, watching a still pointer,
    /// lying down, bringing his toy — the body keeps its length.
    func testTheBodyNeverGetsSquashedShorter() throws {
        let rig = try leoRig()
        CorgiPet.paintedRig = rig
        defer { CorgiPet.paintedRig = nil }

        func check(_ c: CorgiPet, _ seconds: Double, cursor: ((Double) -> CursorInput?)? = nil, _ what: String) throws {
            run(c, 1.0 / 60)
            let full = try XCTUnwrap(paintedBodyLength(c, rig))
            var shortest = full, at = ""
            run(c, seconds, cursor: cursor) {
                if let l = self.paintedBodyLength(c, rig), l < shortest { shortest = l; at = c.statusLabel }
                return false
            }
            XCTAssertGreaterThan(shortest / full, 0.95, "\(what): body \(Int(100 * shortest / full))% long while \(at)")
        }

        // The pointer darting about near him, then stopping close by.
        let c = corgi(seed: 3)
        c.needs.energy = 0.9
        c.needs.boredom = 0.8
        let home = c.simulation.locomotion.position
        try check(c, 50, cursor: { t in
            if t < 20 {
                let p = home + Vec2(180 * sin(t * 2.1), 140 * sin(t * 2.9))
                return CursorInput(position: p, velocity: Vec2(380 * cos(t * 2.1), 400 * cos(t * 2.9)), stillTime: 0)
            }
            return CursorInput(position: home + Vec2(180 * sin(42), 140 * sin(58)), stillTime: t - 20)
        }, "pointer near")
        // Told to watch: he stands and turns his head; no sit.
        let w = corgi(seed: 9)
        try check(w, 12, cursor: { _ in CursorInput(position: w.head + Vec2(160, 90), stillTime: 3) }, "watching")
        // Lying down and getting up again.
        let l = corgi(seed: 4)
        l.lieDownNow()
        try check(l, 4, "lying down")
        l.getUpNow()
        try check(l, 3, "getting up")
        // At home: bringing the toy and waiting with it.
        let d = corgi(den: true, seed: 12)
        d.needs.boredom = 0.9
        try check(d, 60, "in the den")
    }
}

