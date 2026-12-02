import AppKit

/// Notices when the user drags something (a file, a picture, text) anywhere
/// on screen, so the pet can get ready to catch it.
///
/// The trick Dropover uses: a global monitor for mouse events (which, unlike
/// key events, needs no Accessibility permission) plus the drag pasteboard.
/// Every drag-and-drop writes to `NSPasteboard(name: .drag)`, so when its
/// change count moves on while the button is held, a drag is under way; a
/// plain mouse drag (selecting text, moving a window) leaves it alone.
@MainActor
final class DragWatcher {
    /// A content drag is in progress.
    private(set) var isDragging = false
    /// What is being dragged can go on the tray.
    private(set) var isTrayable = false
    var onChange: ((Bool) -> Void)?

    private let pasteboard = NSPasteboard(name: .drag)
    private var countAtMouseDown = 0
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        countAtMouseDown = pasteboard.changeCount
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }
        let dragged = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
        monitors = [down, dragged, up].compactMap { $0 }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        end()
    }

    /// Called every frame: a drop on our own window ends the drag without a
    /// global mouse-up, so the button state is the final word.
    func poll() {
        if isDragging, NSEvent.pressedMouseButtons & 1 == 0 { end() }
    }

    private func mouseDown() {
        countAtMouseDown = pasteboard.changeCount
    }

    private func mouseDragged() {
        guard !isDragging, pasteboard.changeCount != countAtMouseDown else { return }
        isDragging = true
        isTrayable = TrayStore.canRead(pasteboard)
        onChange?(true)
    }

    func end() {
        countAtMouseDown = pasteboard.changeCount
        guard isDragging else { return }
        isDragging = false
        isTrayable = false
        onChange?(false)
    }
}
