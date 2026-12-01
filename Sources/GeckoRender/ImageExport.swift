import CoreGraphics
import Foundation
import GeckoCore
import ImageIO
import UniformTypeIdentifiers

/// Offscreen rendering, used by the preview tool and the menu bar icon.
public enum ImageExport {
    /// Renders `draw` into a bitmap showing the world rectangle `area`.
    public static func render(area: Rect, scale: Double, background: RGBA?, draw: (GeckoCanvas) -> Void) -> CGImage? {
        let w = Int((area.width * scale).rounded()), h = Int((area.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if let background {
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        draw(CGCanvas(context: ctx))
        return ctx.makeImage()
    }

    @discardableResult
    public static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
