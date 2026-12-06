import AppKit
import Sparkle

/// In-app updates through Sparkle: a daily check in the background and
/// "Check for Updates…" in the menu.
///
/// The feed is `SUFeedURL` in Info.plist (https://tomatail.app/appcast.xml,
/// which redirects to the newest published GitHub release's appcast.xml).
/// Every update is checked against `SUPublicEDKey` before it is installed.
/// Both keys are written by scripts/make-app.sh; see docs/DEVELOPMENT.md › Updates.
@MainActor
final class Updates: NSObject, SPUStandardUserDriverDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    /// False in `swift run`, demos and self-tests, and in a build without a feed or key.
    private(set) var isEnabled = false

    /// Starts the updater when the app runs as a real Tomatail.app.
    func start() {
        let info = Bundle.main.infoDictionary ?? [:]
        guard Bundle.main.bundleURL.pathExtension == "app",
              (info["SUFeedURL"] as? String)?.isEmpty == false,
              (info["SUPublicEDKey"] as? String)?.isEmpty == false else {
            DebugLog.write("Updates: off (no SUFeedURL/SUPublicEDKey, or not running from an .app)")
            return
        }
        do {
            try controller.updater.start()
            isEnabled = true
            DebugLog.write("Updates: on, feed \(info["SUFeedURL"] ?? ""), automatic checks \(controller.updater.automaticallyChecksForUpdates)")
        } catch {
            DebugLog.write("Updates: failed to start: \(error.localizedDescription)")
        }
    }

    var canCheck: Bool { isEnabled && controller.updater.canCheckForUpdates }

    func checkNow() {
        guard isEnabled else { return }
        // A menu bar app is never frontmost by itself: bring Sparkle's window forward.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // MARK: SPUStandardUserDriverDelegate

    // Tomatail has no Dock icon or main window, so a scheduled check that finds
    // an update shows Sparkle's window on top instead of quietly behind others.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        true
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate, !state.userInitiated else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true) } }
    }
}
