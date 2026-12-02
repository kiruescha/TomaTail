import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --snake
//   snake/look.png    – look sheet: close-ups (lying, gliding, coiled, head up,
//                       tongue, wrapped round the pointer) on snakeLight and snakeDark
//   snake/hunt.mp4    – the real behaviour with a scripted pointer: gliding,
//                       noticing a still pointer, stalk, strike, wrap, squeeze,
//                       release when it moves, gliding off
//   snake/coil.mp4    – gliding, then coiling up to rest

private struct Shifted: GeckoCanvas {
    let base: GeckoCanvas
    let by: Vec2
    func fill(_ path: GPath, color: RGBA) { base.fill(path.translated(by: by), color: color) }
    func stroke(_ path: GPath, color: RGBA, width: Double) { base.stroke(path.translated(by: by), color: color, width: width) }
    func group(opacity: Double, _ content: () -> Void) { base.group(opacity: opacity, content) }
    func clip(_ path: GPath, _ content: () -> Void) { base.clip(path.translated(by: by), content) }
}

/// The standard arrow pointer, hot spot at `p` (y up).
private func drawPointer(at p: Vec2, on canvas: GeckoCanvas) {
    let shape: [Vec2] = [(0, 0), (0, -17), (4.2, -13.2), (7, -19.6), (9.6, -18.5), (6.9, -12.3), (12.2, -12.3)].map { Vec2($0.0, $0.1) }
    let path = GPath.polyline(shape.map { p + $0 })
    var closed = path
    closed.close()
    canvas.stroke(closed, color: RGBA(1, 1, 1), width: 2.2)
    canvas.fill(closed, color: RGBA(0.05, 0.05, 0.05))
}

private let snakeLight = RGBA(0.93, 0.93, 0.91), snakeDark = RGBA(0.14, 0.15, 0.17)
private let world = Rect(x: 0, y: 0, width: 960, height: 600)

private func makeSnake(seed: UInt64 = 5, head: Vec2 = Vec2(480, 300), heading: Double = 0.3) -> SnakePet {
    let s = SnakePet(length: 110, displays: [world], start: head, seed: seed)
    s.place(head: head, heading: heading)
    return s
}

private func run(_ s: SnakePet, _ seconds: Double, cursor: ((Double) -> CursorInput?)? = nil, t0: Double = 0) {
    var t = 0.0
    while t < seconds {
        s.update(dt: 1.0 / 60, context: PetContext(cursor: cursor?(t0 + t), displays: [world]))
        t += 1.0 / 60
    }
}

private struct Tile {
    var title: String
    var background: RGBA
    var pose: SnakePose
    var pointer: Vec2?
    var focus: Vec2?
}

private func writeSheet(_ tiles: [Tile], columns: Int, size: Double, scale: Double, painter: SnakePainter, to url: URL) {
    let rows = (tiles.count + columns - 1) / columns
    let area = Rect(x: 0, y: 0, width: Double(columns) * size, height: Double(rows) * size)
    let img = ImageExport.render(area: area, scale: scale, background: RGBA(1, 1, 1)) { canvas in
        for (i, t) in tiles.enumerated() {
            let col = Double(i % columns), row = Double(rows - 1 - i / columns)
            let origin = Vec2(col * size, row * size)
            var bg = GPath()
            bg.move(origin + Vec2(2, 2)); bg.line(origin + Vec2(size - 2, 2))
            bg.line(origin + Vec2(size - 2, size - 2)); bg.line(origin + Vec2(2, size - 2)); bg.close()
            canvas.fill(bg, color: t.background)
            canvas.clip(bg) {
            let centre = t.focus ?? t.pointer.map { $0 + Vec2(5, -8) } ?? t.pose.bounds.center
            let c = Shifted(base: canvas, by: origin + Vec2(size / 2, size / 2) - centre)
            painter.paint(t.pose, on: c)
            if let p = t.pointer { drawPointer(at: p, on: c) }
            }
        }
    }
    if let img { ImageExport.writePNG(img, to: url) }
    print("wrote \(url.path): " + tiles.map(\.title).joined(separator: " | "))
}

/// Streams frames into ffmpeg as raw RGBA.
private final class Video {
    let process = Process()
    let pipe = Pipe()
    let width: Int, height: Int
    init?(url: URL, width: Int, height: Int, fps: Int) {
        self.width = width; self.height = height
        let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.fileExists(atPath: $0) }
        guard let ffmpeg else { print("ffmpeg not found"); return nil }
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(width)x\(height)",
                             "-r", "\(fps)", "-i", "-", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "18",
                             "-preset", "medium", "-movflags", "+faststart", url.path]
        process.standardInput = pipe
        try? process.run()
    }
    func add(_ draw: (GeckoCanvas) -> Void, area: Rect, scale: Double, background: RGBA) {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(background.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Bitmap memory is top row first, which is what ffmpeg expects.
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.translateBy(x: -area.minX, y: -area.minY)
        draw(CGCanvas(context: ctx))
        guard let data = ctx.data else { return }
        pipe.fileHandleForWriting.write(Data(bytes: data, count: width * height * 4))
    }
    func finish() {
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
    }
}

