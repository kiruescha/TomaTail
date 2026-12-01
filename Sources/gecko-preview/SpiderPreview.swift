import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --spider
//   spider/states.png       – close-ups: walking, laying silk, waiting in the hub,
//                             threat (front legs up), sulking on a dragline, retreat
//   spider/build-light.png  – the web being built (frame → spokes → spiral → done)
//   spider/web-light.png    – finished web with the spider, light wallpaper
//   spider/web-dark.png     – the same on a dark wallpaper
//   spider/web-torn.png     – right after a fast pointer cut through it, then 1 s later
//   spider/window-web.png   – a web in a window's corner, the window closing (collapse)

private let spLight = RGBA(0.93, 0.93, 0.91)
private let spDark = RGBA(0.13, 0.14, 0.16)
private let desk = Rect(x: 0, y: 0, width: 1600, height: 1000)

/// Paints a pet's layers back to front, as the overlay windows stack them.
private func paintLayers(_ layers: [PetLayer], on canvas: GeckoCanvas, shift: Vec2 = .zero) {
    for l in layers.reversed() {
        if shift == .zero { l.paint(canvas) } else { l.paint(ShiftedCanvas(base: canvas, by: shift)) }
    }
}

/// Records drawing calls so a moment can be replayed later (layers paint
/// the live web, so a snapshot has to be taken when it happens).
private final class RecordingCanvas: GeckoCanvas {
    enum Op { case fill(GPath, RGBA), stroke(GPath, RGBA, Double) }
    var ops: [Op] = []
    func fill(_ path: GPath, color: RGBA) { ops.append(.fill(path, color)) }
    func stroke(_ path: GPath, color: RGBA, width: Double) { ops.append(.stroke(path, color, width)) }
    func group(opacity: Double, _ content: () -> Void) { content() }
}

/// A frozen copy of a pet's layers.
private func snapshot(_ layers: [PetLayer]) -> [PetLayer] {
    layers.map { l in
        let rec = RecordingCanvas()
        l.paint(rec)
        let ops = rec.ops
        var copy = l
        copy.paint = { c in
            for op in ops {
                switch op {
                case let .fill(p, col): c.fill(p, color: col)
                case let .stroke(p, col, w): c.stroke(p, color: col, width: w)
                }
            }
        }
        return copy
    }
}

/// Moves everything drawn by `d` (to lay out tiles in a sheet).
private struct ShiftedCanvas: GeckoCanvas {
    let base: GeckoCanvas
    let by: Vec2
    func fill(_ path: GPath, color: RGBA) { base.fill(path.translated(by: by), color: color) }
    func stroke(_ path: GPath, color: RGBA, width: Double) { base.stroke(path.translated(by: by), color: color, width: width) }
    func group(opacity: Double, _ content: () -> Void) { base.group(opacity: opacity, content) }
}

private func run(_ pet: SpiderPet, seconds: Double, scene: DesktopScene? = nil, cursor: ((Double) -> CursorInput?)? = nil,
                 every: Double? = nil, _ sample: ((Double) -> Void)? = nil) {
    var t = 0.0, next = 0.0
    let ctx = { (c: CursorInput?) in PetContext(cursor: c, scene: scene, displays: [desk]) }
    while t < seconds {
        pet.update(dt: 1.0 / 60, context: ctx(cursor?(t)))
        t += 1.0 / 60
        if let every, t >= next { sample?(t); next += every }
    }
}

private func save(_ image: CGImage?, _ url: URL) {
    if let image { ImageExport.writePNG(image, to: url) }
}

