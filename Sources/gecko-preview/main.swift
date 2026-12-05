import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] [seconds]
//
// Simulates the gecko offscreen and writes PNGs, so the character and its
// movement can be reviewed without the overlay (and without Screen Recording
// permission):
//   closeup.png        – one frame at 4x, resting pose
//   sheet-light.png    – 16 frames over time on a light background
//   sheet-dark.png     – the same on a dark background
//   frames/NNNN.png    – every frame at 30 fps (turn into a video with ffmpeg)

//   gecko-preview [output-dir] --states
//   states/<state>.png – close-up contact sheet per animation state (8 frames,
//                        camera following the gecko)
//   states/cursor-<scenario>.png – Phase 3 cursor scenarios with a scripted
//                        pointer (red ring): notice, approach, watch, follow,
//                        startle, pounce
//   states/window-<scenario>.png – Phase 4 window scenarios: hide (and peek),
//                        ride, covered (sneaks out), closed (drops)

//   gecko-preview [output-dir] --corgi – Leo, the painted corgi (see CorgiPreview.swift)

//   gecko-preview [output-dir] --gecko-mesh [seconds] – the painted gecko
//   (sheet, close-ups, clip frames, paint time; see GeckoMeshPreview.swift)

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args.count > 1 ? args[1] : "preview", isDirectory: true)
if args.contains("--bench") {
    benchmarkDrawing()
    exit(0)
}
if args.contains("--icon") {
    renderAppIcon(to: out)
    exit(0)
}
if args.contains("--walk-trace") { traceWalk(); exit(0) }
if args.contains("--tongue-debug") { debugTongue(); exit(0) }
if args.contains("--colour-study") { renderColourStudy(to: out.appendingPathComponent("colour", isDirectory: true)); exit(0) }
if args.contains("--walk-study") {
    renderWalkStudy(to: out.appendingPathComponent("walk", isDirectory: true))
    exit(0)
}
if args.contains("--gecko-mesh") {
    let i = args.firstIndex(of: "--gecko-mesh")!
    let secs = i + 1 < args.count ? Double(args[i + 1]) ?? 14 : 14
    renderGeckoMeshPreviews(to: out.appendingPathComponent("gecko-mesh", isDirectory: true), seconds: secs)
    exit(0)
}
if args.contains("--mesh") {
    let i = args.firstIndex(of: "--mesh")!
    let secs = i + 1 < args.count ? Double(args[i + 1]) ?? 14 : 14
    renderMeshPreviews(to: out.appendingPathComponent("mesh", isDirectory: true), seconds: secs)
    exit(0)
}
if args.contains("--corgi") {
    renderCorgiPreviews(to: out.appendingPathComponent("leo", isDirectory: true))
    exit(0)
}
if args.contains("--chameleon") {
    renderChameleonPreviews(to: out.appendingPathComponent("chameleon", isDirectory: true))
    exit(0)
}
if args.contains("--spider") {
    renderSpiderPreviews(to: out.appendingPathComponent("spider", isDirectory: true))
    exit(0)
}
if args.contains("--states") {
    renderStateSheets(to: out.appendingPathComponent("states", isDirectory: true))
    renderCursorSheets(to: out.appendingPathComponent("states", isDirectory: true))
    renderWindowSheets(to: out.appendingPathComponent("states", isDirectory: true))
    exit(0)
}
let seconds = args.count > 2 ? Double(args[2]) ?? 12 : 12
let framesDir = out.appendingPathComponent("frames", isDirectory: true)
try? FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)

let worldRect = Rect(x: 0, y: 0, width: 720, height: 450)
let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [worldRect]),
                          start: worldRect.center, heading: 0.4, seed: 42)
let painter = GeckoPainter()
let light = RGBA(0.93, 0.93, 0.91), dark = RGBA(0.13, 0.14, 0.16)

// Let the pose settle, then a close-up.
for _ in 0..<60 { sim.step(dt: 1.0 / 60) }
let p0 = sim.pose()
if let img = ImageExport.render(area: p0.bounds, scale: 4, background: light, draw: { painter.paint(p0, on: $0) }) {
    ImageExport.writePNG(img, to: out.appendingPathComponent("closeup.png"))
}

