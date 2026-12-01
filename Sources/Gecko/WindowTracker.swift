import AppKit
import GeckoCore

/// Polls the on-screen window list with `CGWindowListCopyWindowInfo`.
///
/// Positions, sizes, stacking order and owner process are available without
/// any permission (only window *titles* need Screen Recording, and we don't
/// read them). Live move notifications would need Accessibility, so instead:
/// - a full scan 4×/s while nothing changes, 30×/s for a second after a change
///   (dragging, opening, closing), so occlusion keeps up;
/// - while the gecko rides a window that is moving, that one window is
///   re-read every frame (cheap, ~0.06 ms), so the gecko moves with it smoothly.
///
/// Full scans run on a background queue: they usually take under a
/// millisecond, but the WindowServer sometimes takes 20 ms to answer, which
/// would cost a frame on the main thread.
@MainActor
final class WindowTracker {
    private(set) var scene = DesktopScene.empty
    private var sinceScan = 1.0
    private var sinceChange = 10.0
    private var scanInFlight = false
    private var scanStarted = 0.0
    /// Latest single-window read: (id, frame, when).
    private var lastRefresh: (id: UInt32, window: SceneWindow, at: Double)?
    private let pid = ProcessInfo.processInfo.processIdentifier
    private let queue = DispatchQueue(label: "gecko.window-list", qos: .userInitiated)

    // Diagnostics (self-test).
    private(set) var scans = 0
    private(set) var refreshes = 0
    private var scanTimes: [Double] = []

    func update(dt: Double, riding: Surface) -> DesktopScene {
        sinceScan += dt
        sinceChange += dt
        let interval = sinceChange < 1 ? 1.0 / 30 : 0.25
        if sinceScan >= interval && !scanInFlight {
            scan()
            sinceScan = 0
        }
        if case .window(let id) = riding, sinceChange < 0.6 { refresh(id) }
        return scene
    }

    private func scan() {
        scanInFlight = true
        scanStarted = CACurrentMediaTime()
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        let pid = pid
        queue.async { [weak self] in
            let t0 = CACurrentMediaTime()
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            let new = DesktopScene(windows: info.compactMap { WindowTracker.parse($0, primaryHeight: primaryHeight, ownPID: pid) })
            let elapsed = CACurrentMediaTime() - t0
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.received(new, elapsed: elapsed) }
            }
        }
    }

    private func received(_ scanned: DesktopScene, elapsed: Double) {
        scanInFlight = false
        scans += 1
        if scans > 1, scanTimes.count < 5000 { scanTimes.append(elapsed) }  // the first call warms up (~60 ms)
        var new = scanned
        // The ridden window may have been read more recently than this scan started.
        if let r = lastRefresh, r.at > scanStarted, let i = new.index(of: r.id) {
            new.windows[i] = r.window
        }
        guard new != scene else { return }
        sinceChange = 0
        scene = new
    }

    /// Re-reads one window (the one the gecko is riding).
    private func refresh(_ id: UInt32) {
        guard let i = scene.index(of: id),
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(id)) as? [[String: Any]],
              let w = info.first,
              let fresh = Self.parse(w, primaryHeight: Double(NSScreen.screens.first?.frame.height ?? 0), ownPID: pid)
        else { return }
        refreshes += 1
        lastRefresh = (id, fresh, CACurrentMediaTime())
        if scene.windows[i] != fresh {
            var windows = scene.windows
            windows[i] = fresh
            scene = DesktopScene(windows: windows)
            sinceChange = 0
        }
    }

    /// Normal app windows only (layer 0): not the Dock, menu bar, menus,
    /// panels at higher levels, invisible or tiny windows, or our own overlays.
    nonisolated static func parse(_ w: [String: Any], primaryHeight: Double, ownPID: Int32) -> SceneWindow? {
        guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID,
              ((w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0.05,
              let number = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let dict = w[kCGWindowBounds as String] as? NSDictionary,
              let quartz = CGRect(dictionaryRepresentation: dict as CFDictionary),
              quartz.width >= 60, quartz.height >= 40 else { return nil }
        // Quartz has its origin top-left (y down); the simulation uses AppKit space.
        let r = Rect(x: Double(quartz.minX), y: primaryHeight - Double(quartz.minY) - Double(quartz.height),
                     width: Double(quartz.width), height: Double(quartz.height))
        return SceneWindow(id: number, frame: r)
    }

    // MARK: Diagnostics

    var averageScanMilliseconds: Double {
        scanTimes.isEmpty ? 0 : scanTimes.reduce(0, +) / Double(scanTimes.count) * 1000
    }

    /// Median and slowest scan (ms), measured off the main thread.
    var scanSpread: (median: Double, max: Double) {
        let s = scanTimes.sorted()
        return s.isEmpty ? (0, 0) : (s[s.count / 2] * 1000, s.last! * 1000)
    }
}
