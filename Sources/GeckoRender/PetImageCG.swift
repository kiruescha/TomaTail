import CoreGraphics
import Foundation
import GeckoCore
import ImageIO

/// A decoded bitmap with a chain of halved copies (mipmaps), so a big
/// painting drawn small stays smooth and cheap.
final class CGPetBitmap {
    /// levels[i] is the image at scale 1 / 2^i.
    let levels: [CGImage]
    init(_ image: CGImage) {
        var levels = [image]
        var w = image.width, h = image.height
        while w > 16 && h > 16 && levels.count < 6 {
            w = max(1, w / 2); h = max(1, h / 2)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { break }
            ctx.interpolationQuality = .high
            ctx.draw(levels.last!, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let next = ctx.makeImage() else { break }
            levels.append(next)
        }
        self.levels = levels
    }
}

public enum PetImageLoader {
    /// Loads a PNG (or anything ImageIO reads) as a `PetImage` for `CGCanvas`.
    public static func load(_ url: URL) -> PetImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return PetImage(width: img.width, height: img.height, backing: CGPetBitmap(img))
    }
}

extension CGCanvas {
    public func draw(_ image: PetImage, transform m: Affine2, clip: [Vec2]?) {
        guard let bitmap = image.backing as? CGPetBitmap else { return }
        // How many device pixels one image pixel covers: pick the mip level
        // that still has at least one texel per device pixel.
        let dev = context.userSpaceToDeviceSpaceTransform
        let sx = hypot(m.a * dev.a + m.b * dev.c, m.a * dev.b + m.b * dev.d)
        let sy = hypot(m.c * dev.a + m.d * dev.c, m.c * dev.b + m.d * dev.d)
        let density = max(sx, sy)
        var level = 0
        while level + 1 < bitmap.levels.count, density * pow(2, Double(level + 1)) <= 1 { level += 1 }
        let cg = bitmap.levels[level]
        let f = Double(cg.width) / Double(image.width)  // level pixels per image pixel

        context.saveGState()
        if let clip, clip.count >= 3 {
            // Aliased clip: neighbouring triangles share edges exactly, with
            // no hairline seams; the soft outline comes from the image's alpha.
            context.setShouldAntialias(false)
            context.beginPath()
            context.move(to: clip[0].cg)
            for p in clip.dropFirst() { context.addLine(to: p.cg) }
            context.closePath()
            context.clip()
            context.setShouldAntialias(true)
        }
        // Image pixel (x, y) → world, after CG's own y-up unit rect for the level.
        let world = CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: m.tx, ty: m.ty)
        let flip = CGAffineTransform(a: 1 / f, b: 0, c: 0, d: -1 / f, tx: 0, ty: Double(cg.height) / f)
        context.concatenate(flip.concatenating(world))
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        context.restoreGState()
    }
}
