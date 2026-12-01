import AppKit

// Entry point. A plain NSApplication run loop; the UI is the menu bar item.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
