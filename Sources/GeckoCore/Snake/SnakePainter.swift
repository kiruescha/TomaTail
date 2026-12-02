import Foundation

/// Everything needed to draw one frame of the snake.
public struct SnakePose: Sendable {
    public var length: Double
    /// Snout tip first.
    public var points: [Vec2]
    /// Half-width at each point (points).
    public var halfWidths: [Double]
    /// How far each point is lifted off the surface, 0…1.
    public var lift: [Double]
    /// Direction the head points (steadier than the neck while gliding).
    public var headDirection: Vec2
    /// Where the eyes look (nil: straight ahead).
    public var gaze: Vec2?
    /// Tongue: 0 in, 1 fully out; `flick` is its wiggle phase.
    public var tongueOut = 0.0
    public var tongueFlick = 0.0
    /// Marking positions shift with this (fraction of L), so a body sliding
    /// along its path keeps its pattern in place on the body.
    public var patternSeed: UInt64 = 1

    public var head: Vec2 { points[0] }

    public var bounds: Rect {
        let r = Rect.bounding(points) ?? Rect(x: 0, y: 0, width: 1, height: 1)
        let pad = 0.07 * length + 0.05 * length * (lift.max() ?? 0) + 2
        var b = Rect(x: r.minX - pad, y: r.minY - pad, width: r.width + 2 * pad, height: r.height + 2 * pad)
        if tongueOut > 0 {
            let tip = head + headDirection * (0.1 * length)
            b = Rect.bounding([b.origin, Vec2(b.maxX, b.maxY), tip + Vec2(4, 4), tip - Vec2(4, 4)]) ?? b
        }
        return b
    }
}

/// Warm olive-brown body, darker brown saddles, a sand ridge, amber eyes.
public struct SnakePalette: Sendable {
    public var body = RGBA(0.56, 0.50, 0.31)
    public var saddle = RGBA(0.36, 0.27, 0.16)
    public var saddleRim = RGBA(0.25, 0.18, 0.11)
    public var saddleCentre = RGBA(0.47, 0.37, 0.22)
    public var crown = RGBA(0.33, 0.26, 0.16)
    public var lip = RGBA(0.80, 0.73, 0.52)
    /// Shading: translucent darks and lights laid over the colours, so the
    /// pattern is shaded with the body.
    public var shade = RGBA(0.13, 0.08, 0.03)
    public var light = RGBA(1.0, 0.94, 0.74)
    public var tongue = RGBA(0.55, 0.11, 0.15)
    public var eyeRing = RGBA(0.22, 0.17, 0.10)
    public var iris = RGBA(0.94, 0.74, 0.33)
    public var pupil = RGBA(0.08, 0.07, 0.06)
    public var highlight = RGBA(1, 1, 1, 0.92)
    public var shadow = RGBA(0, 0, 0)
    public var shadowOpacity = 0.16
    public init() {}
}

/// Draws a `SnakePose`. Stateless.
///
/// The family recipe (top-down, flat fills, amber eyes, flat shadow) with
/// more depth: every cross-section of the body is shaded like a cylinder lit
/// from the top left, in a few flat steps, so the shading turns as the snake
/// turns; where the body crosses itself the upper loop is drawn over the lower
/// one and casts a small shadow on it; a lifted head throws a longer shadow.
public struct SnakePainter: Sendable {
    public var palette = SnakePalette()
    /// Direction toward the light in the plane, and its elevation.
    public var lightDirection = Vec2(-0.51, 0.86).normalized()
    public var lightElevation = 0.78
    public init() {}

    public func bounds(_ pose: SnakePose) -> Rect { pose.bounds }

    public func paint(_ pose: SnakePose, on canvas: GeckoCanvas) {
        let g = SnakeGeometry(pose)
        let L = pose.length
        let base = PetPaint.shadowOffset(L)

        // Ground shadow: body and head in one fill, longer where lifted.
        var shadow = g.outline(from: g.bodyStart, to: g.last, shift: { base * (1 + 2.4 * pose.lift[$0]) })
        shadow = shadow.appending(g.headOutline(shift: base * (1 + 2.4 * pose.lift[0])))
        canvas.fill(shadow, color: palette.shadow.withAlpha(palette.shadowOpacity))

        // Body: tail to head; loops that lie on top are drawn again over the
        // ones below, after their shadow.
        drawRange(g.bodyStart, g.last, g, on: canvas, clipped: false)
        let runs = g.overRuns()
        if !runs.isEmpty {
            let below = g.outline(from: g.bodyStart, to: g.last)
            for run in runs {
                var cast = GPath()
                for r in run.over {
                    cast = cast.appending(g.outline(from: r.lowerBound, to: r.upperBound,
                                                    shift: { base * (0.85 + 2.0 * pose.lift[$0]) }))
                }
                canvas.clip(below) { canvas.fill(cast, color: palette.shadow.withAlpha(0.2)) }
                drawRange(run.range.lowerBound, run.range.upperBound, g, on: canvas, clipped: true)
            }
        }

        // The head lying on its own coils shades them too.
        if g.headIsOverBody {
            let under = g.outline(from: min(g.last, 12), to: g.last)
            canvas.clip(under) {
                canvas.fill(g.headOutline(shift: base * (0.85 + 2.0 * pose.lift[0])), color: palette.shadow.withAlpha(0.2))
            }
        }

        drawTongue(pose, g, on: canvas)
        drawHead(pose, g, on: canvas)
    }

