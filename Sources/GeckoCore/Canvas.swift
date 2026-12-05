import Foundation

/// Straight RGBA colour, components in 0…1.
public struct RGBA: Equatable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public func withAlpha(_ a: Double) -> RGBA { RGBA(r, g, b, a) }
}

/// Backend-independent vector path, so the character can be drawn by Core
/// Graphics in the app and by anything else in tools and tests.
public struct GPath: Sendable {
    public enum Element: Sendable {
        case move(Vec2)
        case line(Vec2)
        case cubic(Vec2, Vec2, Vec2)  // control 1, control 2, end
        case close
    }

    public private(set) var elements: [Element] = []
    public init() {}

    public mutating func move(_ p: Vec2) { elements.append(.move(p)) }
    public mutating func line(_ p: Vec2) { elements.append(.line(p)) }
    public mutating func cubic(_ c1: Vec2, _ c2: Vec2, _ p: Vec2) { elements.append(.cubic(c1, c2, p)) }
    public mutating func close() { elements.append(.close) }

    public static func polyline(_ pts: [Vec2]) -> GPath {
        var p = GPath()
        guard let f = pts.first else { return p }
        p.move(f)
        for q in pts.dropFirst() { p.line(q) }
        return p
    }

    /// Ellipse with semi-axes rx (along `angle`) and ry, as four cubic arcs.
    /// `reversed` traces it clockwise, which cuts a hole when appended to a
    /// counter-clockwise shape (fills use the non-zero winding rule).
    public static func ellipse(center c: Vec2, rx: Double, ry: Double, angle: Double = 0, reversed: Bool = false) -> GPath {
        let k = 0.552_284_749_8
        let ax = Vec2.fromAngle(angle) * rx
        let ay = Vec2.fromAngle(angle).perpendicular * (reversed ? -ry : ry)
        var p = GPath()
        p.move(c + ax)
        p.cubic(c + ax + ay * k, c + ax * k + ay, c + ay)
        p.cubic(c - ax * k + ay, c - ax + ay * k, c - ax)
        p.cubic(c - ax - ay * k, c - ax * k - ay, c - ay)
        p.cubic(c + ax * k - ay, c + ax - ay * k, c + ax)
        p.close()
        return p
    }

    public static func circle(_ c: Vec2, _ r: Double) -> GPath { ellipse(center: c, rx: r, ry: r) }

    /// Smooth closed curve through all points (uniform Catmull-Rom → Bézier).
    public static func smoothClosed(_ pts: [Vec2]) -> GPath {
        var p = GPath()
        let n = pts.count
        guard n > 2 else { return polyline(pts) }
        p.move(pts[0])
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            p.cubic(p1 + (p2 - p0) / 6, p2 - (p3 - p1) / 6, p2)
        }
        p.close()
        return p
    }

    /// Both paths as one (subpaths are kept separate).
    public func appending(_ other: GPath) -> GPath {
        var r = self
        r.elements += other.elements
        return r
    }

    /// This path with its last subpath closed.
    public func closed() -> GPath {
        var r = self
        r.close()
        return r
    }

    /// Smooth open curve through all points (uniform Catmull-Rom, ends
    /// mirrored), appended to this path; starts a new subpath when `startNew`.
    public mutating func smoothThrough(_ pts: [Vec2], startNew: Bool) {
        let n = pts.count
        guard n > 0 else { return }
        if startNew { move(pts[0]) } else { line(pts[0]) }
        guard n > 1 else { return }
        for i in 0..<(n - 1) {
            let p1 = pts[i], p2 = pts[i + 1]
            let p0 = i > 0 ? pts[i - 1] : p1 * 2 - p2
            let p3 = i + 2 < n ? pts[i + 2] : p2 * 2 - p1
            cubic(p1 + (p2 - p0) / 6, p2 - (p3 - p1) / 6, p2)
        }
    }

    public func translated(by d: Vec2) -> GPath {
        var r = GPath()
        r.elements = elements.map {
            switch $0 {
            case let .move(a): return .move(a + d)
            case let .line(a): return .line(a + d)
            case let .cubic(a, b, c): return .cubic(a + d, b + d, c + d)
            case .close: return .close
            }
        }
        return r
    }
}