func renderSnakePreviews(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let painter = SnakePainter()
    var tiles: [Tile] = []

    // Lying in a relaxed S after a glide.
    let lying = makeSnake(seed: 3, head: Vec2(300, 300), heading: 0.2)
    lying.force(.glide)
    run(lying, 3.5)
    lying.force(.idle)
    run(lying, 1.2)
    tiles.append(Tile(title: "lying", background: snakeLight, pose: lying.makePose()))

    let glider = makeSnake(seed: 4, head: Vec2(300, 300), heading: -0.4)
    glider.force(.glide)
    run(glider, 2.6)
    tiles.append(Tile(title: "gliding", background: snakeLight, pose: glider.makePose()))

    let coiled = makeSnake(seed: 6, head: Vec2(400, 300), heading: 1.0)
    coiled.force(.glide)
    run(coiled, 2.0)
    coiled.force(.coilUp)
    run(coiled, 10)
    do {
        let pts = coiled.makePose().points
        let c = pts.reduce(Vec2.zero, +) / Double(pts.count)
        print("coil radii", stride(from: 0, to: pts.count, by: 4).map { String(format: "%.0f", pts[$0].distance(to: c)) }, "progress", coiled.coilProgress)
    }
    tiles.append(Tile(title: "coiled (\(coiled.state.rawValue))", background: snakeLight, pose: coiled.makePose()))

    // Head up, tongue out.
    let up = makeSnake(seed: 7, head: Vec2(300, 300), heading: 0.5)
    up.force(.glide)
    run(up, 2.4)
    let target = up.head + Vec2(150, 60)
    let still = { (t: Double) -> CursorInput? in CursorInput(position: target, stillTime: 2 + t) }
    up.force(.notice)
    run(up, 1.0, cursor: still)
    var upPose = up.makePose()
    upPose.tongueOut = 1
    upPose.tongueFlick = 1.2
    tiles.append(Tile(title: "head up, tongue", background: snakeLight, pose: upPose))

    // Wrapped round the pointer.
    let hunter = makeSnake(seed: 8, head: Vec2(380, 300), heading: 0.15)
    hunter.force(.glide)
    run(hunter, 2.0)
    let prey = hunter.head + Vec2(110, 40)
    let held = { (t: Double) -> CursorInput? in CursorInput(position: prey, stillTime: 9 + t) }
    hunter.force(.notice)
    var waited = 0.0
    while hunter.state != .squeeze && waited < 20 { run(hunter, 0.1, cursor: held, t0: waited); waited += 0.1 }
    run(hunter, 2.2, cursor: held, t0: waited)
    tiles.append(Tile(title: "wrapped (\(hunter.state.rawValue))", background: snakeLight, pose: hunter.makePose(), pointer: prey))
    tiles.append(Tile(title: "wrapped, dark", background: snakeDark, pose: hunter.makePose(), pointer: prey))
    tiles.append(Tile(title: "lying, dark", background: snakeDark, pose: lying.makePose()))
    tiles.append(Tile(title: "coiled, dark", background: snakeDark, pose: coiled.makePose()))
    writeSheet(tiles, columns: 4, size: 300, scale: 3, painter: painter, to: dir.appendingPathComponent("look.png"))

    // Close-up of the head and the coil, bigger.
    writeSheet([Tile(title: "head", background: snakeLight, pose: upPose, focus: upPose.head - upPose.headDirection * 30),
                Tile(title: "lying head", background: snakeLight, pose: lying.makePose(), focus: lying.head - Vec2(40, 0)),
                Tile(title: "coil", background: snakeLight, pose: coiled.makePose()),
                Tile(title: "wrap", background: snakeLight, pose: hunter.makePose(), pointer: prey)],
               columns: 2, size: 120, scale: 6, painter: painter,
               to: dir.appendingPathComponent("head.png"))

    if ProcessInfo.processInfo.environment["SNAKE_NO_VIDEO"] != nil { return }
    renderHuntVideo(to: dir.appendingPathComponent("hunt.mp4"), painter: painter)
    if ProcessInfo.processInfo.environment["SNAKE_HUNT_ONLY"] != nil { return }
    renderCoilVideo(to: dir.appendingPathComponent("coil.mp4"), painter: painter)
}

