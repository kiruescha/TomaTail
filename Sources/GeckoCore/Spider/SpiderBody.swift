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

/// Eight-legged gait: the two tetrapod groups alternate, like the gecko's
/// trot (`Gait`) with four legs per group. Feet are stored in world
/// coordinates and stay planted while the body moves over them.
public struct SpiderGait: Sendable {
    public private(set) var legs: [SpiderLeg]
    private var lastGroup = 1

    public init(feet: [Vec2]) {
        legs = (0..<8).map { SpiderLeg(index: $0, foot: feet[$0], stepStart: feet[$0], stepProgress: nil) }
    }

    public mutating func update(dt: Double, ideal: [Vec2], velocity: Vec2, length L: Double,
                                attach: [Vec2], reach: [Double]) {
        let speed = velocity.length
        let speedFactor = GMath.clamp(speed / (3 * L), 0, 1)
        let stepDuration = max(0.05, min(GMath.lerp(0.16, 0.08, speedFactor), 0.12 * L / max(speed, 1e-6)))
        let rawLead = velocity * (stepDuration * 0.6)
        let lead = rawLead.normalized(or: .zero) * min(rawLead.length, 0.08 * L)

        func landing(_ i: Int) -> Vec2 {
            let t = ideal[i] + lead + legs[i].stepOffset
            let d = t - attach[i]
            return d.length > 0.95 * reach[i] ? attach[i] + d.normalized() * (0.95 * reach[i]) : t
        }

        for i in legs.indices {
            guard var p = legs[i].stepProgress else { continue }
            p += dt / stepDuration
            let target = landing(i)
            if p >= 1 {
                legs[i].foot = target
                legs[i].stepProgress = nil
            } else {
                var foot = Vec2.lerp(legs[i].stepStart, target, GMath.easeInOut(p))
                if foot.distance(to: attach[i]) > reach[i] { foot = attach[i] + (foot - attach[i]).normalized() * reach[i] }
                legs[i].foot = foot
                legs[i].stepProgress = p
            }
        }

        let stepping = Set(legs.filter { !$0.isPlanted }.map(\.group))
        let moving = speed > 0.05 * L
        let trigger = (moving ? 0.07 : 0.03) * L
        var need = [0.0, 0.0], forced = [false, false]
        for leg in legs where leg.isPlanted {
            let err = leg.foot.distance(to: ideal[leg.index] + leg.stepOffset)
            need[leg.group] = max(need[leg.group], err)
            if err > 0.22 * L || leg.foot.distance(to: attach[leg.index]) > reach[leg.index] { forced[leg.group] = true }
        }
        let preferred = 1 - lastGroup
        for g in [preferred, 1 - preferred] {
            guard !stepping.contains(g), need[g] > trigger, !stepping.contains(1 - g) || forced[g] else { continue }
            for i in legs.indices where legs[i].group == g && legs[i].isPlanted {
                if legs[i].foot.distance(to: ideal[i] + legs[i].stepOffset) > trigger * 0.4 || forced[g] {
                    legs[i].stepStart = legs[i].foot
                    legs[i].stepProgress = 0
                }
            }
            lastGroup = g
            break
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

    /// Holds every foot at the given spot, off the ground (dangling, falling).
    public mutating func hold(feet: [Vec2]) {
        for i in legs.indices {
            legs[i].foot = feet[i]
            legs[i].stepStart = feet[i]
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
        let a = pose.heading.angle
        return GPath.ellipse(center: pose.abdomenCenter, rx: pose.abdomenRadii.x, ry: pose.abdomenRadii.y, angle: a)
            .appending(.ellipse(center: pose.cephCenter, rx: pose.cephRadii.x, ry: pose.cephRadii.y, angle: a))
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
        let h = pose.heading, p = h.perpendicular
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

/// Draws webs: thin round strokes of white at about half opacity (they read
/// on light and dark wallpapers), over the same flat shadow at very low opacity.
public enum WebPainter {
    public static let strandColor = RGBA(1, 1, 1)
    public static let strandOpacity = 0.55
    public static let shadowOpacity = 0.09
    public static let width = 1.0

    public static func paint(_ web: WebSimulation, on canvas: GeckoCanvas) {
        let strands = web.visibleStrands()
        guard !strands.isEmpty else { return }
        let offset = PetPaint.shadowOffset(web.scale)
        // Group by opacity (fading pieces), one stroke call per group, so
        // crossings don't double up.
        var groups: [Int: GPath] = [:]
        for s in strands {
            let k = Int((s.opacity * 8).rounded(.up))
            guard k > 0 else { continue }
            var p = groups[k] ?? GPath()
            p.move(s.a); p.line(s.b)
            groups[k] = p
        }
        for (k, path) in groups {
            let o = Double(k) / 8
            canvas.stroke(path.translated(by: offset), color: RGBA(0, 0, 0, shadowOpacity * o), width: width)
        }
        for (k, path) in groups {
            let o = Double(k) / 8
            canvas.stroke(path, color: strandColor.withAlpha(strandOpacity * o), width: width)
        }
    }

    /// One loose thread (a dragline, a strand being laid).
    public static func thread(_ a: Vec2, _ b: Vec2, length L: Double, on canvas: GeckoCanvas) {
        let p = GPath.polyline([a, b])
        canvas.stroke(p.translated(by: PetPaint.shadowOffset(L)), color: RGBA(0, 0, 0, shadowOpacity), width: width)
        canvas.stroke(p, color: strandColor.withAlpha(strandOpacity), width: width)
    }
}
