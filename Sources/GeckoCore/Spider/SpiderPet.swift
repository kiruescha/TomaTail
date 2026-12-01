import Foundation

/// The spider (placeholder until its body and web land): sits still.
public final class SpiderPet: Pet {
    public let kind = PetKind.spider
    public let habitat = Habitat.corners
    public var isPaused = false
    public var followsCursor = true
    public private(set) var bodyLength: Double
    private var position: Vec2

    public init(length: Double, speedMultiplier: Double = 1, displays: [Rect], start: Vec2?, seed: UInt64 = 1, buildSpeed: Double = 1) {
        bodyLength = 0.45 * length
        position = start ?? displays.first?.center ?? .zero
    }

    public func update(dt: Double, context: PetContext) {}
    public var layers: [PetLayer] {
        let p = position, r = bodyLength / 2
        return [PetLayer(id: "spider", kind: .moving, bounds: Rect(x: p.x - r - 4, y: p.y - r - 4, width: 2 * r + 8, height: 2 * r + 8),
                         drawLayer: .top, version: 0, paint: { $0.fill(.circle(p, r), color: RGBA(0.55, 0.47, 0.40)) })]
    }
    public var focus: Vec2 { position }
    public var activity: PetActivity { .calm }
    public func configure(length: Double, speedMultiplier: Double) { bodyLength = 0.45 * length }
    public func setDisplays(_ areas: [Rect]) {}
    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool { false }
    public var statusLabel: String { "idle" }
    public var homeSurface: Surface { .desktop }
    public var webBounds: Rect? { nil }
    public var webComplete: Bool { false }
    public var hubPosition: Vec2? { nil }
    public var selfTestReport: String { "spider: placeholder" }
}
