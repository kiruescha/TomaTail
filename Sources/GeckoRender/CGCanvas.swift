import CoreGraphics
import GeckoCore

/// Core Graphics implementation of `GeckoCanvas`.
///
/// The caller sets up the context's transform so that world coordinates map
/// to the target (for an overlay window: translate by minus the window origin).
public struct CGCanvas: GeckoCanvas {
    public let context: CGContext

    public init(context: CGContext) { self.context = context }

    public func fill(_ path: GPath, color: RGBA) {
        context.addPath(path.cgPath)
        context.setFillColor(color.cgColor)
        context.fillPath()
    }

    public func stroke(_ path: GPath, color: RGBA, width: Double) {
        context.addPath(path.cgPath)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    public func group(opacity: Double, _ content: () -> Void) {
        context.saveGState()
        context.setAlpha(opacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        content()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    public func clip(_ path: GPath, _ content: () -> Void) {
        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        content()
        context.restoreGState()
    }

    /// A vector in user space as a device-space offset (shadows are set in
    /// device space, untouched by the current transform).
    private func device(_ v: Vec2) -> CGSize {
        let m = context.userSpaceToDeviceSpaceTransform
        return CGSize(width: v.x * m.a + v.y * m.c, height: v.x * m.b + v.y * m.d)
    }

    private var deviceScale: Double {
        let m = context.userSpaceToDeviceSpaceTransform
        return Double(abs(m.a * m.d - m.b * m.c)).squareRoot()
    }

    /// Only the blurred shadow of the shape lands: the shape itself is drawn
    /// far away and its shadow offset back onto the spot.
    public func fillBlurred(_ path: GPath, color: RGBA, radius: Double) {
        let far = Vec2(20_000, 0)
        context.saveGState()
        context.setShadow(offset: device(-far), blur: CGFloat(radius * deviceScale), color: color.cgColor)
        context.addPath(path.translated(by: far).cgPath)
        context.setFillColor(RGBA(0, 0, 0, color.a).cgColor)
        context.fillPath()
        context.restoreGState()
    }

    public func shadowed(offset: Vec2, blur: Double, color: RGBA, _ content: () -> Void) {
        context.saveGState()
        context.setShadow(offset: device(offset), blur: CGFloat(blur * deviceScale), color: color.cgColor)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        content()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    public func fill(_ path: GPath, center: Vec2, radius: Double, inner: RGBA, outer: RGBA) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [inner.cgColor, outer.cgColor] as CFArray, locations: [0, 1]) else { return }
        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        context.drawRadialGradient(g, startCenter: center.cg, startRadius: 0, endCenter: center.cg,
                                   endRadius: CGFloat(radius), options: [.drawsAfterEndLocation])
        context.restoreGState()
    }
}

public extension GPath {
    var cgPath: CGPath {
        let p = CGMutablePath()
        for e in elements {
            switch e {
            case let .move(a): p.move(to: a.cg)
            case let .line(a): p.addLine(to: a.cg)
            case let .cubic(c1, c2, a): p.addCurve(to: a.cg, control1: c1.cg, control2: c2.cg)
            case .close: p.closeSubpath()
            }
        }
        return p
    }
}

public extension Vec2 {
    var cg: CGPoint { CGPoint(x: x, y: y) }
    init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
}

public extension RGBA {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }
}

public extension Rect {
    var cg: CGRect { CGRect(x: minX, y: minY, width: width, height: height) }
    init(_ r: CGRect) {
        self.init(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height))
    }
}
