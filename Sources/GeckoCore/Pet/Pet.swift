import Foundation

/// Which creature lives on the desktop. Only one at a time.
public enum PetKind: String, CaseIterable, Sendable {
    case gecko, chameleon, spider, corgi

    public var displayName: String {
        switch self {
        case .gecko: "Gecko"
        case .chameleon: "Chameleon"
        case .spider: "Spider"
        case .corgi: "Corgi"
        }
    }

    /// Pets offered in the picker. The spider is on hold (its code stays, and
    /// `--pet spider` still runs it in the self-test).
    public static let available: [PetKind] = [.gecko, .chameleon, .corgi]
}

/// Where a pet likes to be.
public enum Habitat: Sendable, Equatable {
    /// Wanders all over the desktop and its windows (the gecko).
    case freeRoam
    /// Settles in a corner of the screen or of a big window (the spider).
    case corners
}

/// How much is moving, so the app can pick a frame rate.
public typealias PetActivity = GeckoSimulation.Activity

/// Everything a pet senses in one frame. Species-agnostic.
public struct PetContext: Sendable {
    /// The pointer this frame (nil: not sensed).
    public var cursor: CursorInput?
    /// The windows on screen, front to back (nil: window interaction is off).
    public var scene: DesktopScene?
    /// The usable area of each display (`NSScreen.visibleFrame`, see `World.usableArea`).
    public var displays: [Rect]
    /// The average colour around the pet (nil: unknown). Only the chameleon asks.
    public var background: RGBA?

    public init(cursor: CursorInput? = nil, scene: DesktopScene? = nil, displays: [Rect] = [], background: RGBA? = nil) {
        self.cursor = cursor
        self.scene = scene
        self.displays = displays
        self.background = background
    }
}

/// One drawing of a pet, shown in its own small click-through window.
public struct PetLayer {
    public enum Kind: Sendable, Equatable {
        /// Moves every frame with the creature (the gecko, the spider).
        case moving
        /// Stays put most of the time (a web). Redrawn only when `version` changes.
        case fixed
    }

    /// Stable while the layer exists; the app keeps one set of windows per id.
    public var id: String
    public var kind: Kind
    /// World-space area the drawing covers (shadow and antialiasing included).
    public var bounds: Rect
    /// Where in the window stack it goes.
    public var drawLayer: DrawLayer
    /// Changes whenever the drawing changes. The app skips redraws while it stays the same.
    public var version: Int
    public var paint: (GeckoCanvas) -> Void

    public init(id: String, kind: Kind, bounds: Rect, drawLayer: DrawLayer, version: Int, paint: @escaping (GeckoCanvas) -> Void) {
        self.id = id
        self.kind = kind
        self.bounds = bounds
        self.drawLayer = drawLayer
        self.version = version
        self.paint = paint
    }
}

/// A desktop creature. The app feeds it what it senses every frame and draws
/// its layers; it knows nothing about AppKit.
///
/// Layers are listed **front to back**: when two layers share a `drawLayer`,
/// the app stacks the later one directly behind the earlier one (a spider in
/// front of its web).
public protocol Pet: AnyObject {
    var kind: PetKind { get }
    var habitat: Habitat { get }
    var displayName: String { get }

    func update(dt: Double, context: PetContext)
    var layers: [PetLayer] { get }

    /// The point the app treats as "where the pet is" (frame clock display,
    /// pointer-on-same-display).
    var focus: Vec2 { get }
    var activity: PetActivity { get }
    var isPaused: Bool { get set }
    var followsCursor: Bool { get set }

    /// Body length in points (the size setting) and animation speed.
    func configure(length: Double, speedMultiplier: Double)
    /// The displays changed (resolution, arrangement, Dock).
    func setDisplays(_ areas: [Rect])
    /// The user switched desktops. Returns true when the pet follows (walks
    /// in on the new desktop); false when it stays home on its own desktop.
    func desktopSwitched(to area: Rect, fromRight: Bool) -> Bool
    /// One line for the self-test: what the pet is doing right now.
    var statusLabel: String { get }

    /// Something is being dragged around at `point` (a file on its way to
    /// the tray), or nil once it is gone. A pet that can, eases to a stop
    /// and watches it; returns false when it can't (the app then just
    /// pauses it).
    @discardableResult
    func attend(to point: Vec2?, turning: Bool) -> Bool

    /// Where it is with respect to its home in the notch.
    var homeTrip: HomeTrip { get }
    /// Walks to the notch's door at `door` and climbs in. False when this
    /// pet can't (it then just stays out).
    @discardableResult
    func goHome(door: Vec2) -> Bool
    /// Climbs out of the notch at `door` onto the desktop, walking clear of
    /// `clearance` points below it (the open notch panel) before it stops;
    /// `celebrating`: then a happy lap (a pomodoro is done).
    func comeOut(door: Vec2, clearance: Double, celebrating: Bool)
    /// Starts at home (no trip).
    func settleAtHome(door: Vec2)
    /// From home: pokes its head out under the notch for a moment.
    func peek(door: Vec2)
}

public extension Pet {
    var displayName: String { kind.displayName }
    @discardableResult
    func attend(to point: Vec2?, turning: Bool) -> Bool { false }
    @discardableResult
    func attend(to point: Vec2?) -> Bool { attend(to: point, turning: true) }
    var homeTrip: HomeTrip { .none }
    @discardableResult
    func goHome(door: Vec2) -> Bool { false }
    func comeOut(door: Vec2, clearance: Double, celebrating: Bool) {}
    func settleAtHome(door: Vec2) {}
    func peek(door: Vec2) {}
}
