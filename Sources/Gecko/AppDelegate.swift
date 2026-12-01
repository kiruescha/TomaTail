import AppKit
import GeckoCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings = AppSettings.load()
    private var screens: [DesktopScreen] = []
    private var simulation: GeckoSimulation!
    private let overlay = OverlayController()
    private let clock = FrameClock()
    private let cursorTracker = CursorTracker()
    private let windowTracker = WindowTracker()
    private var menu: StatusMenu?
    private var currentScreenID: CGDirectDisplayID?
    private var selfTest: SelfTest?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar app: no Dock icon, no main window. (The .app bundle also sets
        // LSUIElement; this covers running the bare executable with `swift run`.)
        NSApp.setActivationPolicy(.accessory)

        screens = DesktopGeometry.screens()
        let main = screens.first { $0.screen == NSScreen.main } ?? screens.first
        simulation = GeckoSimulation(settings: simSettings(), world: world(),
                                     start: main?.walkable.center,
                                     seed: SelfTest.requestedSeed() ?? UInt64.random(in: 1...UInt64.max))

        let menu = StatusMenu(settings: settings)
        menu.onChange = { [weak self] in self?.apply($0) }
        menu.onPauseToggle = { [weak self] in self?.simulation.isPaused = $0 }
        self.menu = menu

        clock.onFrame = { [weak self] dt in self?.frame(dt) }
        observeSystem()
        apply(settings)

        if let seconds = SelfTest.requestedDuration() {
            selfTest = SelfTest(duration: seconds, overlay: overlay, simulation: simulation)
            selfTest?.windowReport = { [windowTracker] in
                String(format: "windows: %d on screen, %d scans (avg %.2f ms, median %.2f ms, max %.1f ms), %d single-window refreshes",
                       windowTracker.scene.windows.count, windowTracker.scans, windowTracker.averageScanMilliseconds,
                       windowTracker.scanSpread.median, windowTracker.scanSpread.max, windowTracker.refreshes)
            }
        }
    }

    // MARK: Frame loop

    private func frame(_ dt: Double) {
        let cursor = selfTest?.syntheticCursor(dt: dt, screens: screens)
            ?? cursorTracker.sample(dt: dt, gecko: simulation.locomotion.position, screens: screens)
        let scene = settings.interactsWithWindows ? windowTracker.update(dt: dt, riding: simulation.surface) : nil
        simulation.step(dt: dt, cursor: cursor, scene: scene)
        let pose = simulation.pose()
        overlay.render(pose, screens: screens, occluders: simulation.occluders)
        let activity = simulation.activity
        clock.setActivity(activity)
        followGeckoWithClock(pose)
        selfTest?.recordFrame(dt: dt, activity: activity, state: simulation.state)
    }

    /// Keeps the display link on the display under the gecko's head.
    private func followGeckoWithClock(_ pose: GeckoPose) {
        guard let head = pose.body.first?.point,
              let s = screens.first(where: { $0.frame.contains(head) }), s.id != currentScreenID else { return }
        currentScreenID = s.id
        clock.start(on: s.screen)
    }

    // MARK: Settings

    private func simSettings() -> GeckoSimulation.Settings {
        .init(length: settings.size.length, speedMultiplier: settings.speed.multiplier)
    }

    private func world() -> World { World(areas: screens.map(\.walkable)) }

    private func apply(_ new: AppSettings) {
        settings = new
        settings.save()
        menu?.settings = new
        simulation.setSettings(simSettings())
        simulation.followsCursor = new.followsCursor
        overlay.setVisible(new.isVisible)
        if new.isVisible {
            currentScreenID = nil
            frame(0)  // draws immediately and (re)starts the clock
        } else {
            clock.stop()
        }
    }

    // MARK: System events

    private func observeSystem() {
        let nc = NotificationCenter.default
        // Displays added, removed, rearranged or resolution changed.
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        // No point animating while the displays sleep.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clock.stop() }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.isVisible else { return }
                self.currentScreenID = nil
                self.frame(0)
            }
        }
    }

    private func screensChanged() {
        screens = DesktopGeometry.screens()
        overlay.syncDisplays(screens)
        simulation.setWorld(world())
        currentScreenID = nil
        if settings.isVisible { frame(0) }
    }
}