/// Minimal drawing surface. Coordinates are world coordinates (y up); the
/// backend is responsible for mapping them to its pixels.
public protocol GeckoCanvas {
    func fill(_ path: GPath, color: RGBA)
    /// Stroke with round caps and joins.
    func stroke(_ path: GPath, color: RGBA, width: Double)
    /// Draws `content` into an offscreen group and composites it once with
    /// `opacity`, so overlapping shapes don't darken each other.
    func group(opacity: Double, _ content: () -> Void)
    /// Draws `content` clipped to `path` (non-zero winding).
    func clip(_ path: GPath, _ content: () -> Void)
    /// Fills `path` softened by a Gaussian blur of `radius` (world units):
    /// airbrushed shading and highlights.
    func fillBlurred(_ path: GPath, color: RGBA, radius: Double)
    /// Draws `content` with a soft drop shadow (offset and blur in world units).
    func shadowed(offset: Vec2, blur: Double, color: RGBA, _ content: () -> Void)
    /// Fills `path` with a radial gradient from `inner` at `center` to `outer` at `radius`.
    func fill(_ path: GPath, center: Vec2, radius: Double, inner: RGBA, outer: RGBA)
    /// Draws a bitmap mapped into the world by `transform` (image pixels,
    /// origin top-left, y down → world), optionally clipped to a polygon
    /// (one triangle of a deforming mesh).
    func draw(_ image: PetImage, transform: Affine2, clip: [Vec2]?)
    /// Draws textured triangle meshes back to front as one picture, with a
    /// flat drop shadow under the whole of it.
    func drawMeshes(_ meshes: [TexturedMesh], shadow: (offset: Vec2, color: RGBA)?)
}

/// Fallbacks for canvases without the richer operations (they draw flat).
public extension GeckoCanvas {
    func clip(_ path: GPath, _ content: () -> Void) { content() }
    func fillBlurred(_ path: GPath, color: RGBA, radius: Double) { fill(path, color: color) }
    func shadowed(offset: Vec2, blur: Double, color: RGBA, _ content: () -> Void) { content() }
    func fill(_ path: GPath, center: Vec2, radius: Double, inner: RGBA, outer: RGBA) { fill(path, color: outer) }
    func draw(_ image: PetImage, transform: Affine2, clip: [Vec2]?) {}
    func drawMeshes(_ meshes: [TexturedMesh], shadow: (offset: Vec2, color: RGBA)?) {
        for m in meshes {
            for i in stride(from: 0, to: m.triangles.count - 2, by: 3) {
                let a = m.triangles[i], b = m.triangles[i + 1], c = m.triangles[i + 2]
                guard let t = Affine2.mapping((m.uvs[a], m.uvs[b], m.uvs[c]), to: (m.positions[a], m.positions[b], m.positions[c]))
                else { continue }
                draw(m.image, transform: t, clip: [m.positions[a], m.positions[b], m.positions[c]])
            }
        }
    }
}

/// A bitmap stretched over triangles: `positions` in the world, `uvs` in
/// the image's pixels (origin top-left), `triangles` as index triples.
public struct TexturedMesh {
    public var image: PetImage
    public var positions: [Vec2]
    public var uvs: [Vec2]
    public var triangles: [Int]
    /// Optional recolouring: each pixel's colour goes through `recolour`
    /// blended from `.old` to `.new` by the per-vertex `blend` (0 … 1).
    public var recolour: (old: ColourMatrix, new: ColourMatrix)?
    public var blend: [Double]?
    /// 0 … 1: the whole mesh drawn see-through (a pose fading in or out).
    public var opacity = 1.0
    public init(image: PetImage, positions: [Vec2], uvs: [Vec2], triangles: [Int]) {
        self.image = image
        self.positions = positions
        self.uvs = uvs
        self.triangles = triangles
    }
}

