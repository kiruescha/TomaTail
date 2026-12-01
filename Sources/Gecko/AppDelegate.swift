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
        let layer = scene == nil ? DrawLayer.top : simulation.drawLayer
        overlay.render(pose, screens: screens, layer: layer, scene: simulation.surfaces.scene, generation: windowTracker.generation,
                       reassert: windowTracker.isHeld)
        if scene != nil { watchStack(layer: layer, dt: dt) }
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

    private var heldTime = -1.0
    private var nextStackCheck = 0.0

    /// Diagnostics: around clicks near the gecko, check the real window stack
    /// a moment after mouse-down and twice a second while held, and log
    /// anything out of place to ~/Library/Logs/Gecko.log.
    private func watchStack(layer: DrawLayer, dt: Double) {
        guard windowTracker.isHeld else { heldTime = -1; return }
        if heldTime < 0 {
            heldTime = 0
            nextStackCheck = 0.1
            let cursor = DesktopGeometry.cursorLocation()
            let near = cursor.distance(to: simulation.locomotion.position) < 4 * simulation.settings.length
                || simulation.surfaces.scene.frontmost(at: cursor) == simulation.surface
            guard near else { nextStackCheck = .infinity; return }
            let s = simulation.surfaces.scene
            DebugLog.write("Mouse down near the gecko: on \(simulation.surface), layer \(layer), "
                           + "stack \(s.windows.prefix(4).map { s.walls.contains($0.id) ? "\($0.id)(wall)" : "\($0.id)" })")
            return
        }
        heldTime += dt
        guard heldTime >= nextStackCheck else { return }
        nextStackCheck = heldTime + 0.5
        if let problem = overlay.stackProblem(for: layer, scene: simulation.surfaces.scene) {
            DebugLog.write(String(format: "Stack problem %.2f s after mouse-down: ", heldTime) + problem)
        }
    }

    /// The gecko's overlay belongs to one Space, so during a swipe it slides
    /// away with the old desktop. Once the new desktop shows, the gecko walks
    /// in from the side of the desktop it left (`DesktopSwitch.entersFromRight`).
    private func spaceChanged(retry: Int = 0) {
        windowTracker.nudge()
        guard let screen = DesktopGeometry.screen(containing: simulation.locomotion.position, in: screens) else { return }
        let (direction, detail) = spaceDirection.update(display: screen.id)
        // The Space list can lag the notification a little: look again shortly.
        if direction == 0, retry < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                MainActor.assumeIsolated { self?.spaceChanged(retry: retry + 1) }
            }
            return
        }
        let leftBehind = overlay.isLeftBehind(on: screen.id)
        let fromRight = DesktopSwitch.entersFromRight(direction: direction)
        DebugLog.write("Space changed: \(detail), direction \(direction), overlay left behind \(String(describing: leftBehind)), "
                       + "enters from the \(fromRight ? "right" : "left")")
        guard settings.isVisible, leftBehind == true else { return }
        overlay.abandonSpace()
        simulation.walkIn(to: screen.walkable, fromRight: fromRight)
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

/// A few lines of diagnostics in ~/Library/Logs/Gecko.log (Space switches).
enum DebugLog {
    static func write(_ line: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Gecko.log")
        let text = ISO8601DateFormatter().string(from: Date()) + " " + line + "\n"
        guard let data = text.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }
}
