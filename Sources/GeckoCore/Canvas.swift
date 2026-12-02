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
}

/// Fallbacks for canvases without the richer operations (they draw flat).
public extension GeckoCanvas {
    func clip(_ path: GPath, _ content: () -> Void) { content() }
    func fillBlurred(_ path: GPath, color: RGBA, radius: Double) { fill(path, color: color) }
    func shadowed(offset: Vec2, blur: Double, color: RGBA, _ content: () -> Void) { content() }
    func fill(_ path: GPath, center: Vec2, radius: Double, inner: RGBA, outer: RGBA) { fill(path, color: outer) }
}
