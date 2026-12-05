import XCTest
@testable import GeckoCore

/// The chameleon: colours that blend but never disappear, and the body
/// language it adds on top of the gecko's simulation.
final class ChameleonTests: XCTestCase {
    private let L = 110.0
    private let dt = 1.0 / 60
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])

    private func makePet(seed: UInt64 = 1) -> ChameleonPet {
        ChameleonPet(simulation: GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500),
                                                 heading: 0, seed: seed), seed: seed)
    }

    private func run(_ pet: ChameleonPet, seconds: Double, background: RGBA? = nil,
                     cursor: ((Double) -> CursorInput?)? = nil, check: ((ChameleonPet) -> Void)? = nil) {
        var t = 0.0
        while t < seconds {
            pet.update(dt: dt, context: PetContext(cursor: cursor?(t), displays: world.areas, background: background))
            check?(pet)
            t += dt
        }
    }

    // MARK: Colour

    private let backgrounds: [RGBA] = [
        RGBA(1, 1, 1), RGBA(0, 0, 0), RGBA(0.15, 0.16, 0.18), RGBA(0.93, 0.93, 0.91), RGBA(0.5, 0.5, 0.5),
        RGBA(0.52, 0.72, 0.40), RGBA(0.2, 0.45, 0.85), RGBA(0.95, 0.58, 0.28), RGBA(0.9, 0.1, 0.1),
        RGBA(1, 1, 0), RGBA(0.26, 0.17, 0.40), RGBA(0.86, 0.62, 0.74), RGBA(0.45, 0.70, 0.40),
    ]

    func testBlendsButStaysVisibleOnEveryBackground() {
        for bg in backgrounds {
            for stress in [0.0, 1.0] {
                for pale in [0.0, 1.0] {
                    for blend in [ChameleonColour.tuning.blend, ChameleonColour.tuning.hidingBlend] {
                        let p = ChameleonColour.palette(background: bg, blend: blend, stress: stress, pale: pale)
                        let d = OKLab(p.body).distance(to: OKLab(bg))
                        XCTAssertGreaterThan(d, 0.12, "body vanished on \(bg) (stress \(stress), pale \(pale), blend \(blend))")
                        // The markings stay distinct from the body.
                        XCTAssertGreaterThan(OKLab(p.markings).distance(to: OKLab(p.body)), 0.08, "markings on \(bg)")
                    }
                }
            }
        }
    }

    func testMovesTowardTheBackground() {
        let own = OKLab(ChameleonPalette.base.body)
        for bg in [RGBA(0.2, 0.45, 0.85), RGBA(0.95, 0.58, 0.28), RGBA(0.26, 0.17, 0.40), RGBA(1, 1, 1)] {
            let adapted = OKLab(ChameleonColour.palette(background: bg).body)
            // Closer, but never closer than the contrast floor.
            XCTAssertLessThan(adapted.distance(to: OKLab(bg)), own.distance(to: OKLab(bg)) - 0.02, "\(bg)")
        }
    }

    func testOKLabRoundTrip() {
        for c in backgrounds {
            let back = OKLab(c).rgba
            XCTAssertEqual(back.r, c.r, accuracy: 0.002)
            XCTAssertEqual(back.g, c.g, accuracy: 0.002)
            XCTAssertEqual(back.b, c.b, accuracy: 0.002)
        }
    }

    func testColourChangesAsAWaveFromHeadToTail() {
        let pet = makePet()
        pet.simulation.force(.idle)
        let blue = RGBA(0.2, 0.45, 0.85)
        var fronts: [Double] = []
        run(pet, seconds: 4.5, background: blue) { p in if p.look.waveFront <= 1.1 { fronts.append(p.look.waveFront) } }
        XCTAssertLessThan(OKLab(pet.adaptedTo ?? RGBA(0, 0, 0)).distance(to: OKLab(blue)), 0.001)
        XCTAssertFalse(fronts.isEmpty, "no wave")
        XCTAssertEqual(fronts, fronts.sorted(), "the wave runs from head to tail")
        XCTAssertGreaterThan(Double(fronts.count) * dt, 1.4, "too quick")
        XCTAssertLessThan(Double(fronts.count) * dt, 3.1, "too slow")
        XCTAssertEqual(pet.look.waveFront, 2, "the wave finished")
    }

    func testIgnoresAFlickeringBackground() {
        let pet = makePet()
        var t = 0.0
        while t < 3 {
            let bg = Int(t * 30) % 2 == 0 ? RGBA(1, 1, 1) : RGBA(0, 0, 0)
            pet.update(dt: dt, context: PetContext(displays: world.areas, background: bg))
            t += dt
        }
        XCTAssertNil(pet.adaptedTo, "followed a colour that never held still")
    }

    /// Kirill: it changed colour too often (looked buggy). Backgrounds that
    /// each hold for a couple of seconds, and ones that differ only a little,
    /// give at most one change every few seconds.
    func testChangesColourCalmlyNotEveryFewSeconds() {
        let pet = makePet()
        let colours = [RGBA(0.2, 0.45, 0.85), RGBA(0.95, 0.58, 0.28), RGBA(0.15, 0.16, 0.18), RGBA(0.93, 0.93, 0.91)]
        var changes: [Double] = []
        var last = pet.adaptedTo
        var t = 0.0
        while t < 40 {
            // A new, clearly different background every 1.8 s.
            let bg = colours[Int(t / 1.8) % colours.count]
            pet.update(dt: dt, context: PetContext(displays: world.areas, background: bg))
            if pet.adaptedTo != last { changes.append(t); last = pet.adaptedTo }
            t += dt
        }
        XCTAssertGreaterThan(changes.count, 2, "it still follows what it sits on")
        for (a, b) in zip(changes, changes.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, 4.9) }
        // A slightly different shade doesn't count as a new background.
        let calm = makePet(seed: 2)
        run(calm, seconds: 3, background: RGBA(0.5, 0.5, 0.5))
        let before = calm.adaptedTo
        run(calm, seconds: 8, background: RGBA(0.53, 0.52, 0.5))
        XCTAssertEqual(calm.adaptedTo, before)
    }

    // MARK: Body language

    func testSlowerThanTheGecko() {
        let pet = makePet(seed: 3)
        var fastest = 0.0
        run(pet, seconds: 60) { fastest = max(fastest, $0.simulation.locomotion.speed) }
        XCTAssertGreaterThan(fastest, 0.1 * L, "never moved")
        XCTAssertLessThan(fastest, 2.2 * L, "runs like a gecko")
    }

    func testTailRollsUpAtRest() {
        let pet = makePet(seed: 2)
        var curled = 0.0, uncurled = 1.0
        run(pet, seconds: 90) { p in
            curled = max(curled, p.look.tailCurl)
            if p.simulation.locomotion.speed > 0.3 * self.L { uncurled = min(uncurled, p.look.tailCurl) }
        }
        XCTAssertGreaterThan(curled, 0.9)
        XCTAssertLessThan(uncurled, 0.5, "walks with its tail rolled up")
    }

    func testStillPointerGetsTheTongueNotALunge() {
        for seed: UInt64 in [1, 4] {
            let pet = makePet(seed: seed)
            run(pet, seconds: 0.5)
            let spot = Vec2(800 + 1.7 * L, 500)
            run(pet, seconds: 2.5) { t in
                let p = spot + Vec2(cos(3 * t), sin(3 * t)) * 30
                return CursorInput(position: p, velocity: Vec2(-sin(3 * t), cos(3 * t)) * 90)
            }
            let start = pet.simulation.locomotion.position
            var tongue = 0.0, moved = 0.0, sawPounce = false
            run(pet, seconds: 14, cursor: { t in CursorInput(position: spot, stillTime: t + 0.5) }) { p in
                if p.simulation.state == .pounce {
                    sawPounce = true
                    moved = max(moved, p.simulation.locomotion.position.distance(to: start))
                }
                tongue = max(tongue, p.look.tongueOut)
            }
            XCTAssertTrue(sawPounce, "seed \(seed)")
            XCTAssertGreaterThan(tongue, 0.95, "seed \(seed): no tongue")
            XCTAssertLessThan(moved, 1.5 * L, "seed \(seed): lunged")
        }
    }

    func testCatchesFliesOnItsOwn() {
        let pet = makePet(seed: 7)
        var shots = 0, wasOut = false, sawFly = false
        run(pet, seconds: 180) { p in
            if p.look.fly != nil { sawFly = true }
            let out = p.look.tongueOut > 0.9
            if out && !wasOut { shots += 1 }
            wasOut = out
        }
        XCTAssertTrue(sawFly)
        XCTAssertGreaterThanOrEqual(shots, 3, "hardly uses its tongue")
    }

    func testStartleFlashesDarker() {
        let pet = makePet()
        let white = RGBA(1, 1, 1)
        pet.adapt(to: white, instantly: true)
        run(pet, seconds: 0.5, background: white)
        let calm = OKLab(pet.look.palette.body).L
        pet.simulation.force(.startle)
        run(pet, seconds: 0.3, background: white)
        XCTAssertLessThan(OKLab(pet.look.palette.body).L, calm - 0.1)
        run(pet, seconds: 5, background: white)
        XCTAssertEqual(OKLab(pet.look.palette.body).L, calm, accuracy: 0.03, "calmed down")
    }

    func testStaysOnScreenAndDrawable() {
        let pet = makePet(seed: 5)
        run(pet, seconds: 120) { p in
            let b = p.layers[0].bounds
            XCTAssertTrue(b.width.isFinite && b.height.isFinite)
            XCTAssertLessThan(max(b.width, b.height), 5 * self.L)
            XCTAssertTrue(self.world.areas[0].insetBy(-0.3 * self.L).contains(p.focus))
        }
    }
}
