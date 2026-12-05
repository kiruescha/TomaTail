import XCTest
@testable import GeckoCore

final class CorgiTests: XCTestCase {
    private func corgi(den: Bool = false, seed: UInt64 = 5) -> CorgiPet {
        let area = den ? Rect(x: 0, y: 0, width: 350, height: 240) : Rect(x: 0, y: 0, width: 1400, height: 900)
        let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [area.insetBy(6)]),
                                  start: area.center, heading: 0.4, seed: seed)
        let c = CorgiPet(simulation: sim, seed: seed)
        c.followsCursor = false
        if den {
            let L = c.simulation.settings.length
            c.furnishDen(bowl: Vec2(area.maxX - 0.7 * L, area.minY + 0.6 * L), toy: Vec2(area.minX + L, area.minY + L))
        }
        return c
    }

    private func run(_ c: CorgiPet, _ seconds: Double, until: (() -> Bool)? = nil) {
        var t = 0.0
        while t < seconds {
            c.update(dt: 1.0 / 60, context: PetContext())
            t += 1.0 / 60
            if until?() == true { return }
        }
    }

    func testNoLizardMovesAndLongerRests() {
        let c = corgi()
        XCTAssertEqual(c.simulation.behaviour.excludedStates, [.fall, .climb])
        XCTAssertGreaterThan(c.simulation.behaviour.restFactor, 1)
        // Its own size: snout to rump a little shorter than the size setting.
        XCTAssertEqual(c.simulation.settings.length, 110 * c.tuning.lengthFactor, accuracy: 1e-9)
        run(c, 300)
        XCTAssertNil(c.simulation.behaviour.entries[.fall])
        XCTAssertNil(c.simulation.behaviour.entries[.climb])
    }

    func testLiesDownToRestAndGetsUpBeforeWalkingOff() {
        let c = corgi()
        c.simulation.rest(20)
        run(c, 4)
        XCTAssertEqual(c.look.rest, 1, accuracy: 1e-6, "lies flat (frog pose) during a long rest")
        let start = c.simulation.locomotion.position
        c.simulation.force(.walk)
        // While getting up he doesn't move off yet.
        run(c, 0.25)
        XCTAssertGreaterThan(c.look.rest, 0.05)
        XCTAssertLessThan(c.simulation.locomotion.position.distance(to: start), 0.08 * c.simulation.settings.length)
        run(c, 2)
        XCTAssertEqual(c.look.rest, 0, accuracy: 1e-6)
        XCTAssertGreaterThan(c.simulation.locomotion.position.distance(to: start), 0.2 * c.simulation.settings.length)
    }

    func testRumpWigglesSideToSideWhileWalking() {
        let c = corgi()
        c.simulation.force(.walk)
        run(c, 0.8)
        var sides: [Double] = []
        for _ in 0..<90 {
            run(c, 1.0 / 60)
            if c.simulation.state != .walk { c.simulation.force(.walk) }
            let p = c.mammalPose
            let neck = p.frame(at: 0.2).point, mid = p.frame(at: 0.5).point, rump = p.frame(at: 1).point
            sides.append((mid - neck).normalized().cross(rump - mid) / p.length)
        }
        XCTAssertGreaterThan(sides.max()!, 0.01)
        XCTAssertLessThan(sides.min()!, -0.01)
        XCTAssertGreaterThan(c.look.legLift.max()!, 0.3, "steps")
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
        awake.simulation.rest(30)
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
        run(c, 20) { !c.thirsty }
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
            if c.simulation.state != .sleep { c.sleepNow() }
            if c.look.twitch.contains(where: { abs($0) > 0.05 }) { twitched = true }
        }
        XCTAssertGreaterThanOrEqual(c.snores, 3)
        XCTAssertTrue(twitched, "paws twitch in his sleep")
    }

    func testZoomiesRunALapAndEnd() {
        let c = corgi()
        c.zoomiesNow()
        run(c, 1)
        XCTAssertTrue(c.zooming)
        XCTAssertEqual(c.statusLabel, "zoomies")
        run(c, 25) { !c.zooming }
        XCTAssertFalse(c.zooming)
    }

    func testStaysOnScreen() {
        let c = corgi()
        let area = c.simulation.world.areas[0]
        for _ in 0..<(120 * 60) {
            c.update(dt: 1.0 / 60, context: PetContext())
            for p in c.mammalPose.centre.map(\.point) {
                XCTAssertTrue(area.insetBy(-0.15 * c.simulation.settings.length).contains(p))
            }
        }
    }
}