    // MARK: Body

    private func drawRange(_ a: Int, _ b: Int, _ g: SnakeGeometry, on canvas: GeckoCanvas, clipped: Bool) {
        let outline = g.outline(from: a, to: b)
        let draw = {
            canvas.fill(outline, color: palette.body)
            drawMarkings(a, b, g, on: canvas)
            drawShading(a, b, g, on: canvas)
        }
        if clipped { canvas.clip(outline, draw) } else { draw() }
    }

    /// Dorsal saddles with darker rims and lighter centres, and small flank
    /// spots between them, mapped onto the bent body so they curve with it.
    private func drawMarkings(_ a: Int, _ b: Int, _ g: SnakeGeometry, on canvas: GeckoCanvas) {
        let s0 = Double(a) * g.seg, s1 = Double(b) * g.seg
        let L = g.L
        // One fill per tone (shapes of one tone never overlap).
        var rims = GPath(), cores = GPath()
        for m in g.saddles where m.s + m.halfLength > s0 - 2 && m.s - m.halfLength < s1 + 2 {
            rims = rims.appending(g.blotch(at: m.s, halfLength: m.halfLength, across: m.across, skew: m.skew))
            cores = cores.appending(g.blotch(at: m.s, halfLength: m.halfLength * 0.78, across: m.across * 0.9, skew: m.skew))
        }
        canvas.fill(rims, color: palette.saddleRim)
        canvas.fill(cores, color: palette.saddle)
        _ = L
        var spots = GPath()
        for m in g.spots where m.s > s0 - 4 && m.s < s1 + 4 {
            spots = spots.appending(g.blotch(at: m.s, halfLength: m.halfLength, across: 0.2, skew: 0, centre: m.u, detail: 10))
        }
        canvas.fill(spots, color: palette.saddle)
    }

    /// Cylinder shading in flat steps.
    private func drawShading(_ a: Int, _ b: Int, _ g: SnakeGeometry, on canvas: GeckoCanvas) {
        // Thresholds on the lit intensity (0…1) and the overlays they get.
        let steps: [(threshold: Double, dark: Bool, alpha: Double)] = [
            (0.62, true, 0.2), (0.34, true, 0.22), (0.9, false, 0.18), (0.98, false, 0.24),
        ]
        for st in steps {
            let iv = (a...b).map { g.litInterval($0, threshold: st.threshold, light: lightDirection, elevation: lightElevation) }
            if st.dark {
                // Two edge strips: [-1, lo] and [hi, 1].
                let left = g.band(a, b, lower: { _ in -1.02 }, upper: { iv[$0 - a].lo })
                let right = g.band(a, b, lower: { iv[$0 - a].hi }, upper: { _ in 1.02 })
                canvas.fill(left.appending(right), color: palette.shade.withAlpha(st.alpha))
            } else {
                guard iv.contains(where: { $0.hi - $0.lo > 0.01 }) else { continue }
                let band = g.band(a, b, lower: { iv[$0 - a].lo }, upper: { iv[$0 - a].hi })
                canvas.fill(band, color: palette.light.withAlpha(st.alpha))
            }
        }
    }

    // MARK: Head

