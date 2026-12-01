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
///   re-read every frame (cheap, ~0.06 ms), so the gecko moves with it smoothly;
/// - while a mouse button is down (a drag may be starting) it scans 30×/s and
///   re-reads the gecko's window every frame. A click on a window raises it at
///   once, so the scene is re-ordered right away (`mouseDown(at:)`) instead of
///   waiting for the next scan;
/// - `nudge()` (app switch, Space switch, Accessibility notifications) scans
///   right away.
///
/// Hiding the gecko behind windows doesn't depend on this: the overlay sits in
/// the window stack and the window server does it (see `OverlayController`).
/// The list is only needed for the gecko's decisions and the stacking order.
///
/// Windows that fill a whole display are "walls" (`DesktopScene.separatingWalls`).
///
/// Full scans run on a background queue: they usually take under a
/// millisecond, but the WindowServer sometimes takes 20 ms to answer, which
/// would cost a frame on the main thread.
@MainActor
final class WindowTracker {
    private(set) var scene = DesktopScene.empty
    /// Windows that fill a display, front to back.
    private(set) var walls: [SceneWindow] = []
    /// Bumped whenever the scene (stacking or frames) changes.
    private(set) var generation = 0
    /// Usable display areas, for telling walls apart.
    var displays: [Rect] = []
    /// One of our own windows to treat as an app window (self-test).
    var includeOwnWindow: UInt32?
    private var raw: [SceneWindow] = []
    private var mouseWasDown = false
    /// A window predicted to be raised by a click, and when.
    private var predicted: (id: UInt32, at: Double)?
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

    /// - Parameters:
    ///   - riding: the surface the gecko is on.
    ///   - mouseDown: the left mouse button is pressed; `cursor` is where.
    func update(dt: Double, riding: Surface, mouseDown: Bool = false, cursor: Vec2? = nil) -> DesktopScene {
        sinceScan += dt
        sinceChange += dt
        if mouseDown {
            if !mouseWasDown, let cursor { clicked(at: cursor) }
            sinceChange = min(sinceChange, 0.5)  // keep scanning fast while held
        }
        mouseWasDown = mouseDown
        let interval = sinceChange < 1 ? 1.0 / 30 : 0.25
        if sinceScan >= interval && !scanInFlight {
            scan()
            sinceScan = 0
        }
        if case .window(let id) = riding, sinceChange < 0.6 || mouseDown { refresh(id) }
        return scene
    }

    /// Scan as soon as possible and keep scanning fast for a moment.
    func nudge() {
        sinceChange = 0
        sinceScan = 1
    }

    /// A click raises the window under the pointer: re-order now, so the gecko
    /// is layered right in the very next frame (the scan confirms it).
    private func clicked(at p: Vec2) {
        guard case .window(let id) = scene.frontmost(at: p) else { return }
        let raised = scene.raising(id)
        if raised != scene {
            scene = raised
            generation += 1
        }
        predicted = (id, CACurrentMediaTime())
        nudge()
    }

    private func scan() {
        scanInFlight = true
        scanStarted = CACurrentMediaTime()
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        let pid = pid
        let include = includeOwnWindow
        queue.async { [weak self] in
            let t0 = CACurrentMediaTime()
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            let new = info.compactMap { WindowTracker.parse($0, primaryHeight: primaryHeight, ownPID: pid, include: include) }
            let elapsed = CACurrentMediaTime() - t0
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.received(new, elapsed: elapsed) }
            }
        }
    }

    private func received(_ scanned: [SceneWindow], elapsed: Double) {
        scanInFlight = false
        scans += 1
        if scans > 1, scanTimes.count < 5000 { scanTimes.append(elapsed) }  // the first call warms up (~60 ms)
        var new = scanned
        // The ridden window may have been read more recently than this scan started.
        if let r = lastRefresh, r.at > scanStarted, let i = new.firstIndex(where: { $0.id == r.id }) {
            new[i] = r.window
        }
        guard new != raw else {
            // Same list as last time, but a predicted click-raise may have reordered our scene.
            if scene.windows != layered(raw).scene.windows { apply(raw) }
            return
        }
        apply(new)
    }

    private func apply(_ new: [SceneWindow]) {
        raw = new
        let split = layered(new)
        guard split.scene != scene || split.walls != walls else { return }
        sinceChange = 0
        generation += 1
        scene = split.scene
        walls = split.walls
    }

    /// Splits off the walls, keeping a click-raised window in front for a
    /// moment: a scan can be answered before the window server has raised it.
    private func layered(_ w: [SceneWindow]) -> (scene: DesktopScene, walls: [SceneWindow]) {
        var split = Self.split(w, displays)
        if let p = predicted {
            if CACurrentMediaTime() - p.at < 0.25 { split.scene = split.scene.raising(p.id) } else { predicted = nil }
        }
        return split
    }

    private static func split(_ w: [SceneWindow], _ displays: [Rect]) -> (scene: DesktopScene, walls: [SceneWindow]) {
        DesktopScene.separatingWalls(w, displays: displays)
    }

    /// Re-reads one window (the one the gecko is riding).
    private func refresh(_ id: UInt32) {
        guard let i = scene.index(of: id),
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(id)) as? [[String: Any]],
              let w = info.first,
              let fresh = Self.parse(w, primaryHeight: Double(NSScreen.screens.first?.frame.height ?? 0), ownPID: pid,
                                     include: includeOwnWindow)
        else { return }
        refreshes += 1
        lastRefresh = (id, fresh, CACurrentMediaTime())
        if scene.windows[i] != fresh {
            var windows = scene.windows
            windows[i] = fresh
            scene = DesktopScene(windows: windows)
            if let j = raw.firstIndex(where: { $0.id == id }) { raw[j] = fresh }
            sinceChange = 0
            generation += 1
        }
    }

    /// Normal app windows only (layer 0): not the Dock, menu bar, menus,
    /// panels at higher levels, invisible or tiny windows, or our own overlays.
    nonisolated static func parse(_ w: [String: Any], primaryHeight: Double, ownPID: Int32, include: UInt32? = nil) -> SceneWindow? {
        guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              ((w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0.05,
              let number = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID || number == include,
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
