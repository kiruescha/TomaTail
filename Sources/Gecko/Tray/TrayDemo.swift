import AppKit
import GeckoCore

/// `Gecko --tray-demo <file> <file> <file>`: plays the copy tray through on
/// its own, for a screen recording: something is dragged near the pet, it
/// holds still, takes the first file; then two more; then the pointer rests
/// on the stack and the fan opens. No real mouse is touched.
@MainActor
final class TrayDemo {
    static func requestedFiles() -> [URL]? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--tray-demo") else { return nil }
        let files = args[(i + 1)...].prefix { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
        return files
    }

    private let files: [URL]
    private var time = 0.0
    private var done: Set<Int> = []
    private var dropPoint = Vec2.zero

    init(files: [URL]) { self.files = files }

    func frame(dt: Double, tray: TrayController, pet: Pet) {
        time += dt
        let spot = pet.carrySpot
        func at(_ t: Double, _ step: Int, _ action: () -> Void) {
            if time >= t, !done.contains(step) { done.insert(step); action() }
        }
        at(0.1, 0) { pet.followsCursor = false; tray.store.removeAll() }
        // First drop: one file.
        at(1.5, 1) { tray.demoDragging = true }
        at(2.4, 2) {
            dropPoint = spot.point + Vec2(0.55, 0.35) * spot.dropRadius
            tray.mouseOverride = dropPoint
            tray.demoHover(true)
        }
        at(3.3, 3) { tray.demoDrop(Array(files.prefix(1)), at: dropPoint) }
        at(3.4, 4) { tray.mouseOverride = spot.point + Vec2(6, 4) * spot.size }
        // Second drop: the rest.
        at(5.6, 5) { tray.demoDragging = true }
        at(6.4, 6) {
            dropPoint = spot.point + Vec2(-0.5, 0.45) * spot.dropRadius
            tray.mouseOverride = dropPoint
            tray.demoHover(true)
        }
        at(7.2, 7) { tray.demoDrop(Array(files.dropFirst()), at: dropPoint) }
        at(7.3, 8) { tray.mouseOverride = spot.point + Vec2(6, 4) * spot.size }
        // Rest the pointer on the stack: the fan opens. Then over a card.
        at(9.2, 9) { tray.mouseOverride = spot.point }
        at(10.6, 10) { tray.mouseOverride = spot.point + Vec2(-60, 1.3 * spot.size + 60) }
        at(12.6, 11) { tray.mouseOverride = spot.point + Vec2(6, -4) * spot.size }
        at(13.6, 12) { tray.mouseOverride = nil }
    }
}
