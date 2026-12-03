import Foundation

/// Decides when the pet goes home into the notch and when it comes out.
/// Pure logic (the app carries the commands out), so it is tested on its own.
///
/// The rules, as Kirill chose them:
/// - Out on the desktop, it goes home by itself after `homeDelay` without
///   any attention (the pointer near it, a file dragged, the tray used).
///   Never during a break: a break is its time out.
/// - Hovering the notch brings it out, except during focus.
/// - Focus starts: it goes home and gets on with its own things inside.
///   A break starts: it comes out. The break ends (or focus starts): home.
/// - Tapping it in the notch's room brings it out, even during focus.
public struct HomeCoordinator: Sendable {
    public enum Command: Equatable, Sendable {
        case goHome
        case comeOut
        /// Poke its head out of the notch for a moment.
        case peek
    }

    /// Seconds without attention before it goes home (nil: never).
    public var homeDelay: Double?
    /// Seconds since anything paid it attention while it was out.
    public private(set) var idle = 0.0
    /// What the timer is doing now.
    public private(set) var phase: PomodoroPhase?
    public private(set) var timerRunning = false

    public init(homeDelay: Double? = 600) { self.homeDelay = homeDelay }

    /// How long a pet let out during focus stays out without attention.
    public static let focusVisit = 60.0

    public var inFocus: Bool { timerRunning && phase == .focus }
    public var onBreak: Bool { timerRunning && (phase?.isBreak ?? false) }

    /// Call every frame (or so) while the app runs.
    public mutating func update(dt: Double, trip: HomeTrip, attention: Bool) -> Command? {
        guard trip == .none else { idle = 0; return nil }
        if attention { idle = 0; return nil }
        idle += dt
        // Let out during focus (tapped in the room): a short visit only.
        let limit = inFocus ? Self.focusVisit : homeDelay
        guard !onBreak, let delay = limit, idle >= delay else { return nil }
        idle = 0
        return .goHome
    }

    /// The notch opened under the pointer.
    public func notchOpened(trip: HomeTrip) -> Command? {
        guard !inFocus, trip == .home || trip == .entering || trip == .toDoor else { return nil }
        return .comeOut
    }

    /// The pet's room in the notch was tapped: out on the desktop, it is
    /// called home; at home, it is let out.
    public func tappedInRoom(trip: HomeTrip) -> Command? {
        switch trip {
        case .home: .comeOut
        case .none, .leaving: .goHome
        case .toDoor, .entering, .peeking: nil
        }
    }

    /// The timer changed (`running`: it is counting now).
    public mutating func timer(_ events: [PomodoroEvent], phase: PomodoroPhase, running: Bool, trip: HomeTrip) -> Command? {
        self.phase = phase
        timerRunning = running
        idle = 0
        let out = trip == .none || trip == .leaving
        for e in events.reversed() {
            switch e {
            case .started(let p):
                if p == .focus { return out ? .goHome : nil }
                return out ? nil : .comeOut
            case .finished(let p) where p.isBreak:
                return out ? .goHome : nil
            case .lastMinute(.focus):
                return trip == .home ? .peek : nil
            default:
                continue
            }
        }
        return nil
    }
}
