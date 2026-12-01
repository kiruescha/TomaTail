import XCTest
@testable import GeckoCore

final class SpiderTests: XCTestCase {
    let desk = Rect(x: 0, y: 0, width: 1600, height: 1000)

    func run(_ pet: SpiderPet, _ seconds: Double, scene: DesktopScene? = nil,
             cursor: ((Double) -> CursorInput?)? = nil, until: (() -> Bool)? = nil) {
        var t = 0.0
        while t < seconds {
            pet.update(dt: 1.0 / 60, context: PetContext(cursor: cursor?(t), scene: scene, displays: [desk]))
            t += 1.0 / 60
            if until?() == true { return }
        }
    }

    func readySpider(seed: UInt64 = 5, scene: DesktopScene? = nil) -> SpiderPet {
        let pet = SpiderPet(length: 110, displays: [desk], start: desk.center, seed: seed)
        run(pet, 0.05, scene: scene)
        pet.finishWebInstantly()
        run(pet, 1, scene: scene)
        return pet
    }

    func testTetrapodGroups() {
        let gait = SpiderGait(feet: Array(repeating: .zero, count: 8))
        // L1, R2, L3, R4 together; R1, L2, R3, L4 together.
        XCTAssertEqual([0, 5, 2, 7].map { gait.legs[$0].group }, [0, 0, 0, 0])
        XCTAssertEqual([4, 1, 6, 3].map { gait.legs[$0].group }, [1, 1, 1, 1])
    }

    func testBuildsAWebInTwoToFourMinutesThenWaitsInTheHub() {
        let pet = SpiderPet(length: 110, displays: [desk], start: desk.center, seed: 7)
        var states: [SpiderState] = [pet.state]
        run(pet, 300, until: {
            if states.last != pet.state { states.append(pet.state) }
            return pet.state == .waiting
        })
        XCTAssertEqual(states, [.walkToCorner, .building, .waiting])
        let built = try! XCTUnwrap(pet.lastBuildDuration)
        XCTAssertTrue((120...240).contains(built), "built in \(built) s")
        XCTAssertTrue(pet.webComplete)
        XCTAssertLessThan(pet.position.distance(to: pet.hubPosition!), 1)
        // In a screen corner.
        XCTAssertTrue(pet.site!.key.hasPrefix("screen"))
    }

    func testFastBuildFlag() {
        let pet = SpiderPet(length: 110, displays: [desk], start: desk.center, seed: 7, buildSpeed: 8)
        run(pet, 150, until: { pet.state == .waiting })
        XCTAssertEqual(pet.state, .waiting)
        print("fast build took \(pet.lastBuildDuration ?? -1) s")
        XCTAssertLessThan(pet.lastBuildDuration ?? 999, 100)
    }

    func testWalksOnlyAlongStrandsOnceTheWebIsUp() {
        let pet = readySpider()
        let web = pet.web!
        var worst = 0.0
        // Small damage: it walks out along the strands to fix it.
        let s = web.strands.indices.first { web.strands[$0].kind == .spiral && web.strands[$0].isIntact }!
        web.cut(s)
        run(pet, 60) {
            // Laying silk across a gap is the one time it is off the strands.
            guard pet.state == .maintenance || pet.state == .waiting, !pet.isLayingSilk else { return false }
            let d = web.visibleStrands().map { Geometry.distance(from: pet.position, toSegment: $0.a, $0.b) }.min() ?? 0
            worst = max(worst, d)
            return false
        }
        XCTAssertGreaterThan(pet.entries[.maintenance] ?? 0, 0, "went to repair")
        XCTAssertTrue(web.isComplete, "and repaired it")
        XCTAssertLessThan(worst, 1.0, "always on a strand")
    }

