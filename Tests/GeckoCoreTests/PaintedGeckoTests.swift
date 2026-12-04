import XCTest
@testable import GeckoCore

/// The gecko wearing Kirill's painting (Art/PaintedPets/gecko): it is the
/// gecko's painting, it hangs on the gecko's simulation, and it keeps its
/// own colours.
final class PaintedGeckoTests: XCTestCase {
    private let L = 110.0
    private let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])
    private let meshDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Art/PaintedPets/gecko/mesh")

    /// Sizes from the PNG header; the tests don't draw pixels.
    private func loadRig() throws -> ChameleonMeshRig {
        let rig = ChameleonMeshRig.load(from: meshDir) { url in
            guard let d = try? Data(contentsOf: url), d.count > 24 else { return nil }
            func be32(_ o: Int) -> Int { d[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } }
            return PetImage(width: be32(16), height: be32(20), backing: NSNull())
        }
        return try XCTUnwrap(rig, "Art/PaintedPets/gecko/mesh should load")
    }

    override func tearDown() { GeckoPet.paintedRig = nil }

    func testPaintingIsTheGeckos() throws {
        let data = try Data(contentsOf: meshDir.appendingPathComponent("pet.json"))
        let meta = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(meta["pet"] as? String, "gecko")
        let rig = try loadRig()
        for name in ["head", "front_left_leg", "front_right_leg", "back_left_leg", "back_right_leg"] {
            XCTAssertNotNil(rig.sprites[name], name)
        }
        let m = rig.strip.landmarks
        XCTAssertLessThan(m["neck"]!, m["shoulder"]!)
        XCTAssertLessThan(m["shoulder"]!, m["hip"]!)
        XCTAssertLessThan(m["hip"]!, m["tailBase"]!)
        XCTAssertLessThan(m["tailBase"]!, m["tip"]!)
    }

    func testPaintedGeckoFollowsTheSimulation() throws {
        GeckoPet.paintedRig = try loadRig()
        let pet = GeckoPet(simulation: GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500),
                                                       heading: 0, seed: 3))
        let mesh = try XCTUnwrap(pet.meshPainter, "new geckos wear the painting")
        XCTAssertFalse(mesh.changesColour)
        pet.simulation.force(.walk)
        for i in 0..<240 {
            pet.update(dt: 1.0 / 60, context: PetContext())
            guard i % 40 == 39 else { continue }
            let painted = pet.layers[0].bounds
            pet.meshPainter = nil
            let drawn = pet.layers[0].bounds
            pet.meshPainter = mesh
            // The painting covers the same animal: same place, similar size.
            XCTAssertLessThan(painted.center.distance(to: drawn.center), 0.25 * L)
            XCTAssertEqual(max(painted.width, painted.height), max(drawn.width, drawn.height), accuracy: 0.35 * L)
        }
    }

    func testDrawnGeckoStaysDrawn() {
        GeckoPet.paintedRig = nil
        let pet = GeckoPet(simulation: GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(800, 500)))
        XCTAssertNil(pet.meshPainter)
    }
}
