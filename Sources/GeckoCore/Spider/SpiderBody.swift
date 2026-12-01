import Foundation

/// Proportions of the spider, as fractions of its body length L (front of
/// the cephalothorax to the back of the abdomen). Seen from above.
public enum SpiderPlan {
    /// Body length as a fraction of the size setting (the gecko's snout-to-tail length).
    public static let lengthFraction = 0.45
    /// Cephalothorax: centre ahead of the waist, semi-axes along/across.
    public static let cephCenter = 0.2, cephRx = 0.22, cephRy = 0.195
    /// Abdomen: round, behind the waist.
    public static let abdomenCenter = -0.26, abdomenRx = 0.31, abdomenRy = 0.285
    /// Where each leg pair leaves the cephalothorax (angle from the heading).
    public static let attachAngle: [Double] = [0.55, 1.2, 1.85, 2.45]
    /// Resting foot direction (angle from the heading) and distance from the cephalothorax centre.
    public static let footAngle: [Double] = [0.42, 1.15, 2.05, 2.7]
    public static let footReach: [Double] = [1.1, 0.95, 0.9, 1.05]
    public static let upper = 0.56, lower = 0.62  // segment lengths as fractions of footReach
    public static let bigEyeRadius = 0.08, smallEyeRadius = 0.034
}

/// One of the eight legs. Index 0–3: left side front to back; 4–7: right side.
public struct SpiderLeg: Sendable {
    public let index: Int
    public var foot: Vec2
    public var stepStart: Vec2
    public var stepProgress: Double?
    /// Where this step lands, relative to the ideal spot (twitches).
    public var stepOffset = Vec2.zero

    public var side: Double { index < 4 ? 1 : -1 }
    public var pair: Int { index % 4 }
    /// Alternating tetrapod: L1, R2, L3, R4 step together, then R1, L2, R3, L4.
    public var group: Int { (pair + (index < 4 ? 0 : 1)) % 2 }
    public var isPlanted: Bool { stepProgress == nil }
    public var lift: Double { stepProgress.map { sin(.pi * $0) } ?? 0 }
}

/// Eight-legged gait: the gecko's trot generalised (`GroupGait`, the same
/// stepping rule, swing timing and eased foot arc), with the two tetrapod
/// groups taking turns. Feet are stored in world coordinates and stay
/// planted while the body moves over them.
public struct SpiderGait: Sendable {
    public private(set) var legs: [SpiderLeg]
    private var lastGroup = 1
    private var stillTime = 0.0

    public init(feet: [Vec2]) {
        legs = (0..<8).map { SpiderLeg(index: $0, foot: feet[$0], stepStart: feet[$0], stepProgress: nil) }
    }

    public mutating func update(dt: Double, ideal rawIdeal: [Vec2], velocity: Vec2, length L: Double,
                                attach: [Vec2], reach: [Double]) {
        let ideal = rawIdeal.indices.map { rawIdeal[$0] + legs[$0].stepOffset }
        let speed = velocity.length
        // Long legs: a longer stride per swing, so feet don't flick across in a few frames.
        let stepDuration = GroupGait.stepDuration(speed: speed, length: L, stride: 0.24 * L)
        let lead = GroupGait.lead(velocity: velocity, stepDuration: stepDuration, length: L)
        stillTime = speed < 0.05 * L ? stillTime + dt : 0
        func landing(_ i: Int) -> Vec2 {
            let t = ideal[i] + lead
            let d = t - attach[i]
            return d.length > 0.92 * reach[i] ? attach[i] + d.normalized() * (0.92 * reach[i]) : t
        }
        var group = legs.map { GroupGait.Leg(group: $0.group, foot: $0.foot, stepStart: $0.stepStart, stepProgress: $0.stepProgress) }
        GroupGait.advanceSteps(&group, dt: dt, stepDuration: stepDuration, landing: landing, attach: attach, reach: reach)
        GroupGait.startSteps(&group, lastGroup: &lastGroup, ideal: ideal, attach: attach, reach: reach, length: L,
                             still: stillTime > 0.12, tuning: .init(trigger: 0.08, stillTrigger: 0.02, maxStretch: 0.2))
        for i in legs.indices {
            legs[i].foot = group[i].foot
            legs[i].stepStart = group[i].stepStart
            legs[i].stepProgress = group[i].stepProgress
        }
    }

    /// One leg lifts and re-plants a little off its spot (a twitch).
    public mutating func twitch(_ i: Int, offset: Vec2) {
        guard legs[i].isPlanted else { return }
        legs[i].stepOffset = offset
        legs[i].stepStart = legs[i].foot
        legs[i].stepProgress = 0
    }

