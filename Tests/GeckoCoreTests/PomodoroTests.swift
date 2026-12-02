import XCTest
@testable import GeckoCore

final class PomodoroTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testCountsDownFromTheEndTimeAndSurvivesSleep() {
        var p = PomodoroTimer()
        XCTAssertEqual(p.start(at: t0), [.started(.focus)])
        XCTAssertEqual(p.remaining(at: t0.addingTimeInterval(60)), 24 * 60)
        // The Mac slept for an hour: the focus is over, the break started by itself.
        let later = t0.addingTimeInterval(3600)
        XCTAssertEqual(p.tick(at: later), [.finished(.focus), .started(.shortBreak)])
        XCTAssertEqual(p.phase, .shortBreak)
        XCTAssertEqual(p.completedToday, 1)
    }

    func testPauseKeepsTheRemainingTime() {
        var p = PomodoroTimer()
        _ = p.start(at: t0)
        p.pause(at: t0.addingTimeInterval(100))
        XCTAssertEqual(p.remaining(at: t0.addingTimeInterval(5000)), 25 * 60 - 100)
        _ = p.start(at: t0.addingTimeInterval(5000))
        XCTAssertEqual(p.remaining(at: t0.addingTimeInterval(5010)), 25 * 60 - 110)
    }

    func testLongBreakAfterFourRoundsThenRoundOne() {
        var p = PomodoroTimer(settings: PomodoroSettings(focus: 100, shortBreak: 10, longBreak: 30))
        var now = t0
        var phases: [PomodoroPhase] = []
        for _ in 0..<9 {
            _ = p.start(at: now)
            now = now.addingTimeInterval(p.duration + 1)
            _ = p.tick(at: now)
            phases.append(p.phase)
        }
        XCTAssertEqual(phases, [.shortBreak, .focus, .shortBreak, .focus, .shortBreak, .focus, .longBreak, .focus, .shortBreak])
        XCTAssertEqual(p.round, 1)
    }

    func testLastMinuteWarningOnce() {
        var p = PomodoroTimer()
        _ = p.start(at: t0)
        XCTAssertEqual(p.tick(at: t0.addingTimeInterval(24 * 60 + 1)), [.lastMinute(.focus)])
        XCTAssertEqual(p.tick(at: t0.addingTimeInterval(24 * 60 + 2)), [])
    }

    func testSkipDoesNotCountAndStopGoesBackToFocus() {
        var p = PomodoroTimer()
        _ = p.start(at: t0)
        XCTAssertEqual(p.skip(at: t0.addingTimeInterval(10)), [.started(.shortBreak)])
        XCTAssertEqual(p.completedToday, 0)
        XCTAssertEqual(p.stop(), [.stopped])
        XCTAssertEqual(p.phase, .focus)
        XCTAssertTrue(p.isIdle)
    }

    func testFocusDoesNotStartItselfAfterABreakByDefault() {
        var p = PomodoroTimer(settings: PomodoroSettings(focus: 100, shortBreak: 10, longBreak: 30))
        _ = p.start(at: t0)
        _ = p.tick(at: t0.addingTimeInterval(101))
        XCTAssertTrue(p.isRunning)
        XCTAssertEqual(p.tick(at: t0.addingTimeInterval(112)), [.finished(.shortBreak)])
        XCTAssertTrue(p.isIdle)
        XCTAssertEqual(p.phase, .focus)
    }
}
