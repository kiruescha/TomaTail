import Foundation
import GeckoCore
import GeckoRender

/// Painted characters (mesh-deformed paintings, made from one PNG by
/// Art/PaintedPets/make_painted_pet.py). Each one is a look for one pet kind
/// (`"pet"` in its pet.json, the chameleon if missing): the chameleon wears
/// the painted chameleon, the gecko the painted gecko, the corgi Leo (a
/// mammal: several poses, `MammalRig`). "drawn" is the pet drawn in code.
/// `--vector-chameleon` / `--vector-gecko` / `--vector-corgi` force drawn.
@MainActor
enum PaintedPets {
    static let drawn = "drawn"
    /// Pets that can wear a painting (they share the gecko's simulation).
    static let kinds: [PetKind] = [.gecko, .chameleon, .corgi]

    /// A lizard is one painting; a mammal has a painting per pose.
    enum Rig {
        case lizard(ChameleonMeshRig)
        case mammal(MammalRig)
        var lizard: ChameleonMeshRig? { if case .lizard(let r) = self { r } else { nil } }
        var mammal: MammalRig? { if case .mammal(let r) = self { r } else { nil } }
    }

    struct Entry {
        let id: String
        let name: String
        let kind: PetKind
        let rig: Rig
    }

    /// Every painted pet found: the app's Resources/PaintedPets/<id>/, or with
    /// `swift run` the repository's Art/PaintedPets/<id>/mesh/. Sorted by name,
    /// the one named after its pet kind first.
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
            let meta = (try? Data(contentsOf: dir.appendingPathComponent("pet.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let rig: Rig
            if let poses = meta?["poses"] as? [String] {
                guard let r = MammalRig.load(from: dir, poses: poses, image: PetImageLoader.load) else { continue }
                rig = .mammal(r)
            } else {
                guard let r = ChameleonMeshRig.load(from: dir, image: PetImageLoader.load) else { continue }
                rig = .lizard(r)
            }
            let kind = (meta?["pet"] as? String).flatMap(PetKind.init(rawValue:)) ?? .chameleon
            guard kinds.contains(kind) else { continue }
            // The name through the String Catalog, so "Gecko" reads "Геккон" in Russian.
            let name = meta?["name"] as? String ?? id
            out.append(Entry(id: id, name: Bundle.main.localizedString(forKey: name, value: name, table: nil),
                             kind: kind, rig: rig))
        }
        return out.sorted { a, b in
            if (a.id == a.kind.rawValue) != (b.id == b.kind.rawValue) { return a.id == a.kind.rawValue }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }()

    /// Names of paintings that aren't also a pet's name, so the String
    /// Catalog keeps them (they are looked up by the name in pet.json).
    static let paintingNames = [String(localized: "Leo", comment: "The painted corgi's name, in the Look menu")]

    /// The paintings `kind` can wear.
    static func looks(for kind: PetKind) -> [Entry] { all.filter { $0.kind == kind } }

    /// The rig for a look id (nil: the pet drawn in code). An unknown id
    /// falls back to the pet's first painting.
    static func rig(for look: String, kind: PetKind) -> Rig? {
        if CommandLine.arguments.contains("--vector-\(kind.rawValue)") || look == drawn { return nil }
        let mine = looks(for: kind)
        return (mine.first { $0.id == look } ?? mine.first)?.rig
    }

    /// New pets of `kind` wear this look; `pet`, if it is one, changes now.
    static func use(_ look: String, for kind: PetKind, on pet: Pet? = nil) {
        let rig = rig(for: look, kind: kind)
        switch kind {
        case .chameleon:
            ChameleonPet.paintedRig = rig?.lizard
            (pet as? ChameleonPet)?.meshPainter = rig?.lizard.map { ChameleonMeshPainter(rig: $0) }
        case .gecko:
            GeckoPet.paintedRig = rig?.lizard
            (pet as? GeckoPet)?.meshPainter = rig?.lizard.map { GeckoPet.meshPainter(rig: $0) }
        case .corgi:
            CorgiPet.paintedRig = rig?.mammal
            (pet as? CorgiPet)?.meshPainter = rig?.mammal.map { MammalMeshPainter(rig: $0) }
        case .spider:
            break
        }
    }

    /// Both pets' looks, from the settings.
    static func use(_ settings: AppSettings, on pet: Pet? = nil) {
        for kind in kinds { use(settings.look(for: kind), for: kind, on: pet) }
    }
}
