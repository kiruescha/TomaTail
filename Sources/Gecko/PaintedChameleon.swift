import Foundation
import GeckoCore
import GeckoRender

/// The painted chameleon (mesh-deformed). Test branch `chameleon-mesh`: on by
/// default; `--vector-chameleon` brings back the drawn one.
enum PaintedChameleon {
    static func install() {
        guard !CommandLine.arguments.contains("--vector-chameleon") else { return }
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL { dirs.append(res.appendingPathComponent("ChameleonMesh")) }
        // `swift run`: straight from the repository.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dirs.append(repo.appendingPathComponent("Art/ChameleonRig/mesh"))
        for dir in dirs {
            if let rig = ChameleonMeshRig.load(from: dir, image: PetImageLoader.load) {
                ChameleonPet.paintedRig = rig
                return
            }
        }
        NSLog("Painted chameleon rig not found; using the drawn chameleon")
    }
}