// Frames.
let fps = 30.0
let total = Int(seconds * fps)
var sheetPoses: [GeckoPose] = []
var maxHeadStep = 0.0
var lastHead: Vec2?
for f in 0..<total {
    for _ in 0..<2 { sim.step(dt: 1 / (fps * 2)) }
    let pose = sim.pose()
    let head = pose.body[0].point
    if let lastHead { maxHeadStep = max(maxHeadStep, head.distance(to: lastHead)) }
    lastHead = head
    if f % max(1, total / 16) == 0, sheetPoses.count < 16 { sheetPoses.append(pose) }
    if let img = ImageExport.render(area: worldRect, scale: 1, background: light, draw: { painter.paint(pose, on: $0) }) {
        ImageExport.writePNG(img, to: framesDir.appendingPathComponent(String(format: "%04d.png", f)))
    }
}

// Contact sheets: 4×4 grid of world-sized tiles, each with one frame.
for (name, bg) in [("sheet-light.png", light), ("sheet-dark.png", dark)] {
    let tileScale = 0.5
    let sheet = Rect(x: 0, y: 0, width: worldRect.width * 4, height: worldRect.height * 4)
    let img = ImageExport.render(area: sheet, scale: tileScale, background: bg) { canvas in
        for (i, pose) in sheetPoses.enumerated() {
            let col = Double(i % 4), row = Double(3 - i / 4)
            let shifted = shift(pose, by: Vec2(col * worldRect.width, row * worldRect.height))
            painter.paint(shifted, on: canvas)
        }
    }
    if let img { ImageExport.writePNG(img, to: out.appendingPathComponent(name)) }
}

print("wrote \(total) frames to \(out.path); largest per-frame head move \(String(format: "%.1f", maxHeadStep)) pt")

func shift(_ p: GeckoPose, by d: Vec2) -> GeckoPose {
    var q = p
    q.body = p.body.map { var b = $0; b.point += d; return b }
    q.legs = p.legs.map { var l = $0; l.attach += d; l.knee += d; l.foot += d; return l }
    q.eyes = p.eyes.map { var e = $0; e.center += d; return e }
    return q
}

/// One sheet per behaviour state: the state is forced, then 8 frames are
/// sampled over `span` seconds with the camera centred on the gecko.
func renderStateSheets(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let painter = GeckoPainter()
    let bg = RGBA(0.93, 0.93, 0.91)
    // (state, settle seconds in a lead-in state, sampled span)
    let plans: [(BehaviourState, BehaviourState?, Double, Double)] = [
        (.idle, nil, 0, 4), (.walk, nil, 0, 2.0), (.run, nil, 0, 1.2), (.look, nil, 0, 4),
        (.climb, nil, 0, 3.2), (.grip, .walk, 1.6, 0.7), (.fall, nil, 0, 1.6), (.sleep, .sleep, 5, 12),
        (.waking, .sleep, 6, 2.0), (.curious, nil, 0, 3.2),
    ]
    let L = 110.0
    let world = World(areas: [Rect(x: 0, y: 0, width: 1400, height: 1000)])
    for (state, leadIn, settle, span) in plans {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: Vec2(700, 760), heading: 0.3, seed: 11)
        for _ in 0..<10 { sim.step(dt: 1.0 / 60) }
        if let leadIn {
            sim.force(leadIn)
            for _ in 0..<Int(settle * 60) { sim.step(dt: 1.0 / 60) }
        }
        if state != leadIn || settle == 0 { sim.force(state) }
        var poses: [GeckoPose] = []
        let frames = Int(span * 60)
        for f in 0..<frames {
            if f % max(1, frames / 8) == 0, poses.count < 8 { poses.append(sim.pose()) }
            sim.step(dt: 1.0 / 60)
        }
        let tile = 1.75 * L, scale = 2.5
        let sheet = Rect(x: 0, y: 0, width: tile * 4, height: tile * 2)
        let img = ImageExport.render(area: sheet, scale: scale, background: bg) { canvas in
            for (i, pose) in poses.enumerated() {
                let c = pose.bounds.center
                let origin = Vec2(Double(i % 4) * tile, Double(1 - i / 4) * tile)
                painter.paint(shift(pose, by: origin + Vec2(tile / 2, tile / 2) - c), on: canvas)
            }
        }
        if let img { ImageExport.writePNG(img, to: dir.appendingPathComponent("\(state.rawValue).png")) }
        print("\(state.rawValue): \(poses.count) frames, ended in \(sim.state.rawValue)")
    }
}

