import Foundation
import GeckoCore
import GeckoRender

/// Painted characters (mesh-deformed paintings, made from one PNG by
/// Art/PaintedPets/make_painted_pet.py). Each is a look the chameleon can
/// wear; "drawn" is the vector chameleon. `--vector-chameleon` forces drawn.
@MainActor
enum PaintedPets {
    static let drawn = "drawn"

    struct Entry {
        let id: String
        let name: String
        let rig: ChameleonMeshRig
    }

    /// Every painted pet found: the app's Resources/PaintedPets/<id>/, or with
    /// `swift run` the repository's Art/PaintedPets/<id>/mesh/. Sorted by name,
    /// the chameleon first.
    static let all: [Entry] = {
        var dirs: [(String, URL)] = []
        let fm = FileManager.default
        if let res = Bundle.main.resourceURL?.appendingPathComponent("PaintedPets"),
           let ids = try? fm.contentsOfDirectory(atPath: res.path) {
            dirs = ids.map { ($0, res.appendingPathComponent($0)) }
        }
        if dirs.isEmpty {
            let art = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Art/PaintedPets")
            let ids = (try? fm.contentsOfDirectory(atPath: art.path)) ?? []
            dirs = ids.map { ($0, art.appendingPathComponent($0).appendingPathComponent("mesh")) }
        }
        var out: [Entry] = []
        for (id, dir) in dirs {
            guard let rig = ChameleonMeshRig.load(from: dir, image: PetImageLoader.load) else { continue }
            let meta = (try? Data(contentsOf: dir.appendingPathComponent("pet.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            out.append(Entry(id: id, name: meta?["name"] as? String ?? id, rig: rig))
        }
        return out.sorted { a, b in
            if (a.id == "chameleon") != (b.id == "chameleon") { return a.id == "chameleon" }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }()

    /// The rig for a look id (nil: the drawn chameleon).
    static func rig(for look: String) -> ChameleonMeshRig? {
        if CommandLine.arguments.contains("--vector-chameleon") || look == drawn { return nil }
        return (all.first { $0.id == look } ?? all.first)?.rig
    }

    /// New chameleons wear this look; `pet`, if it is a chameleon, changes now.
    static func use(_ look: String, on pet: Pet? = nil) {
        let rig = rig(for: look)
        ChameleonPet.paintedRig = rig
        (pet as? ChameleonPet)?.meshPainter = rig.map { ChameleonMeshPainter(rig: $0) }
    }
}
