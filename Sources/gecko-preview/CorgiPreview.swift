import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --corgi [--rig <mesh dir>]
//   Leo, the painted corgi (Art/PaintedPets/leo/mesh, or --rig):
//   sheet.png           – walking (waddle phases), play bow, zoomies,
//                         lying down (halfway), frog rest, asleep, lapping
//   room-sheet.png      – the notch room at its real size, every 8 s of a
//                         few minutes of his life there
//   <clip>/NNNN.png     – 30 fps frames: walk, zoomies, lie-down (down and
//                         up again), pointer-near (a pointer moving about
//                         near him: he glances, he doesn't chase), watching
//                         (the pointer stops close by), den-rest, lap, sleep,
//                         room (3 minutes in the room at 6x speed)
//                         (ffmpeg -framerate 30 -i <clip>/%04d.png …)
//   prints the paint time per frame

/// Leo's rig: `--rig <mesh dir>` or the repository's Art/PaintedPets/leo/mesh.
func loadCorgiRig() -> MammalRig? {
    let args = CommandLine.arguments
    var dir: URL
    if let i = args.firstIndex(of: "--rig"), i + 1 < args.count {
        dir = URL(fileURLWithPath: args[i + 1])
    } else {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dir = repo.appendingPathComponent("Art/PaintedPets/leo/mesh")
    }
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("pet.json")),
          let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let poses = meta["poses"] as? [String] else { return nil }
    return MammalRig.load(from: dir, poses: poses, image: PetImageLoader.load)
}