/// Cursor scenarios (Phase 3): a scripted pointer, drawn as a small ring in
/// each tile. states/cursor-<name>.png, 8 frames each.
func renderCursorSheets(to dir: URL) {
    let painter = GeckoPainter()
    let bg = RGBA(0.93, 0.93, 0.91)
    let L = 110.0
    let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])
    let start = Vec2(700, 500)
    func wiggle(_ c: Vec2, _ t: Double) -> CursorInput {
        CursorInput(position: c + Vec2(cos(3 * t), sin(3 * t)) * 25, velocity: Vec2(-sin(3 * t), cos(3 * t)) * 75)
    }
    // (name, lead-in seconds, sampled span, pointer script)
    let spot = start + Vec2(1.8 * L, 0.9 * L)
    let scenarios: [(String, Double, Double, (Double, GeckoSimulation) -> CursorInput?)] = [
        ("notice", 0, 2.0, { t, _ in wiggle(spot, t) }),
        ("approach", 2.0, 3.0, { t, _ in t < 1.5 ? wiggle(start + Vec2(1.5, 0.4) * L, t)
                                               : CursorInput(position: start + Vec2(4.2, 1.5) * L, stillTime: t - 1.5) }),
        ("watch", 1.5, 4.0, { t, _ in t < 1.5 ? wiggle(spot, t)
                                            : CursorInput(position: spot + Vec2(0, 60 * sin(0.8 * t)), velocity: Vec2(0, 48 * cos(0.8 * t))) }),
        ("follow", 1.5, 3.0, { t, _ in t < 1.5 ? wiggle(spot, t)
                                             : CursorInput(position: spot + Vec2((t - 1.5) * 2.2 * L, 0), velocity: Vec2(2.2 * L, 0)) }),
        ("startle", 0.5, 2.6, { t, _ in
            if t < 0.5 { return CursorInput(position: Vec2(100, 900), stillTime: 5) }
            let x = start.x - 4 * L + (t - 0.5) * 25 * L
            return x < start.x + 4 * L ? CursorInput(position: Vec2(x, start.y + 0.3 * L), velocity: Vec2(25 * L, 0))
                                       : CursorInput(position: Vec2(start.x + 4 * L, start.y + 0.3 * L), stillTime: t - 0.8) }),
        ("pounce", 5.0, 2.4, { t, _ in t < 1.5 ? wiggle(start + Vec2(1.7 * L, 0), t)
                                             : CursorInput(position: start + Vec2(1.7 * L, 0), stillTime: t - 1.5) }),
    ]
    for (name, lead, span, script) in scenarios {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: start, heading: 0, seed: 11)
        sim.force(.idle)
        var t = 0.0
        var visited: [BehaviourState] = [sim.state]
        func step() {
            t += 1.0 / 60
            sim.step(dt: 1.0 / 60, cursor: script(t, sim))
            if visited.last != sim.state { visited.append(sim.state) }
        }
        for _ in 0..<Int(lead * 60) { step() }
        var frames: [(GeckoPose, Vec2?)] = []
        let n = Int(span * 60)
        for f in 0..<n {
            if f % max(1, n / 8) == 0, frames.count < 8 { frames.append((sim.pose(), sim.cursor?.position)) }
            step()
        }
        // Each tile is centred between the gecko and the pointer.
        let tile = 3.6 * L, scale = 1.6
        let sheet = Rect(x: 0, y: 0, width: tile * 4, height: tile * 2)
        let img = ImageExport.render(area: sheet, scale: scale, background: bg) { canvas in
            for (i, (pose, cursor)) in frames.enumerated() {
                var c = pose.bounds.center
                if let cursor { c = Vec2.lerp(c, cursor, 0.35) }
                let d = Vec2(Double(i % 4) * tile, Double(1 - i / 4) * tile) + Vec2(tile / 2, tile / 2) - c
                painter.paint(shift(pose, by: d), on: canvas)
                if let cursor {
                    canvas.fill(.circle(cursor + d, 6), color: RGBA(0.85, 0.25, 0.2))
                    canvas.fill(.circle(cursor + d, 3), color: bg)
                }
            }
        }
        if let img { ImageExport.writePNG(img, to: dir.appendingPathComponent("cursor-\(name).png")) }
        print("cursor-\(name): " + visited.map(\.rawValue).joined(separator: " → "))
    }
}

/// Window scenarios (Phase 4): windows drawn as plain panels, the gecko
/// painted at its layer (windows in front of it painted over it).
/// states/window-<name>.png, 8 frames each.
func rectPath(_ r: Rect) -> GPath {
    var p = GPath.polyline([Vec2(r.minX, r.minY), Vec2(r.maxX, r.minY), Vec2(r.maxX, r.maxY), Vec2(r.minX, r.maxY)])
    p.close()
    return p
}