func renderSpiderPreviews(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let L0 = 110.0  // the medium size setting

    // 1. Building, in real time: snapshots at the end of each stage.
    let builder = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 7)
    var shots: [[PetLayer]] = [], labels: [String] = []
    var t = 0.0
    var lastKind: StrandKind?
    var transitions: [String] = []
    var lastState = builder.state
    while t < 400 {
        builder.update(dt: 1.0 / 60, context: PetContext(displays: [desk]))
        t += 1.0 / 60
        if builder.state != lastState {
            transitions.append(String(format: "%@ at %.0f s", builder.state.rawValue, t))
            lastState = builder.state
        }
        if let web = builder.web, builder.state == .building {
            let kind = web.toDo.first.map { web.strands[$0].kind }
            if kind != lastKind, web.builtCount > 0 {
                shots.append(snapshot(builder.layers)); labels.append("\(lastKind.map { "\($0)" } ?? "start") done")
                lastKind = kind
            }
            // Mid-spiral.
            if kind == .spiral, labels.last != "mid spiral",
               web.toDo.count < web.strands.filter({ $0.kind == .spiral }).count / 2 {
                shots.append(snapshot(builder.layers)); labels.append("mid spiral")
            }
        }
        if builder.state == .waiting && builder.time > 5 && t > (builder.lastBuildDuration ?? 0) + 8 { break }
    }
    shots.append(snapshot(builder.layers)); labels.append("done")
    print("spider build: " + transitions.joined(separator: ", "))
    print(String(format: "spider build took %.0f s (L = %.0f pt, %d strands, %d particles)",
                 builder.lastBuildDuration ?? -1, builder.bodyLength, builder.web?.strands.count ?? 0, builder.web?.particles.count ?? 0))
    guard let web = builder.web else { return }
    let area = web.designBounds.insetBy(-0.6 * builder.bodyLength)
    let tiles = min(shots.count, 6)
    let sheet = Rect(x: 0, y: 0, width: area.width * Double(tiles), height: area.height)
    save(ImageExport.render(area: sheet, scale: 1.2, background: RGBA(0.62, 0.66, 0.72)) { canvas in
        for i in 0..<tiles {
            let idx = shots.count - tiles + i
            paintLayers(shots[idx], on: canvas, shift: Vec2(Double(i) * area.width - area.minX, -area.minY))
        }
    }, dir.appendingPathComponent("build-light.png"))
    print("build stages: " + labels.suffix(tiles).joined(separator: " | "))

    // 2. Finished web on white, light grey, dark and a busy colourful background.
    let finished = snapshot(builder.layers)
    let bgs: [(String, RGBA)] = [("white", RGBA(1, 1, 1)), ("grey", RGBA(0.85, 0.85, 0.84)), ("dark", spDark), ("busy", RGBA(0.3, 0.5, 0.8))]
    save(ImageExport.render(area: Rect(x: 0, y: 0, width: area.width * 4, height: area.height), scale: 1.5, background: nil) { canvas in
        for (i, (name, bg)) in bgs.enumerated() {
            let d = Vec2(Double(i) * area.width, 0)
            var tile = GPath.polyline([d, d + Vec2(area.width, 0), d + Vec2(area.width, area.height), d + Vec2(0, area.height)])
            tile.close()
            canvas.fill(tile, color: bg)
            if name == "busy" {
                // Colourful blobs, like a photo wallpaper.
                var rng = SeededRandom(seed: 3)
                for _ in 0..<28 {
                    let c = d + Vec2(rng.range(0, area.width), rng.range(0, area.height))
                    canvas.fill(.circle(c, rng.range(15, 70)),
                                color: RGBA(rng.range(0.2, 1), rng.range(0.2, 0.9), rng.range(0.1, 0.8)))
                }
            }
            paintLayers(finished, on: canvas, shift: d - area.origin)
        }
    }, dir.appendingPathComponent("web-backgrounds.png"))
    for (name, bg) in [("web-light.png", spLight), ("web-dark.png", spDark)] {
        save(ImageExport.render(area: area, scale: 2, background: bg) { paintLayers(finished, on: $0) },
             dir.appendingPathComponent(name))
    }

    // 3. A slow poke (ripple) and then a fast cut (tear), as frame sequences.
    let L = builder.bodyLength
    let o = builder.site!.origin, n = builder.site!.base.inward, R = builder.tuning.webRadius * L
    func atWeb(_ u: Double, _ v: Double) -> Vec2 { o + Vec2(n.x * u * R, n.y * v * R) }
    var poke: [[PetLayer]] = []
    let p0 = atWeb(0.6, 0.15), p1 = atWeb(0.4, 0.42)
    run(builder, seconds: 0.4, cursor: { t in CursorInput(position: Vec2.lerp(p0, p1, min(1, t / 0.4))) })
    poke.append(snapshot(builder.layers))
    for _ in 0..<5 {
        run(builder, seconds: 0.2)
        poke.append(snapshot(builder.layers))
    }
    var torn: [[PetLayer]] = []
    let a = atWeb(0.95, 0.1), b = atWeb(0.1, 0.95)
    run(builder, seconds: 0.25, cursor: { t in CursorInput(position: Vec2.lerp(a, b, min(1, t / 0.1))) })
    torn.append(snapshot(builder.layers))
    for _ in 0..<5 {
        run(builder, seconds: 0.4)
        torn.append(snapshot(builder.layers))
    }
    for (name, frames) in [("web-poke.png", poke), ("web-torn.png", torn)] {
        save(ImageExport.render(area: Rect(x: 0, y: 0, width: area.width * 3, height: area.height * 2), scale: 1.2, background: spLight) { canvas in
            for (i, layers) in frames.enumerated() {
                paintLayers(layers, on: canvas, shift: Vec2(Double(i % 3) * area.width - area.minX, Double(1 - i / 3) * area.height - area.minY))
            }
        }, dir.appendingPathComponent(name))
    }
    print("after the cut: \(builder.state.rawValue), \(builder.web?.toDo.count ?? 0) strands to repair")

    // 4. Close-ups of the spider in each state.
    var closeups: [(SpiderPose, String)] = []
    let fresh = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 3)
    run(fresh, seconds: 0.8)
    closeups.append((fresh.currentPose, "walk"))
    let laying = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 3, buildSpeed: 1)
    run(laying, seconds: 60)
    closeups.append((laying.currentPose, laying.state.rawValue))
    let sitter = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 5)
    run(sitter, seconds: 0.1)
    sitter.finishWebInstantly()
    run(sitter, seconds: 3.4)
    closeups.append((sitter.currentPose, "waiting"))
    let wp = sitter.currentPose
    save(ImageExport.render(area: wp.bounds, scale: 6, background: spLight) { SpiderPainter().paint(wp, on: $0) },
         dir.appendingPathComponent("closeup-waiting.png"))
    run(sitter, seconds: 1.0, cursor: { t in CursorInput(position: sitter.position + Vec2(0.4 * L, -1.0 * L) + Vec2(sin(t * 5), 0), stillTime: 0) })
    closeups.append((sitter.currentPose, sitter.state.rawValue))
    run(sitter, seconds: 2.6, cursor: { _ in CursorInput(position: sitter.position + Vec2(0.4 * L, -1.0 * L), stillTime: 1) })
    closeups.append((sitter.currentPose, sitter.state.rawValue))
    let sulker = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 9)
    run(sulker, seconds: 0.1)
    sulker.finishWebInstantly()
    run(sulker, seconds: 0.5)
    let so = sulker.site!.origin, sn = sulker.site!.base.inward
    let c0 = so + Vec2(sn.x * 0.95 * R, sn.y * 0.1 * R), c1 = so + Vec2(sn.x * 0.1 * R, sn.y * 0.95 * R)
    run(sulker, seconds: 0.2, cursor: { t in CursorInput(position: Vec2.lerp(c0, c1, min(1, t / 0.08))) })
    run(sulker, seconds: 2.0)
    closeups.append((sulker.currentPose, sulker.state.rawValue))
    let painter = SpiderPainter()
    let tile = 3.2 * L
    let csheet = Rect(x: 0, y: 0, width: tile * Double(closeups.count), height: tile)
    save(ImageExport.render(area: csheet, scale: 3, background: spLight) { canvas in
        for (i, (pose, _)) in closeups.enumerated() {
            let shift = Vec2(Double(i) * tile + tile / 2, tile / 2) - pose.position
            painter.paint(pose, on: ShiftedCanvas(base: canvas, by: shift))
        }
    }, dir.appendingPathComponent("states.png"))
    print("close-ups: " + closeups.map(\.1).joined(separator: ", "))

    // 5. The top-left corner of a screen with a maximised window and the menu
    //    bar: the web starts right at the corner under the menu bar, on top
    //    of the window.
    let screen = Rect(x: 0, y: 0, width: 1440, height: 900)
    let visible = Rect(x: 0, y: 0, width: 1440, height: 876)  // below a 24 pt menu bar
    let maxed = SceneWindow(id: 1, frame: visible)
    let scene = DesktopScene(windows: [maxed], walls: [1])
    let topLeft = SpiderPet(length: 80, displays: [visible], start: visible.center, seed: 6)
    for _ in 0..<6 { topLeft.update(dt: 1.0 / 60, context: PetContext(scene: scene, displays: [visible])) }
    topLeft.finishWebInstantly()
    for _ in 0..<(60 * 4) { topLeft.update(dt: 1.0 / 60, context: PetContext(scene: scene, displays: [visible])) }
    let shot = snapshot(topLeft.layers)
    print("top-left: web at \(topLeft.site?.key ?? "?"), layers \(topLeft.layers.map { "\($0.drawLayer)" })")
    let view = Rect(x: 0, y: 900 - 420, width: 560, height: 420)
    save(ImageExport.render(area: view, scale: 2, background: RGBA(0.12, 0.13, 0.15)) { canvas in
        func box(_ r: Rect, _ c: RGBA) {
            var p = GPath.polyline([r.origin, Vec2(r.maxX, r.minY), Vec2(r.maxX, r.maxY), Vec2(r.minX, r.maxY)]); p.close()
            canvas.fill(p, color: c)
        }
        box(Rect(x: 0, y: 876, width: 1440, height: 24), RGBA(0.05, 0.05, 0.07))          // menu bar
        box(Rect(x: 0, y: 0, width: 1440, height: 876), RGBA(0.16, 0.17, 0.19))            // the maximised window
        box(Rect(x: 0, y: 820, width: 1440, height: 56), RGBA(0.22, 0.23, 0.26))           // its toolbar
        for (i, c) in [RGBA(1, 0.37, 0.34), RGBA(1, 0.74, 0.18), RGBA(0.16, 0.79, 0.25)].enumerated() {
            canvas.fill(.circle(Vec2(22 + Double(i) * 20, 848), 6), color: c)
        }
        paintLayers(shot, on: canvas)
    }, dir.appendingPathComponent("top-left-maximised.png"))
    _ = screen
}