func renderCorgiPreviews(to dir: URL) {
    guard let rig = loadCorgiRig() else { print("no corgi rig"); exit(1) }
    CorgiPet.paintedRig = rig
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let desk = RGBA(0.93, 0.93, 0.91)
    // The den: the notch room's colours (dark, warmed by the lamp).
    let denColour = RGBA(0.09 + 0.91 * 0.2 * 0.85, 0.08 + 0.54 * 0.2 * 0.85, 0.07 + 0.0)
    let size = 110.0  // the "medium" size setting

    func desktopCorgi(_ seed: UInt64) -> CorgiPet {
        let world = Rect(x: 0, y: 0, width: 1400, height: 900)
        let sim = GeckoSimulation(settings: .init(length: size), world: World(areas: [world]), start: world.center,
                                  heading: 0.4, seed: seed)
        let c = CorgiPet(simulation: sim, seed: seed)
        c.followsCursor = false
        return c
    }
    // As PetRoom makes him: a room of 204 × 140 pt, drawn at 64/110 scale.
    let roomScale = 64.0 / 110.0
    let denArea = Rect(x: 0, y: 0, width: 204 / roomScale, height: 140 / roomScale)
    func denCorgi(_ seed: UInt64, water: Double = 1) -> CorgiPet {
        let area = denArea.insetBy(6)
        let sim = GeckoSimulation(settings: .init(length: 110, speedMultiplier: 0.7), world: World(areas: [area]),
                                  start: area.center, heading: 0.5, seed: seed)
        let c = CorgiPet(simulation: sim, seed: seed)
        let L = c.simulation.settings.length
        c.furnishDen(bowl: Vec2(area.maxX - 0.62 * L, area.minY + 0.5 * L), toy: Vec2(area.minX + 0.9 * L, area.minY + 0.75 * L),
                     water: water)
        c.followsCursor = false
        return c
    }
    // A scripted pointer for the cursor clips (nil: none).
    var pointerAt: ((Double) -> CursorInput?)?
    var clock = 0.0
    func run(_ pet: CorgiPet, _ s: Double) {
        var t = 0.0
        while t < s {
            pet.update(dt: 1.0 / 60, context: PetContext(cursor: pointerAt?(clock)))
            t += 1.0 / 60
            clock += 1.0 / 60
        }
    }

    // Sheet.
    var shots: [(String, PetLayer, RGBA)] = []
    let walker = desktopCorgi(3)
    walker.goTo(walker.simulation.locomotion.position + Vec2(400, 150))
    run(walker, 0.6)
    for i in 0..<4 {
        run(walker, 0.09)
        shots.append(("walk \(i + 1)", walker.layers[0], desk))
    }
    let zoom = desktopCorgi(5)
    zoom.zoomiesNow()
    run(zoom, 0.25)
    shots.append(("play bow", zoom.layers[0], desk))
    run(zoom, 1.3)
    shots.append(("zoomies", zoom.layers[0], desk))
    let rester = denCorgi(7)
    run(rester, 0.3)
    shots.append(("standing", rester.layers[0], denColour))
    rester.lieDownNow()
    run(rester, 0.6)
    shots.append(("lying down", rester.layers[0], denColour))
    run(rester, 1.6)
    shots.append(("frog rest", rester.layers[0], denColour))
    let sleeper = denCorgi(9)
    sleeper.sleepNow()
    run(sleeper, 3)
    shots.append(("asleep", sleeper.layers[0], denColour))
    let drinker = denCorgi(11, water: 0.9)
    drinker.drinkNow()
    var t = 0.0
    while t < 8 { run(drinker, 0.1); t += 0.1; if case .lapping(let lt) = drinker.errand, lt > 1.4 { break } }
    shots.append(("lapping", drinker.layers[0], denColour))

    let cell = 300.0, cols = 4
    let rows = (shots.count + cols - 1) / cols
    let area = Rect(x: 0, y: 0, width: Double(cols) * cell, height: Double(rows) * cell)
    if let img = ImageExport.render(area: area, scale: 2, background: desk, draw: { canvas in
        let c = canvas as! CGCanvas
        for (i, (_, l, bg)) in shots.enumerated() {
            let origin = Vec2(Double(i % cols) * cell, Double(rows - 1 - i / cols) * cell)
            c.context.saveGState()
            c.context.setFillColor(bg.cgColor)
            c.context.fill(CGRect(x: origin.x + 4, y: origin.y + 4, width: cell - 8, height: cell - 8))
            c.context.clip(to: CGRect(x: origin.x + 4, y: origin.y + 4, width: cell - 8, height: cell - 8))
            let fit = min(1, (cell - 30) / max(l.bounds.width, l.bounds.height))
            c.context.translateBy(x: origin.x + cell / 2, y: origin.y + cell / 2)
            c.context.scaleBy(x: fit, y: fit)
            c.context.translateBy(x: -l.bounds.center.x, y: -l.bounds.center.y)
            l.paint(c)
            c.context.restoreGState()
        }
    }) { ImageExport.writePNG(img, to: dir.appendingPathComponent("sheet.png")) }
    print("wrote sheet: " + shots.map(\.0).joined(separator: " | "))

    // Clips at 30 fps.
    func clip(_ name: String, seconds: Double, pet: CorgiPet, background: RGBA, view: Rect? = nil, scale: Double = 3,
              speed: Double = 1, script: (Int, CorgiPet) -> Void = { _, _ in }) {
        let frames = dir.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: frames)
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        var camera = pet.layers.first?.bounds.center ?? .zero
        var paint = 0.0
        let total = Int(seconds * 30)
        for f in 0..<total {
            script(f, pet)
            run(pet, speed / 30)
            guard let l = pet.layers.first else { continue }
            let area: Rect
            if let view { area = view } else {
                camera = Vec2.lerp(camera, l.bounds.center, 0.1)
                area = Rect(x: camera.x - 170, y: camera.y - 110, width: 340, height: 220)
            }
            let t0 = Date()
            let pointer = pointerAt?(clock)?.position
            if f % 30 == 0, pointer != nil { print("  \(name) \(f / 30)s: \(pet.statusLabel)") }
            if let img = ImageExport.render(area: area, scale: scale, background: background, draw: { canvas in
                l.paint(canvas)
                if let pointer {  // the pointer, as a small dark dot with a white ring
                    canvas.fill(.circle(pointer, 6), color: RGBA(1, 1, 1, 0.9))
                    canvas.fill(.circle(pointer, 4), color: RGBA(0.1, 0.1, 0.12, 0.9))
                }
            }) {
                paint += Date().timeIntervalSince(t0)
                ImageExport.writePNG(img, to: frames.appendingPathComponent(String(format: "%04d.png", f)))
            }
        }
        print(String(format: "%@: %d frames, %.2f ms render+paint per frame", name, total, paint / Double(total) * 1000))
    }

    let walk = desktopCorgi(21)
    let walkFrom = walk.simulation.locomotion.position
    clip("walk", seconds: 7, pet: walk, background: desk) { f, p in
        if f == 0 { p.goTo(walkFrom + Vec2(520, 120)) }
        if f == 105 { p.goTo(walkFrom + Vec2(80, -60)) }
    }
    clip("zoomies", seconds: 6, pet: desktopCorgi(23), background: desk, view: Rect(x: 400, y: 200, width: 600, height: 500), scale: 1.6) { f, p in
        if f == 0 { p.zoomiesNow() }
    }
    clip("lie-down", seconds: 7, pet: denCorgi(24), background: denColour, view: denArea) { f, p in
        if f == 20 { p.lieDownNow() }
        if f == 130 { p.getUpNow() }
    }
    clip("den-rest", seconds: 7, pet: denCorgi(25), background: denColour, view: denArea) { f, p in
        if f == 0 { p.lieDownNow() }
    }
    // The pointer circling near him, then stopping.
    let herder = desktopCorgi(41)
    herder.followsCursor = true
    herder.needs.energy = 0.9
    herder.needs.boredom = 0.8
    let hc = herder.simulation.locomotion.position + Vec2(170, 40)
    let start = clock
    pointerAt = { t in
        let u = t - start
        if u < 9 {
            let a = u * 2.2
            return CursorInput(position: hc + Vec2(150 * cos(a), 110 * sin(a)), velocity: Vec2(-330 * sin(a), 242 * cos(a)), stillTime: 0)
        }
        return CursorInput(position: hc + Vec2(150 * cos(19.8), 110 * sin(19.8)), stillTime: u - 9)
    }
    clip("pointer-near", seconds: 15, pet: herder, background: desk, view: Rect(x: hc.x - 330, y: hc.y - 230, width: 660, height: 460),
         scale: 1.6)
    let watcher = desktopCorgi(43)
    watcher.followsCursor = true
    let wp = watcher.simulation.locomotion.position + Vec2(210, 120)
    let wStart = clock
    pointerAt = { t in
        let u = t - wStart
        // A few quick moves, then still: he sits and watches, head tilted.
        let q = min(u, 2.4)
        return CursorInput(position: wp + Vec2(60 * sin(q * 3), 40 * cos(q * 2)), velocity: u < 2.4 ? Vec2(180, 80) : .zero,
                           stillTime: max(0, u - 2.4))
    }
    clip("watching", seconds: 9, pet: watcher, background: desk, view: Rect(x: wp.x - 330, y: wp.y - 260, width: 520, height: 380),
         scale: 2) { f, p in
        if f == 0 { p.goTo(p.simulation.locomotion.position + Vec2(10, 5)) }
        if f == 80, p.activityNow != .watch { p.watchNow() }
    }
    pointerAt = nil
    clip("lap", seconds: 9, pet: denCorgi(27, water: 0.85), background: denColour, view: denArea) { f, p in
        if f == 0 { p.drinkNow() }
    }
    clip("sleep", seconds: 9, pet: denCorgi(29), background: denColour, view: denArea) { f, p in
        if f == 0 { p.sleepNow() }
        if p.activityNow != .nap { p.sleepNow() }
    }

    // Paint cost alone into a pet-sized layer at 2x (what the app does).
    let pet = desktopCorgi(31)
    pet.goTo(pet.simulation.locomotion.position + Vec2(500, 0))
    run(pet, 1)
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
        pet.update(dt: 1.0 / 60, context: PetContext())
        pet.layers[0].paint(CGCanvas(context: ctx))
    }
    print(String(format: "step + paint: %.2f ms per frame (layer %dx%d px)", Date().timeIntervalSince(t0) / Double(n) * 1000, w, h))

    // His life in the notch room, at the size the room is drawn (a few
    // minutes): a clip at 6x speed and a sheet of stills.
    clip("room", seconds: 30, pet: denCorgi(33, water: 0.7), background: denColour, view: denArea, scale: 2 * roomScale * 2,
         speed: 6)
    let roomPet = denCorgi(35, water: 0.7)
    var stills: [PetLayer] = []
    for _ in 0..<24 {
        run(roomPet, 8)
        stills.append(roomPet.layers[0])
    }
    let rw = denArea.width, rh = denArea.height, rc = 6
    let sheetArea = Rect(x: 0, y: 0, width: Double(rc) * (rw + 12), height: Double(stills.count / rc) * (rh + 12))
    if let img = ImageExport.render(area: sheetArea, scale: 2 * roomScale, background: RGBA(0.1, 0.1, 0.1), draw: { canvas in
        let c = canvas as! CGCanvas
        for (i, l) in stills.enumerated() {
            let o = Vec2(Double(i % rc) * (rw + 12) + 6, Double(stills.count / rc - 1 - i / rc) * (rh + 12) + 6)
            c.context.saveGState()
            c.context.translateBy(x: o.x, y: o.y)
            c.context.setFillColor(denColour.cgColor)
            c.context.fill(CGRect(x: 0, y: 0, width: rw, height: rh))
            c.context.clip(to: CGRect(x: 0, y: 0, width: rw, height: rh))  // cropped as in the notch
            l.paint(c)
            c.context.restoreGState()
        }
    }) {
        ImageExport.writePNG(img, to: dir.appendingPathComponent("room-sheet.png"))
        print("wrote room-sheet.png (every 8 s)")
    }
}
