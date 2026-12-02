import XCTest
@testable import GeckoCore

final class NotchLayoutTests: XCTestCase {
    /// A 15" MacBook Air, measured on Kirill's Mac.
    func testMacBookNotch() {
        let frame = Rect(x: 0, y: 0, width: 1710, height: 1112)
        let l = NotchLayout.make(frame: frame, visible: Rect(x: 0, y: 0, width: 1710, height: 1074), safeTop: 37.5,
                                 leftAux: Rect(x: 0, y: 1074.5, width: 751, height: 37.5),
                                 rightAux: Rect(x: 959, y: 1074.5, width: 751, height: 37.5))
        XCTAssertTrue(l.isHardware)
        XCTAssertEqual(l.notch, Rect(x: 751, y: 1074.5, width: 208, height: 37.5))
        XCTAssertEqual(l.door, Vec2(855, 1074.5))
        XCTAssertEqual(l.menuBarHeight, 38)
        XCTAssertTrue(l.hotZone.contains(Vec2(855, 1111.9)))  // pushed against the top edge
        XCTAssertTrue(l.hotZone.contains(Vec2(745, 1080)))    // just beside it
        XCTAssertFalse(l.hotZone.contains(Vec2(700, 1100)))   // a menu bar item
        XCTAssertFalse(l.hotZone.contains(Vec2(855, 1040)))   // well below
    }

    /// An external display without a notch, to the right of the laptop.
    func testVirtualNotchOnAPlainDisplay() {
        let frame = Rect(x: 1710, y: -200, width: 2560, height: 1440)
        let l = NotchLayout.make(frame: frame, visible: Rect(x: 1710, y: -200, width: 2560, height: 1415),
                                 safeTop: 0, leftAux: nil, rightAux: nil)
        XCTAssertFalse(l.isHardware)
        XCTAssertEqual(l.notch.width, NotchLayout.virtualWidth)
        XCTAssertEqual(l.notch.height, 25)
        XCTAssertEqual(l.notch.center.x, 1710 + 1280)
        XCTAssertEqual(l.notch.maxY, 1240)
    }

    func testHiddenMenuBarStillGetsAVirtualNotch() {
        let frame = Rect(x: 0, y: 0, width: 1440, height: 900)
        let l = NotchLayout.make(frame: frame, visible: frame, safeTop: 0, leftAux: nil, rightAux: nil)
        XCTAssertEqual(l.notch.height, NotchLayout.virtualHeight)
        XCTAssertEqual(l.menuBarHeight, 0)
    }

    func testPrefersTheNotchedDisplay() {
        let plain = NotchLayout.make(frame: Rect(x: 0, y: 0, width: 2560, height: 1440),
                                     visible: Rect(x: 0, y: 0, width: 2560, height: 1415), safeTop: 0, leftAux: nil, rightAux: nil)
        let laptop = NotchLayout.make(frame: Rect(x: -1512, y: 0, width: 1512, height: 982),
                                      visible: Rect(x: -1512, y: 0, width: 1512, height: 944), safeTop: 32,
                                      leftAux: Rect(x: -1512, y: 950, width: 657, height: 32),
                                      rightAux: Rect(x: -657, y: 950, width: 657, height: 32))
        XCTAssertEqual(NotchPlacement.choose([plain, laptop]), laptop)
        XCTAssertEqual(NotchPlacement.choose([plain]), plain)
        XCTAssertEqual(laptop.notch.width, 198)
    }

    func testHangingShapesStickToTheTopEdge() {
        let l = NotchLayout.make(frame: Rect(x: 0, y: 0, width: 1710, height: 1112),
                                 visible: Rect(x: 0, y: 0, width: 1710, height: 1074), safeTop: 37.5,
                                 leftAux: Rect(x: 0, y: 1074.5, width: 751, height: 37.5),
                                 rightAux: Rect(x: 959, y: 1074.5, width: 751, height: 37.5))
        let open = l.hanging(width: 560, height: 190)
        XCTAssertEqual(open.maxY, 1112)
        XCTAssertEqual(open.center.x, 855)
    }
}