/// A linear colour transform on (premultiplied) sRGB, row-major 3×3.
public struct ColourMatrix: Equatable, Sendable {
    public var m: [Double]
    public init(_ m: [Double]) { self.m = m }
    public static let identity = ColourMatrix([1, 0, 0, 0, 1, 0, 0, 0, 1])

    public static func * (a: ColourMatrix, b: ColourMatrix) -> ColourMatrix {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { r[i * 3 + j] += a.m[i * 3 + k] * b.m[k * 3 + j] } } }
        return ColourMatrix(r)
    }

    public func apply(_ c: RGBA) -> RGBA {
        RGBA(m[0] * c.r + m[1] * c.g + m[2] * c.b, m[3] * c.r + m[4] * c.g + m[5] * c.b, m[6] * c.r + m[7] * c.g + m[8] * c.b, c.a)
    }

    // Luma + two chroma axes (YIQ): hue is an angle in the IQ plane.
    private static let toYIQ = ColourMatrix([0.299, 0.587, 0.114, 0.596, -0.274, -0.322, 0.211, -0.523, 0.312])
    private static let fromYIQ = ColourMatrix([1, 0.9563, 0.6210, 1, -0.2721, -0.6474, 1, -1.1070, 1.7046])

    /// Turns every colour the way `from` has to turn to become `to`: hue
    /// rotated, saturation and brightness scaled. A painting keeps its shading
    /// and pattern but takes on the new colour.
    public static func shifting(from: RGBA, to: RGBA) -> ColourMatrix {
        let a = toYIQ.apply(from), b = toYIQ.apply(to)
        let ca = (a.g * a.g + a.b * a.b).squareRoot(), cb = (b.g * b.g + b.b * b.b).squareRoot()
        let turn = ca > 1e-4 && cb > 1e-4 ? atan2(b.b, b.g) - atan2(a.b, a.g) : 0
        let sat = ca > 1e-4 ? min(max(cb / ca, 0), 2.2) : 1
        let luma = a.r > 1e-3 ? min(max(b.r / a.r, 0.35), 1.8) : 1
        let c = cos(turn) * sat, s = sin(turn) * sat
        let mid = ColourMatrix([luma, 0, 0, 0, c, -s, 0, s, c])
        return fromYIQ * mid * toYIQ
    }
}

/// A bitmap the canvas backend can draw (painted art). GeckoCore only knows
/// its size; the backend keeps its own decoded form in `backing`.
public final class PetImage: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let backing: AnyObject
    public init(width: Int, height: Int, backing: AnyObject) {
        self.width = width
        self.height = height
        self.backing = backing
    }
}

/// 2D affine map: p' = (a x + c y + tx, b x + d y + ty).
public struct Affine2: Sendable, Equatable {
    public var a, b, c, d, tx, ty: Double
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    /// The map whose columns are `x` and `y` and which sends `origin` to `at`.
    public init(x: Vec2, y: Vec2, sending origin: Vec2 = .zero, to at: Vec2) {
        a = x.x; b = x.y; c = y.x; d = y.y
        tx = at.x - (a * origin.x + c * origin.y)
        ty = at.y - (b * origin.x + d * origin.y)
    }
    public func apply(_ p: Vec2) -> Vec2 { Vec2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty) }
    /// The affine map sending triangle `from` onto triangle `to` (nil when degenerate).
    public static func mapping(_ from: (Vec2, Vec2, Vec2), to: (Vec2, Vec2, Vec2)) -> Affine2? {
        let u1 = from.1 - from.0, u2 = from.2 - from.0
        let p1 = to.1 - to.0, p2 = to.2 - to.0
        let det = u1.x * u2.y - u2.x * u1.y
        guard abs(det) > 1e-9 else { return nil }
        // M = P · U⁻¹, U = [u1 u2]
        let i00 = u2.y / det, i01 = -u2.x / det, i10 = -u1.y / det, i11 = u1.x / det
        let a = p1.x * i00 + p2.x * i10, c = p1.x * i01 + p2.x * i11
        let b = p1.y * i00 + p2.y * i10, d = p1.y * i01 + p2.y * i11
        return Affine2(x: Vec2(a, b), y: Vec2(c, d), sending: from.0, to: to.0)
    }
}
