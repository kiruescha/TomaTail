// Fits a finished icon drawing onto Apple's macOS app icon grid.
//
//   swift scripts/fit-icon.swift <input.png> <output.png>
//
// For art that already has its own rounded tile (a ChatGPT or Procreate export,
// often with a white or soft margin): finds the tile, cuts it out, and redraws
// it as a 1024x1024 PNG with the tile at Apple's 824x824 (100 px margin), in
// the macOS squircle shape, fully opaque, with a soft shadow and transparent
// corners. Matching Apple's shape keeps macOS 26+ from putting the icon in a
// grey frame. make-icon.sh --fit runs this for you.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: fit-icon.swift <input.png> <output.png>"); exit(2) }
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { print("Can't read \(args[1])"); exit(1) }

let w = image.width, h = image.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
var pixels = [UInt8](repeating: 0, count: w * h * 4)
let probe = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
probe.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

/// True where the tile is: opaque, and not the near-white margin some exports have.
func isTile(_ x: Int, _ y: Int) -> Bool {
    let i = ((h - 1 - y) * w + x) * 4   // y counted from the top
    let a = Int(pixels[i + 3])
    guard a > 200 else { return false }
    let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
    let marginIsWhite = isOpaqueWhite(0, 0)
    return !(marginIsWhite && r > 250 && g > 250 && b > 250)
}
func isOpaqueWhite(_ x: Int, _ y: Int) -> Bool {
    let i = ((h - 1 - y) * w + x) * 4
    return pixels[i + 3] > 250 && pixels[i] > 250 && pixels[i + 1] > 250 && pixels[i + 2] > 250
}

// Scan in from each side along a few lines through the middle; the tile edge
// is the first tile pixel. Take the innermost hit so no margin is left.
var left = 0, right = w - 1, top = 0, bottom = h - 1
for f in [0.4, 0.5, 0.6] {
    let y = Int(Double(h) * f), x = Int(Double(w) * f)
    left = max(left, (0..<w).first { isTile($0, y) } ?? 0)
    right = min(right, (0..<w).reversed().first { isTile($0, y) } ?? w - 1)
    top = max(top, (0..<h).first { isTile(x, $0) } ?? 0)
    bottom = min(bottom, (0..<h).reversed().first { isTile(x, $0) } ?? h - 1)
}
// A few pixels in, past the anti-aliased edge and any glow.
let inset = max(2, (right - left) / 300)
left += inset; right -= inset; top += inset; bottom -= inset
print("Tile found at x \(left)–\(right), y \(top)–\(bottom) of \(w)x\(h)")
guard right - left > w / 3, bottom - top > h / 3,
      let tileImage = image.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
else { print("No tile found"); exit(1) }

// Apple's macOS icon grid: 1024 canvas, 824 tile, continuous corners. A
// superellipse with exponent 5 follows Apple's squircle within a pixel.
let size = 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGMutablePath()
let n = 5.0, steps = 720
for k in 0...steps {
    let t = Double(k) / Double(steps) * 2 * .pi
    let c = cos(t), s = sin(t)
    let x = pow(abs(c), 2 / n) * (c < 0 ? -1 : 1), y = pow(abs(s), 2 / n) * (s < 0 ? -1 : 1)
    let p = CGPoint(x: tile.midX + x * tile.width / 2, y: tile.midY + y * tile.height / 2)
    k == 0 ? squircle.move(to: p) : squircle.addLine(to: p)
}
squircle.closeSubpath()

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high

// Soft shadow under the tile, like Apple's own icons.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.3))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Background: the drawing's own tile edge (bevel, rounder corners) must not
// show inside Apple's shape, so the background is rebuilt from colours sampled
// near the tile's four corners, and the drawing fades into it a little way in
// from its own edge.
func average(_ fx: Double, _ fy: Double) -> (Double, Double, Double) {
    var r = 0.0, g = 0.0, b = 0.0, n = 0.0
    let cx = left + Int(Double(right - left) * fx), cy = top + Int(Double(bottom - top) * fy)
    for y in (cy - 8)...(cy + 8) { for x in (cx - 8)...(cx + 8) {
        let i = ((h - 1 - y) * w + x) * 4
        let a = max(1.0, Double(pixels[i + 3]))
        r += Double(pixels[i]) / a; g += Double(pixels[i + 1]) / a; b += Double(pixels[i + 2]) / a; n += 1
    } }
    return (r / n, g / n, b / n)
}
let tl = average(0.1, 0.1), tr = average(0.9, 0.1), bl = average(0.1, 0.92), br = average(0.9, 0.92)
var bg = [UInt8](repeating: 255, count: 824 * 824 * 4)
for y in 0..<824 { for x in 0..<824 {
    let u = Double(x) / 823, v = Double(y) / 823   // v from the top
    func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> UInt8 {
        UInt8(max(0, min(255, ((a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v) * 255)))
    }
    let i = ((823 - y) * 824 + x) * 4   // CG rows run bottom-up
    bg[i] = mix(tl.0, tr.0, bl.0, br.0); bg[i + 1] = mix(tl.1, tr.1, bl.1, br.1); bg[i + 2] = mix(tl.2, tr.2, bl.2, br.2)
} }
let bgImage = CGContext(data: &bg, width: 824, height: 824, bitsPerComponent: 8, bytesPerRow: 824 * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!

// Feathered mask: the drawing's own rounded tile, pulled in and softened.
let maskCtx = CGContext(data: nil, width: 824, height: 824, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
let feather = 18.0, pull = 26.0
let ownRadius = 824 * 0.27
maskCtx.setFillColor(gray: 0, alpha: 1)
maskCtx.fill(CGRect(x: 0, y: 0, width: 824, height: 824))
// Drawn off-canvas with its shadow landing on canvas: CG's way to blur.
maskCtx.setShadow(offset: CGSize(width: 2000, height: 0), blur: feather * 2, color: CGColor(gray: 1, alpha: 1))
maskCtx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 824, height: 824).insetBy(dx: pull, dy: pull)
                       .offsetBy(dx: -2000, dy: 0), cornerWidth: ownRadius - pull, cornerHeight: ownRadius - pull, transform: nil))
maskCtx.setFillColor(gray: 1, alpha: 1)
maskCtx.fillPath()
let mask = maskCtx.makeImage()!

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
ctx.draw(bgImage, in: tile)
ctx.clip(to: tile, mask: mask)
ctx.draw(tileImage, in: tile)
ctx.restoreGState()

guard let out = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, out, nil)
CGImageDestinationFinalize(dest)
print("Wrote \(args[2])")