func renderWindowSheets(to dir: URL) {
    let painter = GeckoPainter()
    let bg = RGBA(0.80, 0.84, 0.88)
    let L = 110.0
    let world = World(areas: [Rect(x: 0, y: 0, width: 1600, height: 1000)])
    let main = Rect(x: 600, y: 250, width: 700, height: 500)
    func scene(_ f: Rect) -> DesktopScene { DesktopScene(windows: [SceneWindow(id: 1, frame: f)]) }
    // (name, start, state to force, span, scene script)
    let scenarios: [(String, Vec2, BehaviourState?, Double, (Double) -> DesktopScene)] = [
        ("hide", Vec2(350, 500), .hide, 22, { _ in scene(main) }),
        ("ride", Vec2(900, 500), .idle, 2.4, { t in var f = main; f.origin += Vec2(-260, -60) * min(t, 1.6); return scene(f) }),
        ("covered", Vec2(500, 500), .idle, 6, { t in t < 0.5 ? .empty : scene(Rect(x: 250, y: 250, width: 600, height: 500)) }),
        ("closed", Vec2(900, 500), .idle, 2.4, { t in t < 0.5 ? scene(main) : .empty }),
    ]
    for (name, start, state, span, script) in scenarios {
        let sim = GeckoSimulation(settings: .init(length: L), world: world, start: start, heading: 0, seed: 5)
        sim.step(dt: 1.0 / 60, scene: script(0))
        if let state { sim.force(state) }
        var t = 0.0
        var visited: [BehaviourState] = [sim.state]
        var frames: [(GeckoPose, DesktopScene, Surface)] = []
        let n = Int(span * 60)
        for f in 0..<n {
            if f % max(1, n / 8) == 0, frames.count < 8 { frames.append((sim.pose(), sim.surfaces.scene, sim.surfaces.drawSurface)) }
            t += 1.0 / 60
            sim.step(dt: 1.0 / 60, scene: script(t))
            if visited.last != sim.state { visited.append(sim.state) }
        }
        // Each tile shows the whole 1600×1000 desktop, scaled down.
        let tileW = 1600.0, tileH = 1000.0
        let sheet = Rect(x: 0, y: 0, width: tileW * 4, height: tileH * 2)
        let img = ImageExport.render(area: sheet, scale: 0.4, background: RGBA(1, 1, 1)) { canvas in
            for (i, (pose, sc, layer)) in frames.enumerated() {
                let d = Vec2(Double(i % 4) * tileW, Double(1 - i / 4) * tileH)
                canvas.fill(rectPath(Rect(x: d.x + 8, y: d.y + 8, width: tileW - 16, height: tileH - 16)), color: bg)
                let depth = sc.depth(of: layer)
                func panel(_ w: SceneWindow) {
                    let r = Rect(x: w.frame.minX + d.x, y: w.frame.minY + d.y, width: w.frame.width, height: w.frame.height)
                    canvas.fill(rectPath(r), color: RGBA(0.97, 0.97, 0.96))
                    canvas.fill(rectPath(Rect(x: r.minX, y: r.maxY - 28, width: r.width, height: 28)), color: RGBA(0.88, 0.88, 0.87))
                }
                for w in sc.windows.dropFirst(depth).reversed() { panel(w) }  // behind the gecko
                painter.paint(shift(pose, by: d), on: canvas)
                for w in sc.windows.prefix(depth).reversed() { panel(w) }      // in front of it
            }
        }
        if let img { ImageExport.writePNG(img, to: dir.appendingPathComponent("window-\(name).png")) }
        print("window-\(name): " + visited.map(\.rawValue).joined(separator: " → ") + ", ends on \(sim.surface)")
    }
}

/// `gecko-preview - --bench`: average cost of painting one frame at 2x into
/// a gecko-sized bitmap, as the overlay does (simulation excluded).
func benchmarkDrawing() {
    let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [Rect(x: 0, y: 0, width: 1400, height: 900)]), seed: 4)
    var poses: [GeckoPose] = []
    for i in 0..<(60 * 60) { sim.step(dt: 1.0 / 60); if i % 6 == 0 { poses.append(sim.pose()) } }
    let painter = GeckoPainter()
    let ctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let start = Date()
    var n = 0
    for _ in 0..<5 {
        for p in poses {
            ctx.clear(CGRect(x: 0, y: 0, width: 400, height: 400))
            ctx.saveGState()
            ctx.scaleBy(x: 2, y: 2)
            let b = p.bounds
            ctx.translateBy(x: -b.minX, y: -b.minY)
            painter.paint(p, on: CGCanvas(context: ctx))
            ctx.restoreGState()
            n += 1
        }
    }
    let ms = Date().timeIntervalSince(start) / Double(n) * 1000
    print(String(format: "%d frames, %.3f ms per frame", n, ms))
}
