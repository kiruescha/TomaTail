import Foundation

/// How long each part of a Pomodoro cycle lasts, and what starts by itself.
public struct PomodoroSettings: Codable, Equatable, Sendable {
    public var focus: TimeInterval = 25 * 60
    public var shortBreak: TimeInterval = 5 * 60
    public var longBreak: TimeInterval = 15 * 60
    /// Focus rounds before a long break.
    public var rounds = 4
    public var autoStartBreaks = true
    public var autoStartFocus = false
    public var sound = true

    public init() {}

    public init(focus: TimeInterval, shortBreak: TimeInterval, longBreak: TimeInterval, rounds: Int = 4) {
        self.focus = focus
        self.shortBreak = shortBreak
        self.longBreak = longBreak
        self.rounds = rounds
    }

    public func duration(of phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .focus: focus
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }

    /// The ready-made sets offered in the panel.
    public static let presets: [(name: String, settings: PomodoroSettings)] = [
        ("25/5", PomodoroSettings(focus: 25 * 60, shortBreak: 5 * 60, longBreak: 15 * 60)),
        ("50/10", PomodoroSettings(focus: 50 * 60, shortBreak: 10 * 60, longBreak: 30 * 60)),
        ("15/3", PomodoroSettings(focus: 15 * 60, shortBreak: 3 * 60, longBreak: 10 * 60)),
    ]
}

public enum PomodoroPhase: String, Codable, Sendable {
    case focus, shortBreak, longBreak
    public var isBreak: Bool { self != .focus }
}

/// Something the pets and the notch react to.
public enum PomodoroEvent: Equatable, Sendable {
    case started(PomodoroPhase)
    /// One minute (or less) left in this phase.
    case lastMinute(PomodoroPhase)
    case finished(PomodoroPhase)
    case stopped
}

/// A Pomodoro timer that counts toward the moment the phase ends (not in
/// ticks), so sleep, a busy main thread or a restart of the app never make
/// it drift. Pure value type: the app saves it and calls `tick` now and then.
public struct PomodoroTimer: Codable, Equatable, Sendable {
    public enum State: Codable, Equatable, Sendable {
        /// Nothing running; the next phase is ready to start.
        case idle
        case running(endsAt: Date)
        case paused(remaining: TimeInterval)
    }

    public var settings: PomodoroSettings
    public private(set) var phase: PomodoroPhase = .focus
    /// Which focus round this is (1…settings.rounds).
    public private(set) var round = 1
    public private(set) var state: State = .idle
    /// Focus sessions finished today, and which day that was.
    public private(set) var completedToday = 0
    public private(set) var day: Date?
    private var warnedLastMinute = false

    public init(settings: PomodoroSettings = PomodoroSettings()) { self.settings = settings }

    public var isRunning: Bool { if case .running = state { true } else { false } }
    public var isPaused: Bool { if case .paused = state { true } else { false } }
    public var isIdle: Bool { state == .idle }

    public var duration: TimeInterval { settings.duration(of: phase) }

    public func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .idle: duration
        case .running(let end): max(0, end.timeIntervalSince(now))
        case .paused(let r): r
        }
    }

    /// 0 at the start of the phase, 1 when it is over.
    public func progress(at now: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / duration))
    }

    // MARK: Controls

    public mutating func start(at now: Date) -> [PomodoroEvent] {
        switch state {
        case .running: return []
        case .paused(let r):
            state = .running(endsAt: now.addingTimeInterval(r))
            return []
        case .idle:
            state = .running(endsAt: now.addingTimeInterval(duration))
            warnedLastMinute = false
            return [.started(phase)]
        }
    }

    public mutating func pause(at now: Date) {
        guard case .running(let end) = state else { return }
        state = .paused(remaining: max(0, end.timeIntervalSince(now)))
    }

    /// Back to the start of the focus round (the count of rounds stays).
    public mutating func stop() -> [PomodoroEvent] {
        let was = !isIdle
        state = .idle
        phase = .focus
        warnedLastMinute = false
        return was ? [.stopped] : []
    }

    /// Ends this phase now and moves to the next one (not counted as done).
    public mutating func skip(at now: Date) -> [PomodoroEvent] {
        advance(at: now, completed: false)
    }

    /// Picks a preset or custom durations. A running phase keeps its end time.
    public mutating func apply(_ s: PomodoroSettings) {
        var s = s
        s.autoStartBreaks = settings.autoStartBreaks
        s.autoStartFocus = settings.autoStartFocus
        s.sound = settings.sound
        settings = s
        round = min(round, max(1, s.rounds))
    }

    /// Call every second or so (and on wake): moves on when a phase is over.
    public mutating func tick(at now: Date, calendar: Calendar = .current) -> [PomodoroEvent] {
        if let d = day, !calendar.isDate(d, inSameDayAs: now) { completedToday = 0; day = now }
        guard case .running(let end) = state else { return [] }
        if now >= end { return advance(at: now, completed: true, calendar: calendar) }
        if !warnedLastMinute, end.timeIntervalSince(now) <= 60, duration > 90 {
            warnedLastMinute = true
            return [.lastMinute(phase)]
        }
        return []
    }

    private mutating func advance(at now: Date, completed: Bool, calendar: Calendar = .current) -> [PomodoroEvent] {
        var events: [PomodoroEvent] = completed ? [.finished(phase)] : []
        let ended = phase
        if ended == .focus {
            if completed {
                if let d = day, calendar.isDate(d, inSameDayAs: now) { completedToday += 1 } else { completedToday = 1; day = now }
            }
            phase = round >= settings.rounds ? .longBreak : .shortBreak
        } else {
            round = ended == .longBreak ? 1 : round + 1
            phase = .focus
        }
        state = .idle
        warnedLastMinute = false
        let auto = phase.isBreak ? settings.autoStartBreaks : settings.autoStartFocus
        if auto { events += start(at: now) }
        return events
    }
}
