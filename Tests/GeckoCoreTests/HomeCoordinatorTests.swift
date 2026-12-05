import XCTest
@testable import GeckoCore

final class HomeCoordinatorTests: XCTestCase {
    func testGoesHomeAfterTheChosenTimeWithoutAttention() {
        var h = HomeCoordinator(homeDelay: 600)
        var cmd: HomeCoordinator.Command?
        for i in 0..<(599 * 2) {
            cmd = h.update(dt: 0.5, trip: .none, attention: i == 400)
            XCTAssertNil(cmd)
        }
        // Attention at 200 s reset the count: home at 200 + 600 s.
        var t = 599.0
        while cmd == nil, t < 900 { cmd = h.update(dt: 0.5, trip: .none, attention: false); t += 0.5 }
        XCTAssertEqual(cmd, .goHome)
        XCTAssertEqual(t, 800, accuracy: 1)
    }

    func testNeverMeansNever() {
        var h = HomeCoordinator(homeDelay: nil)
        for _ in 0..<10_000 { XCTAssertNil(h.update(dt: 1, trip: .none, attention: false)) }
    }

    func testTimerSendsItHomeAndOut() {
        var h = HomeCoordinator()
        XCTAssertEqual(h.timer([.started(.focus)], phase: .focus, running: true, trip: .none), .goHome)
        // Hovering the notch in focus doesn't let it out; the door button does.
        XCTAssertNil(h.notchOpened(trip: .home))
        XCTAssertEqual(h.doorButton(trip: .home), .comeOut)
        XCTAssertEqual(h.doorButton(trip: .none), .goHome)
        XCTAssertNil(h.doorButton(trip: .entering))
        XCTAssertEqual(h.timer([.finished(.focus), .started(.shortBreak)], phase: .shortBreak, running: true, trip: .home), .comeOut)
        // A break is its time out: no going home on the idle timer.
        for _ in 0..<2000 { XCTAssertNil(h.update(dt: 1, trip: .none, attention: false)) }
        XCTAssertEqual(h.timer([.finished(.shortBreak)], phase: .focus, running: false, trip: .none), .goHome)
        // Not running: hovering still only opens the panel.
        XCTAssertNil(h.notchOpened(trip: .home))
    }

    /// Kirill's bug: hovering the notch let the pet out at once. Opening the
    /// panel (hover or click) must never release it, in any timer state or
    /// part of a trip; only the Let Out button does.
    func testHoveringTheNotchNeverLetsThePetOut() {
        var h = HomeCoordinator()
        let trips: [HomeTrip] = [.home, .toDoor, .entering, .leaving, .peeking, .none]
        let timers: [([PomodoroEvent], PomodoroPhase, Bool)] = [
            ([], .focus, false), ([.started(.focus)], .focus, true),
            ([.started(.shortBreak)], .shortBreak, true), ([.stopped], .longBreak, false),
        ]
        for (events, phase, running) in timers {
            _ = h.timer(events, phase: phase, running: running, trip: .home)
            for trip in trips {
                XCTAssertNil(h.notchOpened(trip: trip), "hover released it: \(trip), \(phase), running \(running)")
            }
            XCTAssertEqual(h.doorButton(trip: .home), .comeOut, "Let Out must still work (\(phase))")
        }
    }

    func testShortVisitDuringFocus() {
        var h = HomeCoordinator(homeDelay: 600)
        _ = h.timer([.started(.focus)], phase: .focus, running: true, trip: .home)
        var t = 0.0, cmd: HomeCoordinator.Command?
        while cmd == nil, t < 200 { cmd = h.update(dt: 0.5, trip: .none, attention: false); t += 0.5 }
        XCTAssertEqual(cmd, .goHome)
        XCTAssertEqual(t, HomeCoordinator.focusVisit, accuracy: 1)
    }

    func testPeeksInTheLastMinuteOfFocus() {
        var h = HomeCoordinator()
        _ = h.timer([.started(.focus)], phase: .focus, running: true, trip: .none)
        XCTAssertEqual(h.timer([.lastMinute(.focus)], phase: .focus, running: true, trip: .home), .peek)
        XCTAssertNil(h.timer([.lastMinute(.focus)], phase: .focus, running: true, trip: .none))
    }

    func testStopLeavesItWhereItIs() {
        var h = HomeCoordinator()
        XCTAssertNil(h.timer([.stopped], phase: .focus, running: false, trip: .home))
        XCTAssertNil(h.timer([.stopped], phase: .focus, running: false, trip: .none))
    }
}
