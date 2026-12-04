import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --gecko-mesh [seconds] [--rig <mesh dir>]
//   gecko-mesh/sheet.png      – the painted gecko on the gecko's simulation:
//                               rest, walking, running, looking, and the
//                               drawn gecko in the same pose for comparison
//   gecko-mesh/closeup-*.png  – rest and walking at 5x
//   gecko-mesh/frames/*.png   – walk / run / stop / walk at 30 fps (ffmpeg it)
//   prints the paint time per frame at 2x

/// The painted gecko (Art/PaintedPets/gecko/mesh), or `--rig <mesh dir>`.
func loadGeckoRig() -> ChameleonMeshRig? {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--rig"), i + 1 < args.count {
        return ChameleonMeshRig.load(from: URL(fileURLWithPath: args[i + 1]), image: PetImageLoader.load)
    }
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return ChameleonMeshRig.load(from: repo.appendingPathComponent("Art/PaintedPets/gecko/mesh"), image: PetImageLoader.load)
}

func renderGeckoMeshPreviews(to dir: URL, seconds: Double) {
    guard let rig = loadGeckoRig() else { print("no rig"); exit(1) }
    GeckoPet.paintedRig = rig
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let bg = RGBA(0.93, 0.93, 0.91)
    let L = 150.0

    func make(_ seed: UInt64, world: Rect = Rect(x: 0, y: 0, width: 1200, height: 800), at: Vec2 = Vec2(600, 400), heading: Double = 0.5) -> GeckoPet {
        let sim = GeckoSimulation(settings: .init(length: L), world: World(areas: [world]), start: at, heading: heading, seed: seed)
        return GeckoPet(simulation: sim)
    }
    func run(_ pet: GeckoPet, _ s: Double) {
        var t = 0.0
        while t < s { pet.update(dt: 1.0 / 60, context: PetContext()); t += 1.0 / 60 }
    }
    /// The same pose, drawn in code.
    func drawn(_ pet: GeckoPet) -> PetLayer {
        let painter = pet.meshPainter
        pet.meshPainter = nil
        defer { pet.meshPainter = painter }
        return pet.layers[0]
    }

    var layers: [(String, PetLayer)] = []
    let rest = make(7)
    rest.simulation.force(.idle)
    run(rest, 3)
    layers.append(("rest", rest.layers[0]))
    for (i, s) in [1.2, 1.9, 2.6].enumerated() {
        let w = make(UInt64(3 + i))
        w.simulation.force(.walk)
        run(w, s)
        layers.append(("walking", w.layers[0]))
    }
    let dash = make(11)
    dash.simulation.force(.run)
    run(dash, 0.8)
    layers.append(("running", dash.layers[0]))
    let look = make(13)
    look.simulation.force(.look)
    run(look, 1.4)
    layers.append(("looking", look.layers[0]))
    let pair = make(4)
    pair.simulation.force(.walk)
    run(pair, 1.9)
    layers.append(("walking (painted)", pair.layers[0]))
    layers.append(("same pose, drawn", drawn(pair)))

    let size = 330.0, cols = 4
    let rows = (layers.count + cols - 1) / cols
    let area = Rect(x: 0, y: 0, width: Double(cols) * size, height: Double(rows) * size)
    if let img = ImageExport.render(area: area, scale: 2, background: bg, draw: { canvas in
        for (i, (_, l)) in layers.enumerated() {
            let origin = Vec2(Double(i % cols) * size, Double(rows - 1 - i / cols) * size)
            let c = CGCanvas(context: (canvas as! CGCanvas).context)
            c.context.saveGState()
            let d = origin + Vec2(size / 2, size / 2) - l.bounds.center
            c.context.translateBy(x: d.x, y: d.y)
            l.paint(c)
            c.context.restoreGState()
        }
    }) { ImageExport.writePNG(img, to: dir.appendingPathComponent("sheet.png")) }
    for (name, l) in [("closeup-rest", layers[0].1), ("closeup-walk", layers[2].1), ("closeup-run", layers[4].1)] {
        if let img = ImageExport.render(area: l.bounds, scale: 5, background: bg, draw: { l.paint($0) }) {
            ImageExport.writePNG(img, to: dir.appendingPathComponent(name + ".png"))
        }
    }
    print("wrote sheet: " + layers.map(\.0).joined(separator: " | "))

    // Clip: walk, dash, stop and look about, walk on. 30 fps, 3x.
    let frames = dir.appendingPathComponent("frames", isDirectory: true)
    try? FileManager.default.removeItem(at: frames)
    try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    let stage = Rect(x: 0, y: 0, width: 1400, height: 900)
    let pet = make(21, world: stage, at: stage.center, heading: 0.3)
    run(pet, 0.5)
    var paintTime = 0.0
    var camera = pet.layers[0].bounds.center
    let total = Int(seconds * 30)
    for f in 0..<total {
        if f == 0 || f == Int(0.7 * Double(total)) { pet.simulation.force(.walk) }
        if f == Int(0.3 * Double(total)) { pet.simulation.force(.run) }
        if f == Int(0.45 * Double(total)) { pet.simulation.force(.idle) }
        if f == Int(0.55 * Double(total)) { pet.simulation.force(.look) }
        run(pet, 1.0 / 30)
        let l = pet.layers[0]
        let start = Date()
        camera = Vec2.lerp(camera, l.bounds.center, 0.12)
        let view = Rect(x: camera.x - 200, y: camera.y - 130, width: 400, height: 260)
        let img = ImageExport.render(area: view, scale: 3, background: bg, draw: { l.paint($0) })
        paintTime += Date().timeIntervalSince(start)
        if let img { ImageExport.writePNG(img, to: frames.appendingPathComponent(String(format: "%04d.png", f))) }
    }
    print(String(format: "frames: %d, average render+paint %.2f ms at 3x (400x260 pt)", total, paintTime / Double(total) * 1000))

    // Paint cost alone, into a pet-sized layer at 2x (what the app does),
    // painted and drawn.
    for (name, l) in [("painted", pet.layers[0]), ("drawn", drawn(pet))] {
        let w = Int(l.bounds.width * 2), h = Int(l.bounds.height * 2)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        ctx.translateBy(x: -l.bounds.minX, y: -l.bounds.minY)
        let n = 120
        let t0 = Date()
        for _ in 0..<n {
            ctx.clear(CGRect(x: l.bounds.minX, y: l.bounds.minY, width: l.bounds.width, height: l.bounds.height))
            l.paint(CGCanvas(context: ctx))
        }
        print(String(format: "paint only (%@): %.2f ms per frame (layer %dx%d px)", name, Date().timeIntervalSince(t0) / Double(n) * 1000, w, h))
    }
}
