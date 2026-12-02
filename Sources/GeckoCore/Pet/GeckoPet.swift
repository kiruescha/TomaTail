import Foundation

/// The gecko as a `Pet`: a thin wrapper around `GeckoSimulation` with one
/// moving layer. Looks and behaves exactly as before the Pet protocol.
public final class GeckoPet: Pet {
    public let simulation: GeckoSimulation
    public let kind = PetKind.gecko
    public let habitat = Habitat.freeRoam
    public var painter = GeckoPainter()
    private var pose: GeckoPose
    private var windowsOn = false
    private var frame = 0

    public init(simulation: GeckoSimulation) {
        self.simulation = simulation
        pose = simulation.pose()
    }

    public func update(dt: Double, context: PetContext) {
        simulation.step(dt: dt, cursor: context.cursor, scene: context.scene)
        windowsOn = context.scene != nil
        pose = simulation.pose()
        frame &+= 1
    }

    public var layers: [PetLayer] {
        let pose = pose, painter = painter
        return [PetLayer(id: "gecko", kind: .moving, bounds: pose.bounds,
                         drawLayer: windowsOn ? simulation.drawLayer : .top, version: frame,
                         paint: { painter.paint(pose, on: $0) })]
    }

    public var focus: Vec2 { simulation.locomotion.position }
    /// The head, which decides the display the frame clock follows.
    public var head: Vec2 { pose.body.first?.point ?? focus }
    public var activity: PetActivity { simulation.activity }
    public var isPaused: Bool {
        get { simulation.isPaused }
        set { simulation.isPaused = newValue }
    }
    public var followsCursor: Bool {
        get { simulation.followsCursor }
        set { simulation.followsCursor = newValue }
    }

    public func configure(length: Double, speedMultiplier: Double) {
        simulation.setSettings(.init(length: length, speedMultiplier: speedMultiplier))
        pose = simulation.pose()
    }

    public func setDisplays(_ areas: [Rect]) {
        simulation.setWorld(World(areas: areas))
    }

    public func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool {
        simulation.walkIn(to: area, fromRight: fromRight)
        return true
    }

    public var statusLabel: String { simulation.state.rawValue }

    @discardableResult
    public func attend(to point: Vec2?) -> Bool {
        simulation.attend(point)
        return true
    }
}
