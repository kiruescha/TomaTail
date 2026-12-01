import AppKit
import GeckoCore

/// Reads the mouse pointer once per frame with `NSEvent.mouseLocation`.
///
/// No permission is needed for this (unlike global event monitors for keys,
/// or posting events), and polling once per frame costs next to nothing.
/// The overlay windows stay click-through; nothing here receives events.
@MainActor
final class CursorTracker {
    private var last: Vec2?
    private var velocity = Vec2.zero
    /// Starts large: a pointer parked at launch has not "just moved".
    private var stillTime = 10.0

    /// - Parameters:
    ///   - dt: seconds since the previous frame (0 for an out-of-band redraw).
    ///   - gecko: where the gecko's head is, to tell whether the pointer is on its display.
    func sample(dt: Double, gecko: Vec2, screens: [DesktopScreen]) -> CursorInput {
        let p = DesktopGeometry.cursorLocation()
        if let last, dt > 0 {
            let moved = p.distance(to: last)
            if moved > 0.25 { stillTime = 0 } else { stillTime += dt }
            // Light smoothing: keeps flicks (startle) but removes per-frame jitter.
            let raw = (p - last) / dt
            velocity = GMath.damp(velocity, raw, rate: 25, dt: dt)
            if stillTime > 0.1 { velocity = GMath.damp(velocity, .zero, rate: 20, dt: dt) }
        }
        last = p
        let sameDisplay = DesktopGeometry.screen(containing: p, in: screens)?.id
            == DesktopGeometry.screen(containing: gecko, in: screens)?.id
        return CursorInput(position: p, velocity: velocity, stillTime: stillTime, onSameDisplay: sameDisplay)
    }
}
