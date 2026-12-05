import CoreGraphics
import Foundation
import GeckoCore
import ImageIO

/// One level of a bitmap: premultiplied sRGB RGBA, 8 bits, rows top first.
struct PixelLevel {
    let width: Int
    let height: Int
    let pixels: [UInt8]
    let image: CGImage
}

/// A decoded bitmap with a chain of halved copies (mipmaps), so a big
/// painting drawn small stays smooth and cheap. Every level is kept both as a
/// CGImage and as raw pixels for the mesh rasterizer.
final class CGPetBitmap {
    /// levels[i] is the image at scale 1 / 2^i.
    let levels: [PixelLevel]

    init?(_ source: CGImage) {
        var levels: [PixelLevel] = []
        var w = source.width, h = source.height
        var from = source
        while levels.count < 7 {
            guard let level = Self.render(from, width: w, height: h) else { return nil }
            levels.append(level)
            from = level.image
            if w <= 16 || h <= 16 { break }
            w = max(1, w / 2); h = max(1, h / 2)
        }
        self.levels = levels
    }

    private static func render(_ image: CGImage, width w: Int, height h: Int) -> PixelLevel? {
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok, let img = makeImage(pixels, width: w, height: h) else { return nil }
        return PixelLevel(width: w, height: h, pixels: pixels, image: img)
    }

    static func makeImage(_ pixels: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The level with at least one texel per device pixel, for an image drawn
    /// at `density` device pixels per image pixel.
    func level(forDensity density: Double) -> PixelLevel {
        var l = 0
        while l + 1 < levels.count, density * pow(2, Double(l + 1)) <= 1 { l += 1 }
        return levels[l]
    }
}

public enum PetImageLoader {
    /// Loads a PNG (or anything ImageIO reads) as a `PetImage` for `CGCanvas`.
    public static func load(_ url: URL) -> PetImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let bitmap = CGPetBitmap(img) else { return nil }
        return PetImage(width: img.width, height: img.height, backing: bitmap)
    }
}

