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
    private let spaceDirection = SpaceDirection()
    private let accessibility = AccessibilityWatcher()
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
        menu.onRequestAccessibility = { [weak self] in
            AccessibilityWatcher.requestAccess()
            self?.accessibility.followFrontmost()
        }
        self.menu = menu
        windowTracker.displays = screens.map(\.walkable)
        accessibility.onChange = { [weak self] in self?.windowTracker.nudge() }

        clock.onFrame = { [weak self] dt in self?.frame(dt) }
        observeSystem()
        apply(settings)

        if let seconds = SelfTest.requestedDuration() {
            selfTest = SelfTest(duration: seconds, overlay: overlay, simulation: simulation, windowTracker: windowTracker)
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
        selfTest?.syntheticWindows(dt: dt, screens: screens)
        var scene: DesktopScene?
        if settings.interactsWithWindows {
            let down = NSEvent.pressedMouseButtons & 1 != 0
            scene = windowTracker.update(dt: dt, riding: simulation.surface, mouseDown: down || selfTest?.dragging == true,
                                         cursor: down ? DesktopGeometry.cursorLocation() : nil)
        }
        simulation.step(dt: dt, cursor: cursor, scene: scene)
        let pose = simulation.pose()
        overlay.render(pose, screens: screens, layer: scene == nil ? .top : simulation.drawLayer,
                       walls: windowTracker.walls, generation: windowTracker.generation)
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
        // Swiped to another desktop.
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        }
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

    /// The gecko's overlay belongs to one Space, so during a swipe it slides
    /// away with the old desktop. Once the new desktop shows, the gecko walks
    /// in from the side it came from: from the right after a swipe to the
    /// next desktop, from the left after one to the previous desktop.
    private func spaceChanged() {
        windowTracker.nudge()
        guard let screen = DesktopGeometry.screen(containing: simulation.locomotion.position, in: screens) else { return }
        let direction = spaceDirection.update(display: screen.id)
        let leftBehind = overlay.isLeftBehind(on: screen.id)
        NSLog("Gecko: Space changed, direction %d, overlay left behind: %@", direction, String(describing: leftBehind))
        guard settings.isVisible, leftBehind == true else { return }
        overlay.abandonSpace()
        simulation.walkIn(to: screen.walkable, fromRight: direction >= 0)
        currentScreenID = nil
        frame(0)
    }

    private func screensChanged() {
        screens = DesktopGeometry.screens()
        windowTracker.displays = screens.map(\.walkable)
        overlay.syncDisplays(screens)
        simulation.setWorld(world())
        currentScreenID = nil
        if settings.isVisible { frame(0) }
    }
}
