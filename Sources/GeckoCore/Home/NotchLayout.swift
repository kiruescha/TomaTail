import Foundation

/// Where the pets' home is on screen: the camera notch of a MacBook, or a
/// drawn "virtual notch" at the top centre of a display without one.
/// AppKit space (y up), like the rest of GeckoCore.
///
/// How the notch is measured (the same way DynamicNotchKit and NotchDrop do):
/// `NSScreen.safeAreaInsets.top` is the notch height, and the notch width is
/// the display width minus the two menu bar areas beside it
/// (`auxiliaryTopLeftArea` and `auxiliaryTopRightArea`).
public struct NotchLayout: Sendable, Equatable {
    /// The display frame.
    public var screen: Rect
    /// The notch: the hardware cutout, or where the virtual notch is drawn.
    public var notch: Rect
    /// True for a real camera notch (nothing can be drawn inside it).
    public var isHardware: Bool
    /// Height of the menu bar strip (0 when it hides itself).
    public var menuBarHeight: Double

    /// Width of the virtual notch, close to the real one on a 14" MacBook Pro.
    public static let virtualWidth = 190.0
    /// Height of the virtual notch when the menu bar hides itself.
    public static let virtualHeight = 24.0

    public init(screen: Rect, notch: Rect, isHardware: Bool, menuBarHeight: Double) {
        self.screen = screen
        self.notch = notch
        self.isHardware = isHardware
        self.menuBarHeight = menuBarHeight
    }

    /// - Parameters:
    ///   - frame: `NSScreen.frame`; `visible`: `NSScreen.visibleFrame`.
    ///   - safeTop: `NSScreen.safeAreaInsets.top`.
    ///   - leftAux, rightAux: `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` (nil without a notch).
    public static func make(frame: Rect, visible: Rect, safeTop: Double, leftAux: Rect?, rightAux: Rect?) -> NotchLayout {
        let bar = max(0, frame.maxY - visible.maxY)
        if safeTop > 0, let l = leftAux, let r = rightAux, l.width > 0, r.width > 0 {
            let w = frame.width - l.width - r.width
            if w > 20 {
                let notch = Rect(x: frame.minX + l.width, y: frame.maxY - safeTop, width: w, height: safeTop)
                return NotchLayout(screen: frame, notch: notch, isHardware: true, menuBarHeight: bar)
            }
        }
        let h = bar > 0 ? bar : virtualHeight
        let w = min(virtualWidth, frame.width / 3)
        let notch = Rect(x: frame.center.x - w / 2, y: frame.maxY - h, width: w, height: h)
        return NotchLayout(screen: frame, notch: notch, isHardware: false, menuBarHeight: bar)
    }

    /// The door the pets use: the middle of the notch's bottom edge.
    public var door: Vec2 { Vec2(notch.center.x, notch.minY) }

    /// Where the pointer counts as "on the notch": a little wider and lower
    /// than the notch itself, up to the very top edge of the display (the
    /// pointer can be pushed against it).
    public var hotZone: Rect {
        let side = 12.0, below = 6.0
        return Rect(x: notch.minX - side, y: notch.minY - below,
                    width: notch.width + 2 * side, height: screen.maxY - notch.minY + below)
    }

    /// A shape of `size` (width, height) hanging from the top of the
    /// display, centred on the notch: the frame of the closed, peeking or
    /// open notch.
    public func hanging(width: Double, height: Double) -> Rect {
        Rect(x: notch.center.x - width / 2, y: screen.maxY - height, width: width, height: height)
    }
}

/// Picks the display for the pets' home: the one with a camera notch, else
/// the main display (the one with the menu bar, listed first by AppKit).
public enum NotchPlacement {
    public static func choose(_ layouts: [NotchLayout]) -> NotchLayout? {
        layouts.first(where: \.isHardware) ?? layouts.first
    }
}
