import Foundation

/// How Leo holds himself — standing, sitting, lying flat (the frog
/// "sploot") or curled up — and the movement from one to another.
///
/// Lying down is a sequence, not a swap: the front legs slide forward and
/// the chest goes down, then the rump, then the hind legs slide out behind
/// one after the other. Getting up runs the other way round: the hind legs
/// come in, the rump pushes up, then the front. Sitting folds the
/// hindquarters under; curling up bends the whole body round.
public struct CorgiPosture: Sendable {
    public enum Kind: String, Sendable { case stand, sit, sploot, curl }

    /// What the body looks like now (fed to `MammalLook`).
    public struct Shape: Sendable, Equatable {
        public var restFront = 0.0
        public var restRear = 0.0
        public var legOut: [Double] = [0, 0, 0, 0]
        public var sit = 0.0
        public var curl = 0.0
        public init() {}
    }

    /// Where it is coming from and going to (equal once it got there).
    public private(set) var from = Kind.stand
    public private(set) var to = Kind.stand
    /// 0 … 1 through the movement from `from` to `to`.
    public private(set) var progress = 1.0
    public private(set) var shape = Shape()
    /// Which hind leg goes out (or comes in) first.
    public var leftFirst = true
    /// Which way round he curls (+1 or -1).
    public var curlSide = 1.0

    public init() {}

    /// Arrived in `kind`, all movement done.
    public func isSettled(in kind: Kind) -> Bool { from == kind && to == kind && progress >= 1 }
    /// Fully up on all four feet: free to walk.
    public var isStanding: Bool {
        isSettled(in: .stand) && shape.restFront < 0.01 && shape.restRear < 0.01 && shape.sit < 0.02 && abs(shape.curl) < 0.02
    }
    /// Anything but standing, or on the way (he stays put meanwhile).
    public var isDown: Bool { !isStanding }

    public static func duration(from a: Kind, to b: Kind) -> Double {
        switch (a, b) {
        case (.stand, .sploot): 1.5
        case (.sploot, .stand): 1.15
        case (_, .sploot): 1.35
        case (.sploot, _): 1.15
        case (_, .curl): 1.5
        case (.curl, _): 0.95
        default: 0.5
        }
    }

    /// Starts moving toward `kind` (turning back halfway if it was just
    /// coming from there).
    public mutating func request(_ kind: Kind) {
        guard kind != to else { return }
        if from != to, kind == from {
            swap(&from, &to)
            progress = 1 - progress
            return
        }
        if from != to { from = progress < 0.5 ? from : to }
        to = kind
        progress = 0
    }

    /// Jumps straight to `kind` (tests, previews, a trip home).
    public mutating func snap(to kind: Kind) {
        from = kind; to = kind; progress = 1
        shape = Self.shape(from: kind, to: kind, progress: 1, leftFirst: leftFirst, curlSide: curlSide)
    }

    public mutating func update(dt: Double) {
        if from != to {
            progress = min(1, progress + dt / Self.duration(from: from, to: to))
            if progress >= 1 { from = to }
        }
        let want = Self.shape(from: from, to: to, progress: from == to ? 1 : progress, leftFirst: leftFirst, curlSide: curlSide)
        // A little smoothing on top, so turning back halfway doesn't jump.
        let r = 14.0
        shape.restFront = GMath.damp(shape.restFront, want.restFront, rate: r, dt: dt)
        shape.restRear = GMath.damp(shape.restRear, want.restRear, rate: r, dt: dt)
        shape.sit = GMath.damp(shape.sit, want.sit, rate: r, dt: dt)
        shape.curl = GMath.damp(shape.curl, want.curl, rate: r, dt: dt)
        for i in 0..<4 { shape.legOut[i] = GMath.damp(shape.legOut[i], want.legOut[i], rate: r, dt: dt) }
        if from == to, progress >= 1, abs(shape.restFront - want.restFront) < 1e-3, abs(shape.curl - want.curl) < 1e-3 {
            shape = want
        }
    }

    /// The body along the way from `a` to `b`.
    public static func shape(from a: Kind, to b: Kind, progress u: Double, leftFirst: Bool, curlSide: Double) -> Shape {
        var s = Shape()
        let ss = GMath.smoothstep
        let (first, second) = leftFirst ? (2, 3) : (3, 2)
        if a == .sploot && b == .sploot {
            s.restFront = 1; s.restRear = 1; s.legOut = [1, 1, 1, 1]
        } else if b == .sploot {
            // Lying down: front legs forward and the chest down, then the
            // rump, then the hind legs slide out, one and then the other.
            s.restFront = ss(0.05, 0.5, u)
            s.restRear = ss(0.38, 0.85, u)
            s.legOut[0] = ss(0.0, 0.45, u)
            s.legOut[1] = ss(0.06, 0.5, u)
            s.legOut[first] = ss(0.55, 0.86, u)
            s.legOut[second] = ss(0.68, 1.0, u)
        } else if a == .sploot {
            // Getting up: hind legs in, rump up, then the front pushes up.
            s.legOut[first] = 1 - ss(0.0, 0.3, u)
            s.legOut[second] = 1 - ss(0.08, 0.38, u)
            s.restRear = 1 - ss(0.12, 0.55, u)
            s.legOut[0] = 1 - ss(0.4, 0.8, u)
            s.legOut[1] = 1 - ss(0.44, 0.84, u)
            s.restFront = 1 - ss(0.42, 0.9, u)
        }
        // Sitting and curling fade in and out with the movement (while
        // lying down from a sit, the sit goes first).
        let e = GMath.easeInOut(u)
        let leaving = b == .sploot ? ss(0, 0.4, u) : e
        s.sit = (a == .sit ? 1 - leaving : 0) + (b == .sit ? e : 0)
        let curlIn = ss(0.15, 1, u), curlOut = ss(0, 0.8, u)
        s.curl = curlSide * ((a == .curl ? 1 - curlOut : 0) + (b == .curl ? curlIn : 0))
        if a == b {
            s.sit = a == .sit ? 1 : 0
            s.curl = a == .curl ? curlSide : 0
        }
        return s
    }
}
