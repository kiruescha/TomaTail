import AppKit
import ApplicationServices
import GeckoCore

/// Which way the user switched desktops (Spaces).
///
/// macOS has no public API for the order of Spaces, so this reads it with the
/// private `CGSCopyManagedDisplaySpaces` (looked up at run time with `dlsym`:
/// if it ever disappears, the direction is just unknown). No permission needed.
@MainActor
final class SpaceDirection {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private let mainConnection: MainConnection?
    private let copySpaces: CopySpaces?
    /// Display identifier → current Space id, as of the last call.
    private var current: [String: Int] = [:]

    init() {
        let h = dlopen(nil, RTLD_NOW)
        mainConnection = dlsym(h, "CGSMainConnectionID").map { unsafeBitCast($0, to: MainConnection.self) }
        copySpaces = dlsym(h, "CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: CopySpaces.self) }
        current = read().mapValues(\.current)
    }

    /// Call on every Space change. +1: the display now shows a Space further
    /// right (a swipe to the next desktop), -1: further left, 0: unknown
    /// (also when the Space hasn't changed yet; call again a little later).
    /// `detail` describes what was read, for the log.
    func update(display: CGDirectDisplayID) -> (direction: Int, detail: String) {
        let now = read()
        let key = now.count == 1 ? now.keys.first : Self.uuid(display).flatMap { now[$0] != nil ? $0 : nil }
        guard let key, let entry = now[key], let before = current[key] else { return (0, "no Space info") }
        let detail = "Space \(before) → \(entry.current), order \(entry.order)"
        guard let i = entry.order.firstIndex(of: before), let j = entry.order.firstIndex(of: entry.current), i != j else {
            return (0, detail)
        }
        current = now.mapValues(\.current)
        return (j > i ? 1 : -1, detail)
    }

    private func read() -> [String: (current: Int, order: [Int])] {
        guard let mainConnection, let copySpaces,
              let displays = copySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] else { return [:] }
        var r: [String: (Int, [Int])] = [:]
        for d in displays {
            guard let id = d["Display Identifier"] as? String,
                  let cur = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
                  let spaces = d["Spaces"] as? [[String: Any]] else { continue }
            r[id] = (cur, spaces.compactMap { $0["ManagedSpaceID"] as? Int })
        }
        return r
    }

    private static func uuid(_ display: CGDirectDisplayID) -> String? {
        guard let u = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String?
    }
}

/// Optional Accessibility ("live window tracking").
///
/// Without it the window list is polled (see `WindowTracker`), which is enough
/// for everything. With it, the frontmost app's window notifications (moved,
/// resized, focus changed, created, minimised) trigger a scan right away, so
/// a window moved by the keyboard or a window manager is noticed within a frame
/// instead of up to a quarter of a second later.
///
/// macOS ties the permission to the app's code signature: `scripts/make-app.sh`
/// signs with a stable identity when one is available, otherwise the grant is
/// lost after every rebuild.
@MainActor
final class AccessibilityWatcher {
    var onChange: (() -> Void)?
    private var observer: AXObserver?
    private var observedPID: pid_t = 0

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt (only when the user asks for it from the menu).
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onChange?()  // an app switch raises windows: re-read the stack (no permission needed)
                self?.followFrontmost()
            }
        }
        followFrontmost()
    }

    /// Subscribes to the frontmost app's window notifications, if permitted.
    func followFrontmost() {
        guard Self.isTrusted, let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.processIdentifier != observedPID || observer == nil else { return }
        if let old = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .defaultMode)
            observer = nil
        }
        let pid = app.processIdentifier
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let me = Unmanaged<AccessibilityWatcher>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { me.onChange?() }
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let element = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXFocusedWindowChangedNotification,
                  kAXWindowCreatedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification] {
            AXObserverAddNotification(obs, element, n as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        observedPID = pid
    }
}