    private func drawTongue(_ pose: SnakePose, _ g: SnakeGeometry, on canvas: GeckoCanvas) {
        guard pose.tongueOut > 0.02 else { return }
        let L = pose.length
        let dir = pose.headDirection
        let side = dir.perpendicular
        let out = pose.tongueOut
        // It flicks up and down: from above it lengthens and shortens, and the
        // tines open and close.
        let wiggle = sin(pose.tongueFlick)
        let len = 0.052 * L * out * (1 + 0.14 * wiggle)
        let root = pose.head - dir * (0.01 * L)
        let fork = root + dir * len + side * (0.004 * L * wiggle)
        let tine = 0.022 * L * out
        let spread = 0.32 + 0.16 * cos(pose.tongueFlick * 1.3)
        let w = max(0.9, 0.0062 * L)
        var p = GPath()
        p.move(root); p.line(fork)
        p.move(fork); p.line(fork + dir.rotated(by: spread) * tine)
        p.move(fork); p.line(fork + dir.rotated(by: -spread) * tine)
        canvas.stroke(p, color: palette.tongue, width: w)
    }

    private func drawHead(_ pose: SnakePose, _ g: SnakeGeometry, on canvas: GeckoCanvas) {
        let outline = g.headOutline()
        canvas.fill(outline, color: palette.body)
        canvas.clip(outline) {
            // Pale lips along the jaw, a dark crown shield, dark stripes behind the eyes.
            canvas.fill(g.headShape(scaleWidth: 1.0, rim: true), color: palette.lip)
            canvas.fill(g.headShape(scaleWidth: 0.86, rim: false), color: palette.body)
            canvas.fill(g.crown(), color: palette.saddle)
            for s in [-1.0, 1.0] { canvas.fill(g.eyeStripe(side: s), color: palette.saddleRim) }
            // Shading: a dark crescent away from the light, a soft light on top.
            let toLight = lightDirection
            let k = g.headWidth
            var crescent = GPath.ellipse(center: g.headCentre, rx: g.headLen * 3, ry: g.headLen * 3)
            crescent = crescent.appending(g.headOutline(shift: toLight * (0.3 * k), scale: 1.04, reversed: true))
            canvas.fill(crescent, color: palette.shade.withAlpha(0.2))
            canvas.fill(g.headOutline(shift: toLight * (0.38 * k), scale: 0.5), color: palette.light.withAlpha(0.14))
            canvas.fill(g.headOutline(shift: toLight * (0.45 * k), scale: 0.26), color: palette.light.withAlpha(0.16))
        }
        // Nostrils.
        for s in [-1.0, 1.0] {
            canvas.fill(.circle(g.headPoint(0.1, 0.34 * s), 0.0036 * pose.length), color: palette.saddleRim)
        }
        // Eyes: snakes have no eyelids, so they never blink.
        for s in [-1.0, 1.0] {
            let c = g.headPoint(0.36, 0.78 * s)
            let r = 0.29 * g.headWidth
            var off = Vec2.zero
            if let gaze = pose.gaze {
                let v = gaze - c
                if v.length > 1e-3 { off = v.normalized() * (r * 0.3) }
            }
            let eye = GeckoPose.EyePose(center: c, radius: r, pupilOffset: off, openness: 1, pupilScale: 1.05)
            PetPaint.eye(eye, heading: pose.headDirection,
                         colors: .init(ring: palette.eyeRing, iris: palette.iris, pupil: palette.pupil,
                                       highlight: palette.highlight, lid: palette.body), on: canvas)
        }
    }
}

// MARK: SnakeGeometry

/// Precomputed frame geometry: normals, widths, markings.
private struct SnakeGeometry {
    let pose: SnakePose
    let L: Double
    let p: [Vec2]
    let n: [Vec2]   // left normals
    let w: [Double]
    let seg: Double
    let last: Int
    let bodyStart = 2
    // Head frame.
    let tip: Vec2
    let fwd: Vec2
    let left: Vec2
    let headLen: Double
    let headWidth: Double

    struct Saddle { var s, halfLength, across, skew: Double }
    struct Spot { var s, halfLength, u: Double }
    let saddles: [Saddle]
    let spots: [Spot]

