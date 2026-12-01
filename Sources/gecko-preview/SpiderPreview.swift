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

    // 3. Torn: a fast flick through the finished web, then a second later.
    let hub = builder.hubPosition ?? area.center
    let L = builder.bodyLength
    var torn: [[PetLayer]] = []
    let a = hub + Vec2(-3.2 * L, 1.2 * L), b = hub + Vec2(3.2 * L, -1.0 * L)
    run(builder, seconds: 0.25, cursor: { t in
        CursorInput(position: Vec2.lerp(a, b, min(1, t / 0.1)), velocity: (b - a) / 0.1)
    })
    torn.append(snapshot(builder.layers))
    run(builder, seconds: 1.2)
    torn.append(snapshot(builder.layers))
    run(builder, seconds: 1.6)
    torn.append(snapshot(builder.layers))
    save(ImageExport.render(area: Rect(x: 0, y: 0, width: area.width * 3, height: area.height), scale: 1.4, background: spLight) { canvas in
        for (i, layers) in torn.enumerated() {
            paintLayers(layers, on: canvas, shift: Vec2(Double(i) * area.width - area.minX, -area.minY))
        }
    }, dir.appendingPathComponent("web-torn.png"))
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
    let hubP = sitter.hubPosition!
    run(sitter, seconds: 1.0, cursor: { t in CursorInput(position: hubP + Vec2(0.4 * L, -1.0 * L) + Vec2(sin(t * 5), 0), stillTime: 0) })
    closeups.append((sitter.currentPose, sitter.state.rawValue))
    run(sitter, seconds: 2.2, cursor: { _ in CursorInput(position: hubP + Vec2(0.4 * L, -1.0 * L), stillTime: 1) })
    closeups.append((sitter.currentPose, sitter.state.rawValue))
    let sulker = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 9)
    run(sulker, seconds: 0.1)
    sulker.finishWebInstantly()
    run(sulker, seconds: 0.5)
    let h2 = sulker.hubPosition!
    run(sulker, seconds: 0.2, cursor: { t in
        let p = Vec2.lerp(h2 + Vec2(-3 * L, 0.3 * L), h2 + Vec2(3 * L, -0.1 * L), min(1, t / 0.08))
        return CursorInput(position: p, velocity: Vec2(75 * L, 0))
    })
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

    // 5. A web in a window's corner; the window closes.
    let win = SceneWindow(id: 1, frame: Rect(x: 300, y: 150, width: 1000, height: 700))
    let busy = DesktopScene(windows: [win, SceneWindow(id: 2, frame: Rect(x: 0, y: 0, width: 1600, height: 1000))])
    // Screen corners are all covered by window 2 (a wall-like window behind), so it picks window 1 or 2's corner.
    let inWindow = SpiderPet(length: L0, displays: [desk], start: desk.center, seed: 4)
    let scene1 = DesktopScene(windows: [win, SceneWindow(id: 3, frame: Rect(x: 0, y: 820, width: 1600, height: 180)),
                                        SceneWindow(id: 4, frame: Rect(x: 0, y: 0, width: 1600, height: 140))])
    _ = busy
    run(inWindow, seconds: 0.1, scene: scene1)
    inWindow.finishWebInstantly()
    run(inWindow, seconds: 2, scene: scene1)
    var frames: [[PetLayer]] = [snapshot(inWindow.layers)]
    print("window web at: \(inWindow.site?.key ?? "?")")
    let gone = DesktopScene(windows: Array(scene1.windows.dropFirst()))
    run(inWindow, seconds: 1.3, scene: gone)
    frames.append(snapshot(inWindow.layers))
    run(inWindow, seconds: 1.0, scene: gone)
    frames.append(snapshot(inWindow.layers))
    save(ImageExport.render(area: Rect(x: 0, y: 0, width: desk.width * 3, height: desk.height), scale: 0.45, background: RGBA(0.80, 0.84, 0.88)) { canvas in
        for (i, layers) in frames.enumerated() {
            let d = Vec2(Double(i) * desk.width, 0)
            if i == 0 {
                var p = GPath.polyline([win.frame.origin, Vec2(win.frame.maxX, win.frame.minY), Vec2(win.frame.maxX, win.frame.maxY), Vec2(win.frame.minX, win.frame.maxY)])
                p.close()
                canvas.fill(p.translated(by: d), color: RGBA(0.35, 0.37, 0.42))
            }
            paintLayers(layers, on: canvas, shift: d)
        }
    }, dir.appendingPathComponent("window-web.png"))
    print("after the window closed: \(inWindow.state.rawValue)")
}
