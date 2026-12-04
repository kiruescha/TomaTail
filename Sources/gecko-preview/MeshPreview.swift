import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --mesh [seconds]
//   mesh/sheet.png      – the painted chameleon bent by the simulation: rest
//                         (tail rolled), walking, turning, tongue
//   mesh/frames/*.png   – a walk-stop-walk clip at 30 fps (make a video with ffmpeg)
//   prints the average paint time per frame at 2x

/// The painted chameleon (Art/PaintedPets/chameleon/mesh), or `--rig <mesh dir>`.
func loadPaintedRig() -> ChameleonMeshRig? {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--rig"), i + 1 < args.count {  // a painted pet's mesh/ folder
        return ChameleonMeshRig.load(from: URL(fileURLWithPath: args[i + 1]), image: PetImageLoader.load)
    }
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return ChameleonMeshRig.load(from: repo.appendingPathComponent("Art/PaintedPets/chameleon/mesh"), image: PetImageLoader.load)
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

/// `gecko-preview <dir> --walk-study`: the painted chameleon and the gecko
/// walking side by side at 60 fps, camera following each (walk/frames-*/).
func renderWalkStudy(to dir: URL) {
    guard let rig = loadPaintedRig() else { print("no rig"); exit(1) }
    ChameleonPet.paintedRig = rig
    let bg = RGBA(0.93, 0.93, 0.91)
    let stage = Rect(x: 0, y: 0, width: 3000, height: 2000)
    for kind in ["chameleon", "gecko"] {
        let frames = dir.appendingPathComponent("frames-\(kind)", isDirectory: true)
        try? FileManager.default.removeItem(at: frames)
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let sim = GeckoSimulation(settings: .init(length: 150), world: World(areas: [stage]), start: stage.center, heading: 0.2, seed: 9)
        let pet: Pet = kind == "chameleon" ? ChameleonPet(simulation: sim, seed: 9) : GeckoPet(simulation: sim)
        for _ in 0..<30 { pet.update(dt: 1.0 / 60, context: PetContext()) }
        sim.force(.walk)
        var camera = pet.layers[0].bounds.center
        for f in 0..<360 {
            if f % 120 == 0 { sim.force(.walk) }
            pet.update(dt: 1.0 / 60, context: PetContext())
            let l = pet.layers[0]
            // A camera that glides with the walk (no lag, no shake): the
            // body's average position over the last half second.
            camera = Vec2.lerp(camera, sim.locomotion.position, 0.25)
            let view = Rect(x: camera.x - 130, y: camera.y - 90, width: 260, height: 180)
            if let img = ImageExport.render(area: view, scale: 3, background: bg, draw: { l.paint($0) }) {
                ImageExport.writePNG(img, to: frames.appendingPathComponent(String(format: "%04d.png", f)))
            }
        }
        print("wrote \(frames.path)")
    }
}

/// `--walk-trace`: per-frame numbers of a chameleon walk (speed, rock, heading turn).
func traceWalk() {
    let stage = Rect(x: 0, y: 0, width: 3000, height: 2000)
    let sim = GeckoSimulation(settings: .init(length: 150), world: World(areas: [stage]), start: stage.center, heading: 0.2, seed: 9)
    let pet = ChameleonPet(simulation: sim, seed: 9)
    for _ in 0..<30 { pet.update(dt: 1.0 / 60, context: PetContext()) }
    sim.force(.walk)
    var last = sim.locomotion.position, lastHead = pet.head
    for f in 0..<180 {
        pet.update(dt: 1.0 / 60, context: PetContext())
        let p = sim.locomotion.position
        if f % 3 == 0 {
            print(String(format: "%3d body %.2f pt/f  head %.2f pt/f  rock %.2f  state %@  planted %d", f, p.distance(to: last), pet.head.distance(to: lastHead),
                         pet.look.rock.length, sim.state.rawValue, sim.gait.legs.filter(\.isPlanted).count))
        }
        last = p; lastHead = pet.head
    }
}

/// `--tongue-debug`: where the head, body and fly are when the tongue goes out.
func debugTongue() {
    guard let rig = loadPaintedRig() else { print("no rig"); exit(1) }
    ChameleonPet.paintedRig = rig
    let sim = GeckoSimulation(settings: .init(length: 150), world: World(areas: [Rect(x: 0, y: 0, width: 1200, height: 800)]), start: Vec2(600, 400), heading: 0.5, seed: 12)
    let pet = ChameleonPet(simulation: sim, seed: 12)
    var t = 0.0
    while t < 120 {
        pet.update(dt: 1.0 / 60, context: PetContext()); t += 1.0 / 60
        if pet.look.fly != nil && pet.look.tongueOut > 0.6 { break }
    }
    let p = sim.locomotion.position, h = pet.head
    print("body", p, "head", h, "heading", sim.locomotion.heading, "head-body angle", (h - p).angle)
    let l = pet.layers[0]
    let area = Rect(x: h.x - 200, y: h.y - 200, width: 400, height: 400)
    if let img = ImageExport.render(area: area, scale: 2, background: RGBA(0.93, 0.93, 0.91), draw: { c in
        l.paint(c)
        c.fill(.circle(h, 4), color: RGBA(0, 0, 1))
        c.fill(.circle(p + Vec2.fromAngle(sim.locomotion.heading) * 40, 4), color: RGBA(1, 0, 0))
    }) { ImageExport.writePNG(img, to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("tongue-debug.png")) }
    print("fly", pet.look.fly as Any, "tip", pet.look.tongueTip as Any, "bounds", pet.layers[0].bounds.center)
}

/// `--colour-study`: the painted chameleon resting on a desk that changes
/// colour; it follows with a wave from head to tail (colour/frames/, 30 fps).
func renderColourStudy(to dir: URL) {
    guard let rig = loadPaintedRig() else { print("no rig"); exit(1) }
    ChameleonPet.paintedRig = rig
    let frames = dir.appendingPathComponent("frames", isDirectory: true)
    try? FileManager.default.removeItem(at: frames)
    try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    let stage = Rect(x: 0, y: 0, width: 800, height: 600)
    let sim = GeckoSimulation(settings: .init(length: 150), world: World(areas: [stage]), start: stage.center, heading: 0.4, seed: 4)
    let pet = ChameleonPet(simulation: sim, seed: 4)
    sim.force(.idle)
    for _ in 0..<240 { pet.update(dt: 1.0 / 60, context: PetContext()) }
    let desks: [RGBA?] = [nil, RGBA(0.55, 0.38, 0.24), RGBA(0.25, 0.42, 0.78), RGBA(0.86, 0.52, 0.62), RGBA(0.92, 0.92, 0.9), RGBA(0.16, 0.17, 0.2)]
    var start = sim.locomotion.position
    var bg = RGBA(0.93, 0.93, 0.91)
    for f in 0..<(desks.count * 75) {
        if f % 75 == 10, let d = desks[f / 75] { pet.adapt(to: d); bg = d } else if f % 75 == 10 { pet.adapt(to: nil); bg = RGBA(0.93, 0.93, 0.91) }
        for _ in 0..<2 {
            sim.force(.idle)
            pet.update(dt: 1.0 / 60, context: PetContext())
        }
        if f == 0 { start = pet.layers[0].bounds.center }
        let l = pet.layers[0]
        let view = Rect(x: start.x - 140, y: start.y - 110, width: 280, height: 220)
        if let img = ImageExport.render(area: view, scale: 3, background: bg, draw: { l.paint($0) }) {
            ImageExport.writePNG(img, to: frames.appendingPathComponent(String(format: "%04d.png", f)))
        }
    }
    print("wrote \(frames.path)")
}
