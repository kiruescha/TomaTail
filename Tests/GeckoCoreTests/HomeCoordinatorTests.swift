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
        // Hovering the notch in focus doesn't let it out; tapping it does.
        XCTAssertNil(h.notchOpened(trip: .home))
        XCTAssertEqual(h.tappedInRoom(trip: .home), .comeOut)
        XCTAssertEqual(h.tappedInRoom(trip: .none), .goHome)
        XCTAssertNil(h.tappedInRoom(trip: .entering))
        XCTAssertEqual(h.timer([.finished(.focus), .started(.shortBreak)], phase: .shortBreak, running: true, trip: .home), .comeOut)
        // A break is its time out: no going home on the idle timer.
        for _ in 0..<2000 { XCTAssertNil(h.update(dt: 1, trip: .none, attention: false)) }
        XCTAssertEqual(h.timer([.finished(.shortBreak)], phase: .focus, running: false, trip: .none), .goHome)
        // Not running: hovering brings it out.
        XCTAssertEqual(h.notchOpened(trip: .home), .comeOut)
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