extension CGCanvas {
    public func draw(_ image: PetImage, transform m: Affine2, clip: [Vec2]?) {
        guard let bitmap = image.backing as? CGPetBitmap else { return }
        let dev = context.userSpaceToDeviceSpaceTransform
        let sx = hypot(m.a * dev.a + m.b * dev.c, m.a * dev.b + m.b * dev.d)
        let sy = hypot(m.c * dev.a + m.d * dev.c, m.c * dev.b + m.d * dev.d)
        let level = bitmap.level(forDensity: max(sx, sy))
        let f = Double(level.width) / Double(image.width)  // level pixels per image pixel

        context.saveGState()
        if let clip, clip.count >= 3 {
            context.setShouldAntialias(false)
            context.beginPath()
            context.move(to: clip[0].cg)
            for p in clip.dropFirst() { context.addLine(to: p.cg) }
            context.closePath()
            context.clip()
            context.setShouldAntialias(true)
        }
        let world = CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: m.tx, ty: m.ty)
        let flip = CGAffineTransform(a: 1 / f, b: 0, c: 0, d: -1 / f, tx: 0, ty: Double(level.height) / f)
        context.concatenate(flip.concatenating(world))
        context.interpolationQuality = .medium
        context.draw(level.image, in: CGRect(x: 0, y: 0, width: level.width, height: level.height))
        context.restoreGState()
    }

    /// Rasterizes all meshes itself into one small sRGB bitmap at device
    /// resolution (bilinear, premultiplied "over"), then hands Core Graphics
    /// a single image. Drawing hundreds of triangles through Core Graphics
    /// cost a colour conversion each and made the pet stutter.
    public func drawMeshes(_ meshes: [TexturedMesh], shadow: (offset: Vec2, color: RGBA)?) {
        let m = context.userSpaceToDeviceSpaceTransform
        func dev(_ p: Vec2) -> (Double, Double) {
            (m.a * p.x + m.c * p.y + m.tx, m.b * p.x + m.d * p.y + m.ty)
        }
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for mesh in meshes {
            for p in mesh.positions {
                let (x, y) = dev(p)
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard minX.isFinite else { return }
        // Stay inside what can be seen (the layer's window).
        let clipBox = context.boundingBoxOfClipPath.applying(m)
        minX = max(floor(minX), floor(clipBox.minX)); minY = max(floor(minY), floor(clipBox.minY))
        maxX = min(ceil(maxX), ceil(clipBox.maxX)); maxY = min(ceil(maxY), ceil(clipBox.maxY))
        let w = Int(maxX - minX), h = Int(maxY - minY)
        guard w > 0, h > 0, w * h < 16_000_000 else { return }

        var target = MeshRaster(width: w, height: h)
        for mesh in meshes where mesh.opacity > 0.004 {
            guard let bitmap = mesh.image.backing as? CGPetBitmap else { continue }
            // Device pixels per image pixel, from the whole mesh's area.
            var devArea = 0.0, uvArea = 0.0
            var pts: [(Double, Double)] = mesh.positions.map { p in
                let (x, y) = dev(p)
                return (x - minX, maxY - y)  // rows top first
            }
            let t = mesh.triangles
            for i in stride(from: 0, to: t.count - 2, by: 3) {
                let a = pts[t[i]], b = pts[t[i + 1]], c = pts[t[i + 2]]
                devArea += abs((b.0 - a.0) * (c.1 - a.1) - (c.0 - a.0) * (b.1 - a.1))
                let ua = mesh.uvs[t[i]], ub = mesh.uvs[t[i + 1]], uc = mesh.uvs[t[i + 2]]
                uvArea += abs((ub.x - ua.x) * (uc.y - ua.y) - (uc.x - ua.x) * (ub.y - ua.y))
            }
            guard uvArea > 0 else { continue }
            let level = bitmap.level(forDensity: (devArea / uvArea).squareRoot())
            let f = Double(level.width) / Double(mesh.image.width)
            level.pixels.withUnsafeBufferPointer { tex in
                for i in stride(from: 0, to: t.count - 2, by: 3) {
                    let ia = t[i], ib = t[i + 1], ic = t[i + 2]
                    var colour: MeshRaster.Recolour?
                    if let rc = mesh.recolour {
                        let bl = mesh.blend
                        colour = MeshRaster.Recolour(old: rc.old.m, new: rc.new.m,
                                                     blend: (bl?[ia] ?? 1, bl?[ib] ?? 1, bl?[ic] ?? 1))
                    }
                    target.triangle((pts[ia], pts[ib], pts[ic]),
                                    uv: ((mesh.uvs[ia].x * f, mesh.uvs[ia].y * f), (mesh.uvs[ib].x * f, mesh.uvs[ib].y * f),
                                         (mesh.uvs[ic].x * f, mesh.uvs[ic].y * f)),
                                    texture: tex, tw: level.width, th: level.height, recolour: colour,
                                    opacity: mesh.opacity)
                }
            }
            pts.removeAll()
        }
        guard let image = CGPetBitmap.makeImage(target.pixels, width: w, height: h) else { return }
        // Draw in device space: the raster's rows run top first there no
        // matter how the user space is flipped (a flipped view, an export).
        let rect = CGRect(x: minX, y: minY, width: Double(w), height: Double(h))
        context.saveGState()
        context.concatenate(m.inverted())
        context.interpolationQuality = .none
        if let shadow, let mask = target.alphaMask() {
            // A flat shadow: the pet's own outline, offset and filled.
            let o = CGSize(width: m.a * shadow.offset.x + m.c * shadow.offset.y, height: m.b * shadow.offset.x + m.d * shadow.offset.y)
            let r = rect.offsetBy(dx: o.width, dy: o.height)
            context.saveGState()
            context.clip(to: r, mask: mask)
            context.setFillColor(shadow.color.cgColor)
            context.fill(r)
            context.restoreGState()
        }
        context.draw(image, in: rect)
        context.restoreGState()
    }
}

/// A tiny software rasterizer for textured triangles (premultiplied RGBA8).
struct MeshRaster {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    /// The coverage as a grey mask (for the shadow).
    func alphaMask() -> CGImage? {
        var a = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeBufferPointer { p in
            for i in 0..<(width * height) { a[i] = p[i * 4 + 3] }
        }
        guard let provider = CGDataProvider(data: Data(a) as CFData) else { return nil }
        return CGImage(maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       provider: provider, decode: [1, 0], shouldInterpolate: false)
    }

    /// Fills one triangle (pixel coordinates, rows top first) with the texture
    /// mapped by `uv` (texel coordinates of the level), drawn over what is there.
    /// Colours through a 3×3 matrix blended from `old` to `new` by a weight
    /// interpolated over the triangle (a colour wave across the mesh).
    struct Recolour {
        var old: [Double]
        var new: [Double]
        var blend: (Double, Double, Double)
    }

    mutating func triangle(_ p: ((Double, Double), (Double, Double), (Double, Double)),
                           uv: ((Double, Double), (Double, Double), (Double, Double)),
                           texture tex: UnsafeBufferPointer<UInt8>, tw: Int, th: Int, recolour: Recolour? = nil,
                           opacity: Double = 1) {
        let fade = opacity < 0.999 ? max(opacity, 0) : 1
        var (a, b, c) = p
        var (ua, ub, uc) = uv
        var bl = recolour?.blend ?? (0, 0, 0)
        var area = (b.0 - a.0) * (c.1 - a.1) - (c.0 - a.0) * (b.1 - a.1)
        if abs(area) < 1e-9 { return }
        if area < 0 { swap(&b, &c); swap(&ub, &uc); swap(&bl.1, &bl.2); area = -area }
        // One matrix for the whole triangle unless the wave passes through it.
        let uniform = abs(bl.0 - bl.1) < 1e-3 && abs(bl.0 - bl.2) < 1e-3
        var mat = [Double](repeating: 0, count: 9)
        if let r = recolour { for i in 0..<9 { mat[i] = r.old[i] + (r.new[i] - r.old[i]) * bl.0 } }
        let x0 = max(0, Int(floor(min(a.0, b.0, c.0)))), x1 = min(width - 1, Int(ceil(max(a.0, b.0, c.0))))
        let y0 = max(0, Int(floor(min(a.1, b.1, c.1)))), y1 = min(height - 1, Int(ceil(max(a.1, b.1, c.1))))
        guard x0 <= x1, y0 <= y1 else { return }
        let inv = 1 / area
        // Edge functions e(x, y) = A x + B y + C, positive inside.
        func edge(_ p: (Double, Double), _ q: (Double, Double)) -> (Double, Double, Double) {
            (-(q.1 - p.1), q.0 - p.0, (q.1 - p.1) * p.0 - (q.0 - p.0) * p.1)
        }
        let e0 = edge(b, c), e1 = edge(c, a), e2 = edge(a, b)  // weights of a, b, c
        // Top-left rule: pixels exactly on a shared edge belong to one side only.
        func bias(_ e: (Double, Double, Double)) -> Double { (e.0 > 0 || (e.0 == 0 && e.1 < 0)) ? 0 : -1e-9 }
        let b0 = bias(e0), b1 = bias(e1), b2 = bias(e2)
        let twm = Double(tw - 1), thm = Double(th - 1)
        let rowBytes = tw * 4
        pixels.withUnsafeMutableBufferPointer { dst in
            for y in y0...y1 {
                let py = Double(y) + 0.5
                var w0 = e0.0 * (Double(x0) + 0.5) + e0.1 * py + e0.2
                var w1 = e1.0 * (Double(x0) + 0.5) + e1.1 * py + e1.2
                var w2 = e2.0 * (Double(x0) + 0.5) + e2.1 * py + e2.2
                var o = (y * width + x0) * 4
                for _ in x0...x1 {
                    if w0 + b0 >= 0 && w1 + b1 >= 0 && w2 + b2 >= 0 {
                        let l0 = w0 * inv, l1 = w1 * inv, l2 = 1 - l0 - l1
                        // bilinear sample, texel centres at +0.5
                        let u = min(max(ua.0 * l0 + ub.0 * l1 + uc.0 * l2 - 0.5, 0), twm)
                        let v = min(max(ua.1 * l0 + ub.1 * l1 + uc.1 * l2 - 0.5, 0), thm)
                        let iu = Int(u), iv = Int(v)
                        let fu = u - Double(iu), fv = v - Double(iv)
                        let iu1 = min(iu + 1, tw - 1), iv1 = min(iv + 1, th - 1)
                        let r0 = iv * rowBytes, r1 = iv1 * rowBytes
                        let c00 = r0 + iu * 4, c10 = r0 + iu1 * 4, c01 = r1 + iu * 4, c11 = r1 + iu1 * 4
                        let w00 = (1 - fu) * (1 - fv), w10 = fu * (1 - fv), w01 = (1 - fu) * fv, w11 = fu * fv
                        var sa = Double(tex[c00 + 3]) * w00 + Double(tex[c10 + 3]) * w10 + Double(tex[c01 + 3]) * w01 + Double(tex[c11 + 3]) * w11
                        if fade < 1 { sa *= fade }
                        if sa > 0.5 {
                            let keep = 1 - sa / 255
                            var sc = (0.0, 0.0, 0.0)
                            sc.0 = Double(tex[c00]) * w00 + Double(tex[c10]) * w10 + Double(tex[c01]) * w01 + Double(tex[c11]) * w11
                            sc.1 = Double(tex[c00 + 1]) * w00 + Double(tex[c10 + 1]) * w10 + Double(tex[c01 + 1]) * w01 + Double(tex[c11 + 1]) * w11
                            sc.2 = Double(tex[c00 + 2]) * w00 + Double(tex[c10 + 2]) * w10 + Double(tex[c01 + 2]) * w01 + Double(tex[c11 + 2]) * w11
                            if fade < 1 { sc = (sc.0 * fade, sc.1 * fade, sc.2 * fade) }
                            if let r = recolour {
                                if !uniform {
                                    let t = bl.0 * l0 + bl.1 * l1 + bl.2 * l2
                                    for i in 0..<9 { mat[i] = r.old[i] + (r.new[i] - r.old[i]) * t }
                                }
                                // premultiplied stays within [0, alpha]
                                let r0 = min(max(mat[0] * sc.0 + mat[1] * sc.1 + mat[2] * sc.2, 0), sa)
                                let r1 = min(max(mat[3] * sc.0 + mat[4] * sc.1 + mat[5] * sc.2, 0), sa)
                                let r2 = min(max(mat[6] * sc.0 + mat[7] * sc.1 + mat[8] * sc.2, 0), sa)
                                sc = (r0, r1, r2)
                            }
                            dst[o] = UInt8(min(255, sc.0 + Double(dst[o]) * keep + 0.5))
                            dst[o + 1] = UInt8(min(255, sc.1 + Double(dst[o + 1]) * keep + 0.5))
                            dst[o + 2] = UInt8(min(255, sc.2 + Double(dst[o + 2]) * keep + 0.5))
                            dst[o + 3] = UInt8(min(255, sa + Double(dst[o + 3]) * keep + 0.5))
                        }
                    }
                    w0 += e0.0; w1 += e1.0; w2 += e2.0
                    o += 4
                }
            }
        }
    }
}