    /// Clears twitch offsets (the legs go back to their spots on the next steps).
    public mutating func settle() {
        for i in legs.indices { legs[i].stepOffset = .zero }
    }

    public mutating func translate(by d: Vec2) {
        for i in legs.indices {
            legs[i].foot += d
            legs[i].stepStart += d
        }
    }

    /// Off the ground (dangling, falling): the feet ease toward the given
    /// spots instead of jumping there.
    public mutating func hold(feet: [Vec2], dt: Double) {
        for i in legs.indices {
            legs[i].foot = GMath.damp(legs[i].foot, feet[i], rate: 6, dt: dt)
            legs[i].stepStart = legs[i].foot
            legs[i].stepProgress = nil
        }
    }
}

/// Everything needed to draw the spider for one frame.
public struct SpiderPose: Sendable {
    public struct LegPose: Sendable {
        public var attach: Vec2
        public var knee: Vec2
        public var foot: Vec2
        public var lift: Double
    }

    public var length: Double
    public var position: Vec2
    /// Unit vector the spider faces.
    public var heading: Vec2
    public var cephCenter: Vec2
    public var cephRadii: Vec2
    public var abdomenCenter: Vec2
    /// The abdomen's long axis (it trails the body's turns a little).
    public var abdomenAxis: Vec2
    public var abdomenRadii: Vec2
    public var legs: [LegPose]
    /// Two big front eyes, then two tiny ones beside them.
    public var eyes: [GeckoPose.EyePose]
    /// Silk the spider is paying out right now (laying a strand, hanging on a dragline).
    public var threads: [(Vec2, Vec2)]

    public var bounds: Rect {
        var pts = [cephCenter, abdomenCenter]
        for l in legs { pts.append(l.knee); pts.append(l.foot) }
        for t in threads { pts.append(t.0); pts.append(t.1) }
        let b = Rect.bounding(pts) ?? Rect(x: position.x, y: position.y, width: 1, height: 1)
        let pad = 0.4 * length + 3
        return Rect(x: b.minX - pad, y: b.minY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
    }
}

/// Muted, warm tones: grey-brown body, a darker chevron, lighter leg tips,
/// amber eyes like the gecko's.
public struct SpiderPalette: Sendable {
    public var body = RGBA(0.56, 0.48, 0.41)
    public var chevron = RGBA(0.42, 0.34, 0.28)
    public var legTips = RGBA(0.71, 0.64, 0.56)
    public var eyeRing = RGBA(0.33, 0.27, 0.22)
    public var iris = RGBA(0.94, 0.76, 0.37)
    public var pupil = RGBA(0.11, 0.12, 0.10)
    public var highlight = RGBA(1, 1, 1, 0.9)
    public var shadow = RGBA(0, 0, 0)
    public var shadowOpacity = 0.16
    public init() {}
}

/// Draws a `SpiderPose` in the gecko's style: flat fills, no outlines, a
/// flat offset shadow, the shared cartoon eyes. Stateless.
public struct SpiderPainter {
    public var palette = SpiderPalette()
    public init() {}

    public func paint(_ pose: SpiderPose, on canvas: GeckoCanvas) {
        let L = pose.length
        for t in pose.threads { WebPainter.thread(t.0, t.1, length: L, on: canvas) }
        drawShadow(pose, on: canvas)
        // Legs first, so the body covers where they join.
        for leg in pose.legs {
            let w = 1 + 0.15 * leg.lift
            canvas.stroke(.polyline([leg.attach, leg.knee]), color: palette.body, width: 0.07 * L * w)
            canvas.stroke(.polyline([leg.knee, leg.foot]), color: palette.body, width: 0.056 * L * w)
            // Lighter tips: the last third of each leg.
            canvas.stroke(.polyline([Vec2.lerp(leg.knee, leg.foot, 0.64), leg.foot]), color: palette.legTips, width: 0.05 * L * w)
        }
        canvas.fill(body(pose), color: palette.body)
        drawChevron(pose, on: canvas)
        let colors = PetPaint.EyeColors(ring: palette.eyeRing, iris: palette.iris, pupil: palette.pupil,
                                        highlight: palette.highlight, lid: palette.body)
        for e in pose.eyes { PetPaint.eye(e, heading: pose.heading, colors: colors, on: canvas) }
    }

