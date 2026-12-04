import Foundation

/// The gecko as a `Pet`: a thin wrapper around `GeckoSimulation` with one
/// moving layer, drawn in code (`GeckoPainter`) or wearing a painting
/// (`meshPainter`, the same mesh painter as the painted chameleon).
public final class GeckoPet: Pet {
    public let simulation: GeckoSimulation
    public let kind = PetKind.gecko
    public let habitat = Habitat.freeRoam
    public var painter = GeckoPainter()
    /// The painted, mesh-deformed look (nil: drawn by `painter`). New geckos
    /// start with `GeckoPet.paintedRig`, set by the app.
    public var meshPainter: ChameleonMeshPainter?
    nonisolated(unsafe) public static var paintedRig: ChameleonMeshRig?
    /// The look the mesh painter gets: the painting as it is, no chameleon
    /// extras (tail curl, rocking, tongue, colour change).
    private static let plainLook = ChameleonLook()
    private var pose: GeckoPose
    private var windowsOn = false
    private var frame = 0

    public init(simulation: GeckoSimulation) {
        self.simulation = simulation
        pose = simulation.pose()
        meshPainter = Self.paintedRig.map(Self.meshPainter(rig:))
    }

    /// A mesh painter set up for the gecko: the painting keeps its colours.
    public static func meshPainter(rig: ChameleonMeshRig) -> ChameleonMeshPainter {
        var m = ChameleonMeshPainter(rig: rig)
        m.changesColour = false
        return m
    }

    public func update(dt: Double, context: PetContext) {
        simulation.step(dt: dt, cursor: context.cursor, scene: context.scene)
        windowsOn = context.scene != nil
        pose = simulation.pose()
        frame &+= 1
    }

    public var layers: [PetLayer] {
        guard simulation.homeTrip != .home else { return [] }
        let pose = pose, painter = painter
        let drawLayer: DrawLayer = simulation.homeTrip.isInDoorway ? .menuBar : (windowsOn ? simulation.drawLayer : .top)
        if let mesh = meshPainter {
            let look = Self.plainLook
            return [PetLayer(id: "gecko", kind: .moving, bounds: mesh.bounds(pose, look: look),
                             drawLayer: drawLayer, version: frame, paint: { mesh.paint(pose, look: look, on: $0) })]
        }
        return [PetLayer(id: "gecko", kind: .moving, bounds: pose.bounds,
                         drawLayer: drawLayer, version: frame,
                         paint: { painter.paint(pose, on: $0) })]
    }

    public var focus: Vec2 { simulation.locomotion.position }
    /// The head, which decides the display the frame clock follows.
    public var head: Vec2 { pose.body.first?.point ?? focus }
    public var activity: PetActivity {
        let a = simulation.activity
        // Like the painted chameleon: every step of a slow movement shows (no
        // 30 fps middle gear for the painting).
        return meshPainter != nil && a == .gentle ? .active : a
    }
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

    public var homeTrip: HomeTrip { simulation.homeTrip }
    public func goHome(door: Vec2) -> Bool { simulation.goHome(door: door); return true }
    public func comeOut(door: Vec2, clearance: Double, celebrating: Bool) { simulation.comeOut(door: door, clearance: clearance, celebrating: celebrating) }
    public func settleAtHome(door: Vec2) { simulation.settleAtHome(door: door) }
    public func peek(door: Vec2) { simulation.peek(door: door) }

    @discardableResult
    public func attend(to point: Vec2?, turning: Bool) -> Bool {
        simulation.attend(point, turns: turning)
        return true
    }
}
