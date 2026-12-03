import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview <output-dir> --icon
//
// Renders the placeholder app icon: the real gecko painter on a macOS-style
// rounded square, 1024x1024 with the standard transparent margin (824 pt
// tile, 100 pt inset). Writes <output-dir>/AppIcon-1024.png; turn it into
// Icon/AppIcon.icns with scripts/make-icon.sh. A hand-drawn icon replaces the
// PNG and skips this step entirely.

func renderAppIcon(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let size = 1024
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }

    // Tile: Apple's macOS grid, 824 pt square with ~185 pt continuous corners.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the tile, as on Apple's own icons.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.32))
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.93, blue: 0.82, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Warm sand gradient, lighter at the top.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let bg = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 0.99, green: 0.96, blue: 0.87, alpha: 1),
        CGColor(srgbRed: 0.93, green: 0.83, blue: 0.62, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    // Soft sun spot behind the head.
    let glow = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 1, green: 1, blue: 0.96, alpha: 0.85),
        CGColor(srgbRed: 1, green: 1, blue: 0.96, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 640, y: 660), startRadius: 0,
                           endCenter: CGPoint(x: 640, y: 660), endRadius: 420, options: [])

    // The gecko: let it walk a little so the spine curves, pick the most
    // curved frame, then turn it so the head points to the upper right.
    let world = Rect(x: 0, y: 0, width: 720, height: 450)
    let sim = GeckoSimulation(settings: .init(length: 110), world: World(areas: [world]),
                              start: world.center, heading: 0.4, seed: 7)
    var best: GeckoPose?
    var bestBend = -1.0
    for f in 0..<(60 * 8) {
        sim.step(dt: 1.0 / 60)
        guard f > 90, f % 4 == 0 else { continue }
        let p = sim.pose()
        let head = p.body.first!.point, tail = p.body.last!.point
        let mid = p.body[p.body.count / 2].point
        let chord = tail - head
        let len = max(chord.length, 1e-6)
        // Distance of the middle of the body from the head–tail line.
        let bend = abs((mid - head).x * chord.y - (mid - head).y * chord.x) / len
        // Prefer a stretched-out body with a gentle curve and open eyes,
        // not a U turn: long chord, bend near 12% of it.
        let eyesOpen = p.eyes.allSatisfy { $0.openness > 0.9 }
        let score = eyesOpen ? len - 3 * abs(bend - len * 0.12) : -1
        if score > bestBend { bestBend = score; best = p }
    }
    guard let pose = best ?? Optional(sim.pose()) else { return }

    let head = pose.body.first!.point, tail = pose.body.last!.point
    let axis = head - tail
    let b = pose.bounds
    let centre = Vec2(b.minX + b.width / 2, b.minY + b.height / 2)
    // Image space has y up; the head goes to 45 degrees (upper right).
    let turn = .pi / 4 - atan2(axis.y, axis.x)
    // Fit the turned body inside the tile with a margin.
    var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
    var pts: [Vec2] = []
    for s in pose.body { pts += [s.point + Vec2(s.halfWidth, 0), s.point - Vec2(s.halfWidth, 0),
                                 s.point + Vec2(0, s.halfWidth), s.point - Vec2(0, s.halfWidth)] }
    for l in pose.legs { pts += [l.knee, l.foot] }
    for c in pts {
        let d = c - centre
        let x = d.x * cos(turn) - d.y * sin(turn), y = d.x * sin(turn) + d.y * cos(turn)
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
    let scale = 620 / max(maxX - minX, maxY - minY)

    ctx.translateBy(x: tile.midX, y: tile.midY)
    // Centre the turned shape itself, not its unturned bounding box.
    ctx.translateBy(x: -(minX + maxX) / 2 * scale, y: -(minY + maxY) / 2 * scale)
    ctx.rotate(by: turn)
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -centre.x, y: -centre.y)
    GeckoPainter().paint(pose, on: CGCanvas(context: ctx))
    ctx.restoreGState()

    // Thin inner rim so the tile reads on light and dark Docks.
    ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil))
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.08))
    ctx.setLineWidth(2)
    ctx.strokePath()

    if let img = ctx.makeImage() {
        ImageExport.writePNG(img, to: dir.appendingPathComponent("AppIcon-1024.png"))
        print("Wrote \(dir.appendingPathComponent("AppIcon-1024.png").path)")
    }
}