    func testFastCutMakesItSulkThenRebuild() {
        let pet = readySpider()
        let hub = pet.hubPosition!, L = pet.bodyLength
        let a = hub + Vec2(-3 * L, 0.4 * L), b = hub + Vec2(3 * L, -0.3 * L)
        run(pet, 0.2, cursor: { t in CursorInput(position: Vec2.lerp(a, b, min(1, t / 0.08))) })
        XCTAssertEqual(pet.state, .sulk)
        var dangled = false
        run(pet, 120) {
            if pet.currentPose.threads.contains(where: { $0.0.y > $0.1.y + L }) { dangled = true }
            return pet.webComplete && pet.state == .waiting
        }
        XCTAssertTrue(dangled, "dropped on a dragline")
        XCTAssertTrue(pet.webComplete, "rebuilt the missing parts")
    }

    func testCursorAtTheHubIsAThreat() {
        let pet = readySpider()
        let p = pet.position + Vec2(0.3, -1.0) * pet.bodyLength
        run(pet, 3, cursor: { t in CursorInput(position: p + Vec2(sin(t * 4), 0), stillTime: 0) })
        XCTAssertGreaterThan(pet.entries[.threat] ?? 0, 0)
        // It retreats toward the edge, then comes back once the pointer is gone.
        let hub = pet.hubPosition!
        XCTAssertGreaterThan(pet.position.distance(to: hub), pet.bodyLength)
        run(pet, 1.0 / 60)  // the pointer leaves (no sweep through the web)
        run(pet, 20, cursor: { _ in CursorInput(position: Vec2(1500, 100), stillTime: 5) })
        XCTAssertEqual(pet.state, .waiting)
        XCTAssertLessThan(pet.position.distance(to: pet.hubPosition!), 1)
        XCTAssertEqual(pet.web!.totalBreaks, 0, "a hovering pointer tears nothing")
    }

    func testRelocatesAfterThreeDestroyedWebs() {
        let pet = readySpider()
        let first = pet.site!.key
        // Ripped apart three times in under two minutes (each time it sulks,
        // then starts repairing).
        for _ in 0..<3 {
            guard let web = pet.web, pet.state != .relocate else { break }
            for s in web.strands.indices { web.cut(s) }
            run(pet, 12)
        }
        run(pet, 2)
        XCTAssertGreaterThan(pet.entries[.relocate] ?? 0, 0)
        XCTAssertNotEqual(pet.site?.key, first, "moved to another corner")
    }

    func testWindowClosingDropsTheWebAndTheSpiderMovesHouse() {
        let win = SceneWindow(id: 1, frame: Rect(x: 300, y: 150, width: 1000, height: 700))
        let strips = [SceneWindow(id: 3, frame: Rect(x: 0, y: 820, width: 1600, height: 180)),
                      SceneWindow(id: 4, frame: Rect(x: 0, y: 0, width: 1600, height: 140))]
        let scene = DesktopScene(windows: [win] + strips)
        let pet = readySpider(scene: scene)
        XCTAssertEqual(pet.homeSurface, .window(1))
        // Dragging the window: the web and the spider come along.
        var f = win.frame
        for _ in 0..<60 {
            f.origin.x += 3
            run(pet, 1.0 / 60, scene: DesktopScene(windows: [SceneWindow(id: 1, frame: f)] + strips))
        }
        XCTAssertLessThan(pet.position.distance(to: pet.hubPosition!), 2)
        run(pet, 2, scene: DesktopScene(windows: strips))
        XCTAssertTrue([.sulk, .relocate].contains(pet.state))
        run(pet, 8, scene: DesktopScene(windows: strips))
        XCTAssertNotEqual(pet.homeSurface, .window(1))
    }

    func testCornerChoice() {
        var rng = SeededRandom(seed: 1)
        let R = 200.0
        // Nothing in the way: a top screen corner.
        let free = CornerFinder.sites(displays: [desk], scene: .empty, radius: R, near: desk.center, rng: &rng)
        XCTAssertEqual(free.first?.base.inward.y, -1)
        XCTAssertTrue(free.first!.key.hasPrefix("screen"))
        // A big window over the whole screen (a wall): its top corner.
        let wall = DesktopScene(windows: [SceneWindow(id: 9, frame: desk)])
        let walled = CornerFinder.sites(displays: [desk], scene: wall, radius: R, near: desk.center, rng: &rng)
        XCTAssertEqual(walled.first?.base.windowID, 9)
    }

