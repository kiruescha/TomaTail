import AppKit
import GeckoCore
import GeckoRender

/// One display, in AppKit global coordinates.
struct DesktopScreen {
    let id: CGDirectDisplayID
    /// Full display frame.
    let frame: Rect
    /// Where the gecko may walk: the display's visible frame (no menu bar, no
    /// notch strip, no Dock: the overlay is below all three, so it would be
    /// hidden there), also kept inside the safe area. See `World.usableArea`.
    let walkable: Rect
    let screen: NSScreen
}

/// Coordinate systems on macOS, for reference:
///
/// - AppKit / `NSScreen.frame` / `NSEvent.mouseLocation`: global space with
///   the origin at the **bottom-left** of the primary display (the one with
///   the menu bar, `NSScreen.screens[0]`), y pointing **up**. Other displays
///   can have negative coordinates. GeckoCore uses this space directly.
/// - Core Graphics / Quartz window list / Accessibility (`AXPosition`):
///   origin at the **top-left** of the primary display, y pointing **down**.
///   Convert with `appKitY = primaryHeight - cgY - height` (see below).
enum DesktopGeometry {
    @MainActor
    static func screens() -> [DesktopScreen] {
        NSScreen.screens.compactMap { s in
            guard let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let frame = Rect(s.frame)
            let i = s.safeAreaInsets
            let walk = World.usableArea(frame: frame, visible: Rect(s.visibleFrame),
                                        safeInsets: (Double(i.top), Double(i.left), Double(i.bottom), Double(i.right)))
            return DesktopScreen(id: CGDirectDisplayID(num.uint32Value), frame: frame, walkable: walk, screen: s)
        }
    }

    /// The mouse pointer in AppKit global space, which is the simulation's
    /// space as is (no flip needed, unlike Quartz event locations).
    @MainActor
    static func cursorLocation() -> Vec2 { Vec2(NSEvent.mouseLocation) }

    /// The display whose full frame contains `p` (pointer or gecko).
    static func screen(containing p: Vec2, in screens: [DesktopScreen]) -> DesktopScreen? {
        screens.first { $0.frame.contains(p) }
    }

    /// Converts a rectangle from Quartz (top-left origin) to AppKit space.
    /// Needed in Phase 4 for window frames from CGWindowList / AXUIElement.
    @MainActor
    static func appKitRect(fromQuartz r: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: primaryHeight - r.minY - r.height, width: r.width, height: r.height)
    }
}