    init(_ pose: SnakePose) {
        self.pose = pose
        L = pose.length
        p = pose.points
        last = p.count - 1
        seg = L / Double(last)
        var normals: [Vec2] = []
        for i in 0...last {
            let a = p[max(i - 1, 0)], b = p[min(i + 1, last)]
            normals.append((a - b).normalized().perpendicular)
        }
        n = normals
        w = (0...last).map { pose.halfWidths[$0] * (1 + 0.1 * pose.lift[$0]) }
        let lift0 = 1 + 0.1 * pose.lift[0]
        tip = p[0]
        fwd = pose.headDirection.normalized()
        left = fwd.perpendicular
        headLen = SnakePlan.headLength * L * lift0
        headWidth = SnakePlan.headHalfWidth * L * lift0

        // Markings, fixed on the body.
        var rng = SeededRandom(seed: pose.patternSeed)
        var sad: [Saddle] = []
        var s = 0.115 * L
        var i = 0
        while s < 0.95 * L {
            let t = s / L
            let hw = SnakePlan.halfWidth(at: t) * L
            let hl = hw * GMath.lerp(0.78, 0.62, t) * rng.range(0.9, 1.1)
            sad.append(Saddle(s: s, halfLength: hl, across: 1.08, skew: (i % 2 == 0 ? 1 : -1) * rng.range(0.15, 0.35)))
            s += hw * rng.range(2.0, 2.4) + hl * 0.5
            i += 1
        }
        saddles = sad
        var sp: [Spot] = []
        for k in 0..<(sad.count - 1) where sad[k].s / L < 0.78 {
            let mid = (sad[k].s + sad[k + 1].s) / 2
            let hw = SnakePlan.halfWidth(at: mid / L) * L
            sp.append(Spot(s: mid, halfLength: hw * 0.32, u: 0.74))
            sp.append(Spot(s: mid + hw * 0.25, halfLength: hw * 0.3, u: -0.74))
        }
        spots = sp
    }

    // Body interpolation at arc length s.
    func at(_ s: Double) -> (p: Vec2, n: Vec2, w: Double) {
        let f = GMath.clamp(s / seg, 0, Double(last))
        let i = min(Int(f), last - 1), u = f - Double(i)
        return (Vec2.lerp(p[i], p[i + 1], u), Vec2.lerp(n[i], n[i + 1], u).normalized(), GMath.lerp(w[i], w[i + 1], u))
    }

    /// Body outline between points a and b.
    func outline(from a: Int, to b: Int, shift: ((Int) -> Vec2)? = nil) -> GPath {
        band(a, b, lower: { _ in -1 }, upper: { _ in 1 }, shift: shift)
    }

    /// The strip between cross-section coordinates lower(i)…upper(i) (−1 right edge, +1 left edge).
    func band(_ a: Int, _ b: Int, lower: (Int) -> Double, upper: (Int) -> Double, shift: ((Int) -> Vec2)? = nil) -> GPath {
        guard b > a else { return GPath() }
        var l: [Vec2] = [], r: [Vec2] = []
        l.reserveCapacity(b - a + 1); r.reserveCapacity(b - a + 1)
        for i in a...b {
            let d = shift?(i) ?? .zero
            l.append(p[i] + n[i] * (upper(i) * w[i]) + d)
            r.append(p[i] + n[i] * (lower(i) * w[i]) + d)
        }
        var path = GPath()
        path.smoothThrough(l, startNew: true)
        path.smoothThrough(r.reversed(), startNew: false)
        path.close()
        return path
    }

    /// Range of u (−1…1) where the lit intensity is at least `threshold`.
    func litInterval(_ i: Int, threshold: Double, light: Vec2, elevation: Double) -> (lo: Double, hi: Double) {
        // Cross-section normal at u is (u, √(1−u²)) in (left-normal, up).
        let a = n[i].dot(light) * cos(elevation), c = sin(elevation)
        let R = (a * a + c * c).squareRoot()
        let peakU = a / R
        guard threshold < R else { return (peakU, peakU) }
        // a·sinφ + c·cosφ = R·sin(φ + ψ), u = sinφ.
        let psi = atan2(c, a)
        let s = asin(threshold / R)
        let phi1 = s - psi, phi2 = .pi - s - psi
        let lo = sin(GMath.clamp(min(phi1, phi2), -.pi / 2, .pi / 2))
        let hi = sin(GMath.clamp(max(phi1, phi2), -.pi / 2, .pi / 2))
        return (lo, hi)
    }

    /// A rounded blotch on the body: centred at arc length s, `across` of the half-width wide.
    func blotch(at s: Double, halfLength hl: Double, across: Double, skew: Double, centre u0: Double = 0, detail k: Int = 22) -> GPath {
        var pts: [Vec2] = []
        for j in 0..<k {
            let th = Double(j) / Double(k) * 2 * .pi
            // Squarish (superellipse) blotches: saddles across the back with
            // rounded corners, a little narrower down the flanks, skewed so
            // they don't look stamped.
            let sn = sin(th), cs = cos(th)
            let su = (sn < 0 ? -1.0 : 1.0) * pow(abs(sn), 0.55), sa = (cs < 0 ? -1.0 : 1.0) * pow(abs(cs), 0.6)
            let u = u0 + across * su
            let along = hl * sa * (1 - 0.25 * su * su) + skew * hl * su
            let b = at(s + along)
            pts.append(b.p + b.n * (GMath.clamp(u, -1.05, 1.05) * b.w))
        }
        return .smoothClosed(pts)
    }

