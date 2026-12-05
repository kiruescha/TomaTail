import Foundation

/// 2D vector in desktop ("world") coordinates.
///
/// World coordinates are the AppKit global screen space: origin at the
/// bottom-left corner of the primary display, x to the right, y **up**,
/// measured in points. Everything in GeckoCore uses this space.
public struct Vec2: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static let zero = Vec2(0, 0)

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }

    public var length: Double { (x * x + y * y).squareRoot() }
    public var lengthSquared: Double { x * x + y * y }
    public var angle: Double { atan2(y, x) }

    /// Unit vector; returns `fallback` for (near) zero vectors.
    public func normalized(or fallback: Vec2 = Vec2(1, 0)) -> Vec2 {
        let l = length
        return l > 1e-9 ? self / l : fallback
    }

    public func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    public func cross(_ o: Vec2) -> Double { x * o.y - y * o.x }
    /// Rotated 90° counter-clockwise (the "left" side when this is a heading).
    public var perpendicular: Vec2 { Vec2(-y, x) }

    public func rotated(by a: Double) -> Vec2 {
        let c = cos(a), s = sin(a)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    public func distance(to o: Vec2) -> Double { (self - o).length }

    public static func fromAngle(_ a: Double, length: Double = 1) -> Vec2 {
        Vec2(cos(a) * length, sin(a) * length)
    }

    public static func lerp(_ a: Vec2, _ b: Vec2, _ t: Double) -> Vec2 { a + (b - a) * t }

    /// Signed angle that rotates `self` onto `o`, in (-π, π].
    public func signedAngle(to o: Vec2) -> Double { atan2(cross(o), dot(o)) }
}

/// Axis-aligned rectangle in world coordinates.
public struct Rect: Equatable, Sendable {
    public var origin: Vec2
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = Vec2(x, y); self.width = width; self.height = height
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + width }
    public var maxY: Double { origin.y + height }
    public var center: Vec2 { Vec2(origin.x + width / 2, origin.y + height / 2) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(_ p: Vec2) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func insetBy(_ d: Double) -> Rect {
        Rect(x: minX + d, y: minY + d, width: max(0, width - 2 * d), height: max(0, height - 2 * d))
    }

    public func clamp(_ p: Vec2) -> Vec2 {
        Vec2(GMath.clamp(p.x, minX, maxX), GMath.clamp(p.y, minY, maxY))
    }

    public func intersection(_ o: Rect) -> Rect? {
        let x0 = max(minX, o.minX), y0 = max(minY, o.minY)
        let x1 = min(maxX, o.maxX), y1 = min(maxY, o.maxY)
        guard x1 > x0, y1 > y0 else { return nil }
        return Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Smallest rectangle containing all points, or nil for an empty list.
    /// The smallest rectangle holding both.
    public func union(_ o: Rect) -> Rect {
        let x0 = min(minX, o.minX), y0 = min(minY, o.minY)
        return Rect(x: x0, y: y0, width: max(maxX, o.maxX) - x0, height: max(maxY, o.maxY) - y0)
    }

    public static func bounding(_ points: [Vec2]) -> Rect? {
        guard let f = points.first else { return nil }
        var x0 = f.x, y0 = f.y, x1 = f.x, y1 = f.y
        for p in points.dropFirst() {
            x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y)
        }
        return Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

public enum GMath {
    public static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }
    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    public static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = clamp((x - e0) / (e1 - e0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    /// Cubic ease-in-out on [0, 1].
    public static func easeInOut(_ t: Double) -> Double {
        let t = clamp(t, 0, 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Wraps an angle to (-π, π].
    public static func wrapAngle(_ a: Double) -> Double {
        var r = fmod(a + .pi, 2 * .pi)
        if r < 0 { r += 2 * .pi }
        return r - .pi
    }

    /// Frame-rate independent exponential approach of `current` toward `target`.
    /// `rate` is in 1/s; larger is snappier.
    public static func damp(_ current: Double, _ target: Double, rate: Double, dt: Double) -> Double {
        target + (current - target) * exp(-rate * dt)
    }

    public static func damp(_ current: Vec2, _ target: Vec2, rate: Double, dt: Double) -> Vec2 {
        target + (current - target) * exp(-rate * dt)
    }

    /// Piecewise smooth interpolation through sorted (t, value) keys.
    public static func profile(_ keys: [(Double, Double)], at t: Double) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        if t <= first.0 { return first.1 }
        if t >= last.0 { return last.1 }
        for i in 1..<keys.count where t <= keys[i].0 {
            let (t0, v0) = keys[i - 1], (t1, v1) = keys[i]
            return lerp(v0, v1, smoothstep(t0, t1, t))
        }
        return last.1
    }
}

/// Critically damped spring: eases in and out instead of the exponential
/// "snap then settle" of `GMath.damp`. Used for head turns.
public struct Spring: Sendable {
    public var value: Double
    public var velocity = 0.0
    public init(_ value: Double = 0) { self.value = value }

    /// `omega` is the natural frequency (1/s); larger is snappier. Keep omega·dt small.
    public mutating func update(target: Double, omega: Double, dt: Double) {
        velocity += (-omega * omega * (value - target) - 2 * omega * velocity) * dt
        value += velocity * dt
    }
}

/// Small deterministic RNG (SplitMix64) so behaviour is reproducible in tests.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func range(_ lo: Double, _ hi: Double) -> Double { Double.random(in: lo...hi, using: &self) }
    public mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    public mutating func sign() -> Double { chance(0.5) ? 1 : -1 }
}
