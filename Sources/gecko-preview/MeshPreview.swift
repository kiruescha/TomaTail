import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --mesh [seconds]
//   mesh/sheet.png      – the painted chameleon bent by the simulation: rest
//                         (tail rolled), walking, turning, tongue
//   mesh/frames/*.png   – a walk-stop-walk clip at 30 fps (make a video with ffmpeg)
//   prints the average paint time per frame at 2x

/// The painted rig in the repository (Art/ChameleonRig/mesh).
func loadPaintedRig() -> ChameleonMeshRig? {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return ChameleonMeshRig.load(from: repo.appendingPathComponent("Art/ChameleonRig/mesh"), image: PetImageLoader.load)
}

func renderMeshPreviews(to dir: URL, seconds: Double) {
    guard let rig = loadPaintedRig() else { print("no rig"); exit(1) }
    ChameleonPet.paintedRig = rig
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let bg = RGBA(0.93, 0.93, 0.91)
    let L = 150.0

    func make(_ seed: UInt64, world: Rect = Rect(x: 0, y: 0, width: 1200, height: 800), at: Vec2 = Vec2(600, 400), heading: Double = 0.5) -> ChameleonPet {
        let sim = GeckoSimulation(settings: .init(length: L), world: World(areas: [world]), start: at, heading: heading, seed: seed)
        return ChameleonPet(simulation: sim, seed: seed)
    }
    func run(_ pet: ChameleonPet, _ s: Double, until: ((ChameleonPet) -> Bool)? = nil) {
        var t = 0.0
        while t < s {
            pet.update(dt: 1.0 / 60, context: PetContext())
            t += 1.0 / 60
            if let until, until(pet) { return }
        }
    }

    // Sheet.
    var layers: [(String, PetLayer)] = []
    let rest = make(7)
    rest.simulation.force(.idle)
    run(rest, 12, until: { $0.look.tailCurl > 0.97 && $0.simulation.locomotion.speed < 1 })
    layers.append(("rest, tail rolled", rest.layers[0]))
    for (i, s) in [1.2, 1.9, 2.6].enumerated() {
        let w = make(UInt64(3 + i))
        w.simulation.force(.walk)
        run(w, s)
        layers.append(("walking", w.layers[0]))
    }
    let tongue = make(5)
    tongue.simulation.force(.idle)
    run(tongue, 1.0)
    tongue.shootTongue(at: tongue.head + Vec2.fromAngle(tongue.simulation.locomotion.heading + 0.3) * 200)
    run(tongue, 0.15)
    layers.append(("tongue", tongue.layers[0]))
    let hunter = make(12)
    run(hunter, 120, until: { $0.look.fly != nil && $0.look.tongueOut > 0.6 })
    layers.append(("fly", hunter.layers[0]))

    let size = 330.0, cols = 3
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
    // Close-ups at 5x: rest and walking.
    for (name, l) in [("closeup-rest", layers[0].1), ("closeup-walk", layers[2].1)] {
        if let img = ImageExport.render(area: l.bounds, scale: 5, background: bg, draw: { l.paint($0) }) {
            ImageExport.writePNG(img, to: dir.appendingPathComponent(name + ".png"))
        }
    }
    print("wrote sheet: " + layers.map(\.0).joined(separator: " | "))

    // Clip: wander, stop (tail rolls), walk on. 30 fps, 2x.
    let frames = dir.appendingPathComponent("frames", isDirectory: true)
    try? FileManager.default.removeItem(at: frames)
    try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    let stage = Rect(x: 0, y: 0, width: 800, height: 500)
    let pet = make(21, world: stage, at: stage.center, heading: 0.3)
    run(pet, 0.5)
    var paintTime = 0.0
    var camera = pet.layers[0].bounds.center
    let total = Int(seconds * 30)
    for f in 0..<total {
        let s = Double(f) / 30
        if f == 0 || f == Int(0.55 * Double(total)) { pet.simulation.force(.walk) }
        if f == Int(0.3 * Double(total)) || f == Int(0.85 * Double(total)) { pet.simulation.force(.idle) }
        if f == Int(0.45 * Double(total)) {
            pet.shootTongue(at: pet.head + Vec2.fromAngle(pet.simulation.locomotion.heading - 0.4) * 220)
        }
        _ = s
        run(pet, 1.0 / 30)
        let l = pet.layers[0]
        let start = Date()
        // A camera that follows the chameleon softly.
        camera = Vec2.lerp(camera, l.bounds.center, 0.12)
        let view = Rect(x: camera.x - 200, y: camera.y - 130, width: 400, height: 260)
        let img = ImageExport.render(area: view, scale: 3, background: bg, draw: { l.paint($0) })
        paintTime += Date().timeIntervalSince(start)
        if let img { ImageExport.writePNG(img, to: frames.appendingPathComponent(String(format: "%04d.png", f))) }
    }
    print(String(format: "frames: %d, average render+paint %.2f ms at 3x (400x260 pt)", total, paintTime / Double(total) * 1000))

    // Paint cost alone, into a small pet-sized layer (what the app does).
    let l = pet.layers[0]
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
    print(String(format: "paint only: %.2f ms per frame (layer %dx%d px)", Date().timeIntervalSince(t0) / Double(n) * 1000, w, h))
}