    /// Pairs of body points that lie on top of each other (far apart along
    /// the body): the one nearer the head is on top. Returns the runs to draw
    /// again, tail side first, with the points that actually overlap.
    func overRuns() -> [(range: ClosedRange<Int>, over: [ClosedRange<Int>])] {
        var over = Set<Int>()
        let gap = max(8, Int(ceil(4.5 * (w.max() ?? 1) / seg)))
        for i in bodyStart...last {
            guard i + gap <= last else { break }
            for j in (i + gap)...last where p[i].distance(to: p[j]) < (w[i] + w[j]) * 0.96 {
                over.insert(i)
                break
            }
        }
        guard !over.isEmpty else { return [] }
        let sorted = over.sorted()
        var groups: [ClosedRange<Int>] = []
        var start = sorted[0], prev = sorted[0]
        for k in sorted.dropFirst() {
            if k - prev > 3 { groups.append(start...prev); start = k }
            prev = k
        }
        groups.append(start...prev)
        // Expand each group a little so its ends sit on plain body; merge overlaps.
        var runs: [(range: ClosedRange<Int>, over: [ClosedRange<Int>])] = []
        for gr in groups {
            let r = max(bodyStart, gr.lowerBound - 4)...min(last, gr.upperBound + 4)
            if let lastRun = runs.last, lastRun.range.upperBound >= r.lowerBound - 1 {
                runs[runs.count - 1] = (lastRun.range.lowerBound...max(lastRun.range.upperBound, r.upperBound), lastRun.over + [gr])
            } else {
                runs.append((r, [gr]))
            }
        }
        return runs.sorted { $0.range.lowerBound > $1.range.lowerBound }
    }

    var headIsOverBody: Bool {
        guard last > 14 else { return false }
        let c = headCentre
        for j in 14...last where c.distance(to: p[j]) < headWidth + w[j] * 0.8 { return true }
        return false
    }

    // MARK: Head shapes

    /// Head-local point: x from the snout tip (0) back to the neck (1), y across (±1 = widest).
    func headPoint(_ x: Double, _ y: Double) -> Vec2 { tip - fwd * (x * headLen) + left * (y * headWidth) }
    var headCentre: Vec2 { headPoint(0.5, 0) }

    /// Rounded snout, widest at the jaw corners, narrowing into the neck.
    static let headProfile: [(Double, Double)] = [
        (0.00, 0.00), (0.03, 0.30), (0.10, 0.52), (0.24, 0.72), (0.42, 0.86), (0.62, 0.97),
        (0.78, 1.00), (0.92, 0.90), (1.05, 0.70), (1.18, 0.56),
    ]

    func headOutline(shift: Vec2 = .zero, scale: Double = 1, reversed: Bool = false) -> GPath {
        let c = headCentre
        var pts: [Vec2] = []
        let prof = Self.headProfile
        // Counter-clockwise: down the right side from the tip, back up the left.
        for (x, y) in prof { pts.append(headPoint(x, -y)) }
        for (x, y) in prof.reversed().dropLast() where true { pts.append(headPoint(x, y)) }
        pts = pts.map { c + ($0 - c) * scale + shift }
        if reversed { pts.reverse() }
        return .smoothClosed(pts)
    }

    /// The pale lip rim (a ring) or the inner top of the head.
    func headShape(scaleWidth k: Double, rim: Bool) -> GPath {
        var pts: [Vec2] = []
        let prof = Self.headProfile
        for (x, y) in prof { pts.append(headPoint(x + (1 - k) * 0.25, -y * k)) }
        for (x, y) in prof.reversed().dropLast() { pts.append(headPoint(x + (1 - k) * 0.25, y * k)) }
        return .smoothClosed(pts)
    }

    /// Dark spear-shaped shield on the crown, pointing at the snout.
    func crown() -> GPath {
        .smoothClosed([
            headPoint(0.42, 0), headPoint(0.58, -0.26), headPoint(0.82, -0.44), headPoint(1.04, -0.36),
            headPoint(0.92, 0), headPoint(1.04, 0.36), headPoint(0.82, 0.44), headPoint(0.58, 0.26),
        ])
    }

    /// Dark stripe from the eye back to the jaw corner.
    func eyeStripe(side s: Double) -> GPath {
        .smoothClosed([
            headPoint(0.30, 0.62 * s), headPoint(0.42, 0.95 * s), headPoint(0.70, 1.05 * s),
            headPoint(0.86, 0.95 * s), headPoint(0.66, 0.80 * s),
        ])
    }
}