/// The pointer's script: (time, position) keyframes, eased between.
private struct PointerScript {
    var keys: [(t: Double, p: Vec2)]
    func position(_ t: Double) -> Vec2 {
        guard let first = keys.first else { return .zero }
        if t <= first.t { return first.p }
        for i in 1..<keys.count where t <= keys[i].t {
            let a = keys[i - 1], b = keys[i]
            return Vec2.lerp(a.p, b.p, GMath.easeInOut((t - a.t) / max(b.t - a.t, 1e-6)))
        }
        return keys.last!.p
    }
    func input(_ t: Double) -> CursorInput {
        let p = position(t)
        let v = (position(t + 0.02) - position(t - 0.02)) / 0.04
        // Seconds since it last moved.
        var still = 0.0
        var s = t
        while s > 0 && position(s).distance(to: position(s - 0.02)) < 0.01 { still += 0.02; s -= 0.02 }
        return CursorInput(position: p, velocity: v, stillTime: still)
    }
}

private func renderHuntVideo(to url: URL, painter: SnakePainter) {
    let scale = 3.0, fps = 60
    let view = Rect(x: 170, y: 150, width: 640, height: 400)
    guard let video = Video(url: url, width: Int(view.width * scale), height: Int(view.height * scale), fps: fps) else { return }
    let snake = makeSnake(seed: 11, head: Vec2(220, 210), heading: 0.35)
    snake.force(.glide)
    // The pointer wanders, then rests near the snake's path, then moves away.
    let rest = Vec2(640, 360)
    let script = PointerScript(keys: [
        (0, Vec2(820, 520)), (1.2, Vec2(760, 470)), (2.0, Vec2(700, 430)), (2.6, rest),
        (19.0, rest), (19.25, rest + Vec2(14, -8)), (20.2, Vec2(860, 180)),
    ])
    let total = 27.0
    var t = 0.0
    var states: [String] = []
    while t < total {
        let c = script.input(t)
        snake.update(dt: 1.0 / Double(fps), context: PetContext(cursor: c, displays: [world]))
        if states.last != snake.state.rawValue {
            states.append(snake.state.rawValue)
            print(String(format: "t=%.2f %@ still=%.1f dist=%.0f", t, snake.state.rawValue, c.stillTime, snake.head.distance(to: c.position)))
        }
        let pose = snake.makePose()
        video.add({ canvas in
            painter.paint(pose, on: canvas)
            drawPointer(at: c.position, on: canvas)
        }, area: view, scale: scale, background: snakeLight)
        t += 1.0 / Double(fps)
    }
    video.finish()
    print("wrote \(url.path): " + states.joined(separator: " → "))
}

private func renderCoilVideo(to url: URL, painter: SnakePainter) {
    let scale = 3.0, fps = 60
    let view = Rect(x: 160, y: 140, width: 640, height: 400)
    guard let video = Video(url: url, width: Int(view.width * scale), height: Int(view.height * scale), fps: fps) else { return }
    let snake = makeSnake(seed: 21, head: Vec2(330, 330), heading: -0.2)
    snake.force(.glide)
    var t = 0.0
    var states: [String] = []
    var coiled = false
    while t < 22 {
        if !coiled && t > 5 { snake.force(.coilUp); coiled = true }
        snake.update(dt: 1.0 / Double(fps), context: PetContext(displays: [world]))
        if states.last != snake.state.rawValue { states.append(snake.state.rawValue) }
        let pose = snake.makePose()
        video.add({ painter.paint(pose, on: $0) }, area: view, scale: scale, background: snakeDark)
        t += 1.0 / Double(fps)
    }
    video.finish()
    print("wrote \(url.path): " + states.joined(separator: " → "))
}

/// Painting and simulation cost of the snake, per frame.
func benchmarkSnake() {
    let s = makeSnake(seed: 2, head: Vec2(480, 300), heading: 0.2)
    s.force(.glide)
    var poses: [SnakePose] = []
    let t0 = Date()
    for i in 0..<(60 * 30) {
        s.update(dt: 1.0 / 60, context: PetContext(displays: [world]))
        if i == 60 * 12 { s.force(.coilUp) }
        if i % 6 == 0 { poses.append(s.makePose()) }
    }
    let simMs = Date().timeIntervalSince(t0) / 1800 * 1000
    let painter = SnakePainter()
    let ctx = CGContext(data: nil, width: 700, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let start = Date()
    var n = 0
    for _ in 0..<3 {
        for p in poses {
            ctx.clear(CGRect(x: 0, y: 0, width: 700, height: 700))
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
    print(String(format: "snake: sim %.3f ms/frame, paint %.3f ms/frame (%d frames)", simMs, ms, n))
}