    /// A long run through every state (building, waiting, threat, retreat,
    /// slow pushes, a fast cut, sulking on a dragline, repairs): no frame may
    /// jump. Body, heading, abdomen and every foot move continuously.
    func testNoJumpsInALongRun() {
        let pet = SpiderPet(length: 110, displays: [desk], start: desk.center, seed: 11)
        let L = pet.bodyLength
        var last: SpiderPose?
        var worst = (body: 0.0, heading: 0.0, foot: 0.0, abdomen: 0.0)
        var hub: Vec2?
        var cursorAt: Vec2?
        var states: Set<SpiderState> = []
        var t = 0.0
        while t < 330 {
            var c: CursorInput?
            if pet.webComplete, hub == nil { hub = pet.hubPosition; t = max(t, 200) }
            if let h = hub {
                let u = t - 200
                var target: Vec2?
                if u < 12 { target = h + Vec2(0.3, -1.0) * L }                         // hover: threat
                else if u < 30 { target = h + Vec2(6, -6) * L }                        // away
                else if u < 40 { target = h + Vec2(-0.5 + 0.6 * (u - 30), -1.2) * L } // slow pass
                else if u < 40.1 { target = h + Vec2(-3, 0.5) * L }                    // flick
                if let target {
                    let p = cursorAt ?? target
                    let step = u >= 40 && u < 40.1 ? 1e9 : 3 * L / 60
                    let d = target - p
                    cursorAt = d.length <= step ? target : p + d.normalized() * step
                    c = CursorInput(position: cursorAt!, stillTime: d.length < 0.1 ? 1 : 0)
                } else {
                    cursorAt = nil
                }
            }
            pet.update(dt: 1.0 / 60, context: PetContext(cursor: c, displays: [desk]))
            t += 1.0 / 60
            states.insert(pet.state)
            let p = pet.currentPose
            if let q = last {
                if p.position.distance(to: q.position) > 0.1 * L {
                    print(String(format: "body jumped %.1f at %.2f s in ", p.position.distance(to: q.position), t) + pet.debugSummary)
                }
                worst.body = max(worst.body, p.position.distance(to: q.position))
                worst.heading = max(worst.heading, abs(GMath.wrapAngle(p.heading.angle - q.heading.angle)))
                worst.abdomen = max(worst.abdomen, p.abdomenCenter.distance(to: q.abdomenCenter))
                for (i, (a, b)) in zip(p.legs, q.legs).enumerated() {
                    let d = a.foot.distance(to: b.foot)
                    if d > 0.3 * L { print(String(format: "foot %d jumped %.1f at %.2f s in ", i, d, t) + pet.debugSummary) }
                    worst.foot = max(worst.foot, d)
                }
            }
            last = p
        }
        XCTAssertTrue(states.isSuperset(of: [.walkToCorner, .building, .waiting, .threat, .sulk]), "\(states)")
        XCTAssertLessThan(worst.body, 0.1 * L, "body")
        XCTAssertLessThan(worst.abdomen, 0.12 * L, "abdomen")
        XCTAssertLessThan(worst.heading, 0.2, "heading")
        XCTAssertLessThan(worst.foot, 0.3 * L, "feet")
    }

    func testFollowsToTheNewDesktop() {
        let pet = readySpider()
        XCTAssertNotNil(pet.web)
        let follows = pet.desktopSwitched(to: desk, fromRight: true)
        XCTAssertTrue(follows)
        XCTAssertNil(pet.web, "the old web stays behind")
        XCTAssertFalse(pet.layers.contains { $0.id.hasPrefix("web") })
        XCTAssertGreaterThan(pet.position.x, desk.maxX - 1, "starts at the right edge")
        var walked = 0.0, last = pet.position
        run(pet, 30, until: {
            walked += pet.position.distance(to: last)
            last = pet.position
            return false
        })
        XCTAssertGreaterThan(walked, 3 * pet.bodyLength, "walked in, not frozen")
        XCTAssertEqual(pet.state, .building)
        XCTAssertNotNil(pet.web)
        XCTAssertTrue(desk.contains(pet.position))
    }
}