    /// Abdomen and cephalothorax as one shape (both ellipses wind the same
    /// way, so they merge; the waist shows as a notch between them).
    private func body(_ pose: SpiderPose) -> GPath {
        GPath.ellipse(center: pose.abdomenCenter, rx: pose.abdomenRadii.x, ry: pose.abdomenRadii.y, angle: pose.abdomenAxis.angle)
            .appending(.ellipse(center: pose.cephCenter, rx: pose.cephRadii.x, ry: pose.cephRadii.y, angle: pose.heading.angle))
    }

    /// The silhouette in black at 16% opacity, offset, in two calls (legs, body).
    private func drawShadow(_ pose: SpiderPose, on canvas: GeckoCanvas) {
        let L = pose.length
        let offset = PetPaint.shadowOffset(L)
        let shade = palette.shadow.withAlpha(palette.shadowOpacity)
        var legs = GPath()
        for l in pose.legs { legs = legs.appending(.polyline([l.attach, l.knee, l.foot])) }
        canvas.stroke(legs.translated(by: offset), color: shade, width: 0.06 * L)
        var shape = body(pose)
        for e in pose.eyes { shape = shape.appending(.circle(e.center, e.radius * 1.12)) }
        canvas.fill(shape.translated(by: offset), color: shade)
    }

    /// The chevron: soft ellipses down the abdomen, each bowed into a
    /// shallow V pointing forward, smaller toward the back.
    private func drawChevron(_ pose: SpiderPose, on canvas: GeckoCanvas) {
        let h = pose.abdomenAxis, p = h.perpendicular
        let rx = pose.abdomenRadii.x, ry = pose.abdomenRadii.y
        var marks = GPath()
        for (i, f) in [0.3, -0.05, -0.38].enumerated() {
            let width = ry * [0.42, 0.4, 0.28][i]
            for side in [1.0, -1.0] {
                let c = pose.abdomenCenter + h * (f * rx) + p * (side * width * 0.95) - h * (width * 0.35)
                marks = marks.appending(.ellipse(center: c, rx: width, ry: rx * 0.085, angle: (p * side - h * 0.45).angle))
            }
        }
        canvas.fill(marks, color: palette.chevron)
    }
}

/// Draws webs so they read on any background, in the same flat style:
/// every strand twice, a thin warm-dark under-stroke and a light strand on
/// top (on white the dark line shows, on dark wallpapers the light one).
/// Spokes and edge threads are a little heavier than the capture scallops;
/// every chain of particles is drawn as one smooth Catmull-Rom curve.
public enum WebPainter {
    public static let underColor = RGBA(0.227, 0.2, 0.173)   // #3a332c
    public static let underOpacity = 0.4
    public static let strandColor = RGBA(1, 0.98, 0.94)
    public static let strandOpacity = 0.8
    /// (under-stroke, strand) widths in points: spokes and edges, capture threads.
    public static let spokeWidths = (1.9, 1.15)
    public static let captureWidths = (1.5, 0.85)

    public static func paint(_ web: WebSimulation, on canvas: GeckoCanvas) {
        // One path per (weight, opacity step), so crossings don't double up.
        var groups: [Int: GPath] = [:]
        for chain in web.visibleChains() {
            let o = Int((chain.opacity * 8).rounded(.up))
            guard o > 0 else { continue }
            let key = (chain.kind == .spiral ? 0 : 100) + o
            groups[key] = (groups[key] ?? GPath()).appending(smooth(chain.points))
        }
        let ordered = groups.sorted { $0.key < $1.key }
        for (key, path) in ordered {
            let w = key >= 100 ? spokeWidths : captureWidths
            canvas.stroke(path, color: underColor.withAlpha(underOpacity * Double(key % 100) / 8), width: w.0)
        }
        for (key, path) in ordered {
            let w = key >= 100 ? spokeWidths : captureWidths
            canvas.stroke(path, color: strandColor.withAlpha(strandOpacity * Double(key % 100) / 8), width: w.1)
        }
    }

    /// A smooth open curve through all points (uniform Catmull-Rom → Bézier).
    public static func smooth(_ pts: [Vec2]) -> GPath {
        var p = GPath()
        guard pts.count > 1 else { return p }
        p.move(pts[0])
        guard pts.count > 2 else { p.line(pts[1]); return p }
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            p.cubic(p1 + (p2 - p0) / 6, p2 - (p3 - p1) / 6, p2)
        }
        return p
    }

    /// One loose thread (a dragline, the silk being laid).
    public static func thread(_ a: Vec2, _ b: Vec2, length L: Double, on canvas: GeckoCanvas) {
        let p = GPath.polyline([a, b])
        canvas.stroke(p, color: underColor.withAlpha(underOpacity), width: captureWidths.0)
        canvas.stroke(p, color: strandColor.withAlpha(strandOpacity), width: captureWidths.1)
    }
}
