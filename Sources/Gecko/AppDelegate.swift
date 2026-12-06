import AppKit
import GeckoCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Loaded first, and the pets' paintings with it: everything created
    /// after this (the notch room's pet too) already wears its painting.
    private var settings: AppSettings = {
        let s = AppSettings.load()
        PaintedPets.use(s)
        return s
    }()
    private var screens: [DesktopScreen] = []
    /// The one creature on screen (the gecko, the chameleon, or the spider).
    private var pet: Pet!
    /// The gecko or the chameleon (both run on `GeckoSimulation`).
    private var gecko: SimulatedPet? { pet as? SimulatedPet }
    private var chameleon: ChameleonPet? { pet as? ChameleonPet }
    private let colours = ColourSampler()
    private let overlay = OverlayController()
    private let clock = FrameClock()
    private let cursorTracker = CursorTracker()
    private let windowTracker = WindowTracker()
    private let spaceDirection = SpaceDirection()
    private let accessibility = AccessibilityWatcher()
    private var menu: StatusMenu?
    /// Sparkle: background update checks and "Check for Updates…".
    private let updates = Updates()
    /// The pet as a copy tray: drop files and pictures on it, drag them back out.
    private let tray = TrayController()
    private let trayDemo = TrayDemo.requestedFiles().map(TrayDemo.init(files:))
    /// The pets' home in the notch (stage 1: the notch itself).
    private let notch = NotchController()
    private var notchDemo: NotchDemo?
    private var panelDemo: PanelDemo?
    private var homeDemo: HomeDemo?
    private var reactionsDemo: ReactionsDemo?
    private let dragDemo = DragDemo.requested ? DragDemo() : nil
    private var currentScreenID: CGDirectDisplayID?
    /// When the pet goes home into the notch and comes out.
    private var home = HomeCoordinator()
    /// A pet chosen in the menu while the current one was out: it goes home
    /// first, then this one comes out.
    private var pendingPet: PetKind?
    private var homeWasDrawn = false
    private var selfTest: SelfTest?
    /// `--pet gecko|spider` (self-test): overrides the saved choice without saving it.
    private let petOverride = SelfTest.requestedPet()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar app: no Dock icon, no main window. (The .app bundle also sets
        // LSUIElement; this covers running the bare executable with `swift run`.)
        NSApp.setActivationPolicy(.accessory)
        if let dir = NotchGallery.requestedDirectory() {
            NotchGallery.render(to: dir)
            exit(0)
        }

        screens = DesktopGeometry.screens()
        pet = makePet(petOverride ?? settings.pet)

        let menu = StatusMenu(settings: settings)
        menu.onChange = { [weak self] in self?.apply($0) }
        menu.onPauseToggle = { [weak self] in self?.pet.isPaused = $0 }
        menu.onRequestScreenAccess = { ColourSampler.requestAccess(force: true) }
        menu.hasScreenAccess = { [colours] in colours.hasScreenAccess }
        menu.onRequestAccessibility = { [weak self] in
            AccessibilityWatcher.requestAccess()
            self?.accessibility.followFrontmost()
        }
        menu.onTakeClipboard = { [weak self] in self?.tray.takeClipboard() }
        menu.onEmptyTray = { [weak self] in self?.tray.store.removeAll(reason: "menu: Empty Tray") }
        menu.trayCount = { [weak self] in self?.tray.store.count ?? 0 }
        tray.userPaused = { [weak menu] in menu?.isPaused ?? false }
        self.menu = menu
        windowTracker.displays = screens.map(\.walkable)
        accessibility.onChange = { [weak self] in self?.windowTracker.nudge() }

        clock.onFrame = { [weak self] dt in self?.frame(dt) }
        notch.start()
        notch.onTimer = { [weak self] events in self?.timerChanged(events) }
        notch.model.onDoorButton = { [weak self] in self?.doorButtonPressed() }
        // The tray and the notch: the shelf in the room, drops on the notch.
        notch.isContentDrag = { [weak self] in self?.tray.isDraggingContent ?? false }
        tray.onDragChange = { [weak self] dragging in self?.notch.contentDragChanged(dragging) }
        tray.onItemsChange = { [weak self] in self?.refreshShelf() }
        notch.model.onDrop = { [weak self] in
            guard let self else { return false }
            let pb = NSPasteboard(name: .drag)
            let added = self.tray.store.add(from: pb)
            DebugLog.write("Notch drop: \(added) item(s) from the drag pasteboard, types \(pb.types?.map(\.rawValue).prefix(6) ?? [])")
            if added > 0 { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            return added > 0
        }
        notch.model.onDropFile = { [weak self] url in
            self?.tray.store.addFile(url)
            DebugLog.write("Notch drop: took \(url.lastPathComponent)")
        }
        notch.model.dragItem = { [weak self] id in
            guard let self, let item = self.tray.store.items.first(where: { $0.id == id }),
                  let writer = self.tray.store.pasteboardWriter(for: item) else { return nil }
            let provider = NSItemProvider(object: writer as! NSItemProviderWriting)
            // Marked as ours, so dropping it back on the notch changes nothing.
            provider.registerDataRepresentation(forTypeIdentifier: TrayStore.internalType.rawValue, visibility: .ownProcess) { done in
                done(Data(), nil)
                return nil
            }
            return provider
        }
        // All the settings live in the notch; the menu only has quick actions.
        notch.model.app = settings
        notch.model.onAppChange = { [weak self] new in self?.apply(new) }
        notch.model.onRequestScreenAccess = { [weak self] in
            ColourSampler.requestAccess(force: true)
            self?.refreshPermissions()
        }
        notch.model.onRequestAccessibility = { [weak self] in
            AccessibilityWatcher.requestAccess()
            self?.accessibility.followFrontmost()
            self?.refreshPermissions()
        }
        notch.model.onClearTray = { [weak self] in self?.tray.store.removeAll(reason: "notch settings: Clear") }
        notch.model.onTakeClipboard = { [weak self] in self?.tray.takeClipboard() }
        notch.model.removesAfterDragOut = tray.removesAfterDragOut
        notch.model.onRemovesAfterDragOutChange = { [weak self] v in self?.tray.removesAfterDragOut = v }
        menu.onOpenSettings = { [weak self] in
            self?.refreshPermissions()
            self?.notch.openSettings()
        }
        refreshPermissions()
        notch.model.onShelfRemove = { [weak self] id in self?.tray.store.remove([id], reason: "cross on a card in the notch") }
        refreshShelf()
        menu.timerPlayTitle = { [weak self] in
            let start = String(localized: "Start Focus", comment: "Menu item")
            guard let t = self?.notch.model.timer else { return start }
            return t.isRunning ? String(localized: "Pause Timer", comment: "Menu item")
                : t.isPaused ? String(localized: "Resume Timer", comment: "Menu item")
                : (t.phase == .focus ? start : String(localized: "Start Break", comment: "Menu item"))
        }
        menu.timerIsIdle = { [weak self] in self?.notch.model.timer.isIdle ?? true }
        menu.onTimerPlayPause = { [weak self] in self?.notch.model.playPause() }
        menu.onTimerStop = { [weak self] in self?.notch.model.stop() }
        menu.petIsHome = { [weak self] in self?.pet.homeTrip == .home }
        menu.updatesEnabled = { [updates] in updates.isEnabled }
        menu.canCheckForUpdates = { [updates] in updates.canCheck }
        menu.onCheckForUpdates = { [updates] in updates.checkNow() }
        menu.onHomeToggle = { [weak self] in
            guard let self else { return }
            self.send(self.pet.homeTrip == .home ? .comeOut : .goHome)
        }
        notch.model.room.setActive(pet.kind)
        // Every launch starts with the pet climbing out of its home (not in
        // demos and self-tests, which script the pet themselves).
        if !NotchDemo.requested, !PanelDemo.requested, !HomeDemo.requested, !ReactionsDemo.requested, dragDemo == nil, trayDemo == nil, SelfTest.requestedDuration() == nil {
            pet.settleAtHome(door: notch.model.layout.door)
            let t = notch.model.timer
            timerChanged([])  // the coordinator learns about a timer restored from the last run
            if !(t.isRunning && t.phase == .focus) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    MainActor.assumeIsolated { self?.send(.comeOut) }
                }
            }
        }
        if NotchDemo.requested {
            notchDemo = NotchDemo(notch: notch)
        } else if PanelDemo.requested {
            panelDemo = PanelDemo(notch: notch)
        } else if ReactionsDemo.requested {
            pet.settleAtHome(door: notch.model.layout.door)
            reactionsDemo = ReactionsDemo(notch: notch)
        } else if HomeDemo.requested {
            pet.settleAtHome(door: notch.model.layout.door)
            homeDemo = HomeDemo(notch: notch) { [weak self] in self?.send(.comeOut) }
        }
        observeSystem()
        apply(settings)
        // Not in demos and self-tests: they must never show an update window.
        if !NotchDemo.requested, !PanelDemo.requested, !HomeDemo.requested, !ReactionsDemo.requested, dragDemo == nil, trayDemo == nil, SelfTest.requestedDuration() == nil {
            updates.start()
        }

        if let seconds = SelfTest.requestedDuration() {
            selfTest = SelfTest(duration: seconds, overlay: overlay, pet: pet, windowTracker: windowTracker)
            selfTest?.windowReport = { [windowTracker, colours, weak self] in
                (self?.chameleon.map { c in
                    "colour: \(colours.samples) samples from \(colours.source), \(colours.failures) failures, "
                        + "screen access \(colours.hasScreenAccess), adapted to \(c.adaptedTo.map { String(format: "(%.2f %.2f %.2f)", $0.r, $0.g, $0.b) } ?? "nothing")\n"
                } ?? "") + String(format: "windows: %d on screen, %d scans (avg %.2f ms, median %.2f ms, max %.1f ms), %d single-window refreshes",
                       windowTracker.scene.windows.count, windowTracker.scans, windowTracker.averageScanMilliseconds,
                       windowTracker.scanSpread.median, windowTracker.scanSpread.max, windowTracker.refreshes)
            }
        }
    }

    /// A new pet in the middle of the main display.
    private func makePet(_ kind: PetKind) -> Pet {
        let main = screens.first { $0.screen == NSScreen.main } ?? screens.first
        let seed = SelfTest.requestedSeed() ?? UInt64.random(in: 1...UInt64.max)
        switch kind {
        case .gecko:
            return GeckoPet(simulation: GeckoSimulation(settings: simSettings(), world: world(),
                                                        start: main?.walkable.center, seed: seed))
        case .chameleon:
            return ChameleonPet(simulation: GeckoSimulation(settings: simSettings(), world: world(),
                                                            start: main?.walkable.center, seed: seed), seed: seed)
        case .spider:
            return SpiderPet(length: settings.size.length, speedMultiplier: settings.speed.multiplier,
                             displays: screens.map(\.walkable), start: main?.walkable.center, seed: seed,
                             buildSpeed: SelfTest.buildSpeed())
        }
    }

    /// Tears down the old pet's windows and puts the new one on screen.
    private func switchPet(to kind: PetKind) {
        overlay.removeAll()
        let paused = pet.isPaused
        pet = makePet(kind)
        pet.isPaused = paused
        currentScreenID = nil
    }

    // MARK: Frame loop

    private func frame(_ dt: Double) {
        if pet.homeTrip == .home {
            atHomeFrame(dt)
            return
        }
        homeWasDrawn = false
        let cursor = selfTest?.syntheticCursor(dt: dt, screens: screens)
            ?? cursorTracker.sample(dt: dt, gecko: pet.focus, screens: screens)
        selfTest?.syntheticWindows(dt: dt, screens: screens)
        var scene: DesktopScene?
        if settings.interactsWithWindows && dragDemo == nil && homeDemo == nil && reactionsDemo == nil {
            let down = NSEvent.pressedMouseButtons & 1 != 0
            let riding = gecko?.simulation.surface ?? (pet as? SpiderPet)?.homeSurface ?? .desktop
            scene = windowTracker.update(dt: dt, riding: riding, mouseDown: down || selfTest?.dragging == true,
                                         cursor: down ? DesktopGeometry.cursorLocation() : nil)
        }
        var background: RGBA?
        if let chameleon {
            colours.update(dt: dt, centre: chameleon.bodyCentre, radius: 0.7 * settings.size.length,
                           surface: chameleon.simulation.surface, screens: screens)
            background = colours.colour
        }
        pet.update(dt: dt, context: PetContext(cursor: cursor, scene: scene, displays: screens.map(\.walkable),
                                               background: background))
        let layers = pet.layers
        overlay.render(layers, screens: screens, scene: gecko?.simulation.surfaces.scene ?? scene ?? .empty,
                       generation: windowTracker.generation, reassert: windowTracker.isHeld)
        if scene != nil, let front = layers.first { watchStack(layer: front.drawLayer, layerID: front.id, dt: dt) }
        trayDemo?.frame(dt: dt, tray: tray, pet: pet)
        dragDemo?.frame(dt: dt, tray: tray, pet: pet)
        notchDemo?.frame(dt: dt)
        panelDemo?.frame(dt: dt)
        homeDemo?.frame(dt: dt)
        reactionsDemo?.frame(dt: dt)
        let trayBusy = tray.frame(dt: dt, pet: pet, overlay: overlay, layerID: layers.first?.id)
        updateHome(dt: dt, cursor: cursor, trayBusy: trayBusy)
        let doorway = pet.homeTrip.isInDoorway
        if notch.model.doorOpen != doorway { notch.model.doorOpen = doorway }
        if notch.model.room.trip != pet.homeTrip { notch.model.room.trip = pet.homeTrip }
        let demo = notchDemo != nil || dragDemo != nil || panelDemo != nil || homeDemo != nil || reactionsDemo != nil
        let activity = trayBusy || demo ? .active : pet.activity
        clock.setActivity(activity)
        followPetWithClock()
        selfTest?.recordFrame(dt: dt, activity: activity, label: pet.statusLabel)
    }

    /// Keeps the display link on the display under the pet (the gecko's head).
    private func followPetWithClock() {
        let head = pet.homeTrip == .none ? (gecko?.head ?? pet.focus) : notch.model.layout.door - Vec2(0, 2)
        guard let s = screens.first(where: { $0.frame.contains(head) }), s.id != currentScreenID else { return }
        currentScreenID = s.id
        clock.start(on: s.screen)
    }

    private func refreshPermissions() {
        notch.model.hasScreenAccess = colours.hasScreenAccess
        notch.model.hasAccessibility = AccessibilityWatcher.isTrusted
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.notch.model.hasScreenAccess = self.colours.hasScreenAccess
                self.notch.model.hasAccessibility = AccessibilityWatcher.isTrusted
            }
        }
    }

    // MARK: Home in the notch

    /// The notch's shelf shows what is on the tray.
    private func refreshShelf() {
        let store = tray.store
        notch.model.shelf = store.items.map { item in
            ShelfItem(id: item.id, name: item.name, image: store.thumbnail(for: item) { [weak self] in
                MainActor.assumeIsolated { self?.refreshShelf() }
            })
        }
    }

    private var door: Vec2 { notch.model.layout.door }

    /// The pet is at home: nothing of it on the desktop; the frame clock
    /// stops (nothing moves), the notch's room shows it instead.
    private func atHomeFrame(_ dt: Double) {
        if !homeWasDrawn {
            homeWasDrawn = true
            overlay.render([], screens: screens)
            notch.model.room.trip = .home
            tray.setVisible(false)
            notch.model.room.isOut = false
            if let next = pendingPet {
                pendingPet = nil
                switchPet(to: next)
                pet.settleAtHome(door: door)
                notch.model.room.setActive(next)
                send(.comeOut)
                return
            }
        }
        homeDemo?.frame(dt: dt)
        reactionsDemo?.frame(dt: dt)
        let demo = notchDemo != nil || dragDemo != nil || panelDemo != nil || homeDemo != nil || reactionsDemo != nil
        if !demo, selfTest == nil {
            clock.stop()
            currentScreenID = nil
        } else {
            followPetWithClock()  // demos and self-tests keep ticking
            selfTest?.recordFrame(dt: dt, activity: .calm, label: "home")
        }
    }

    /// Out on the desktop: has anyone paid it attention? Time to go home?
    private var lastTrip: HomeTrip = .none
    private var tripClock = 0.0

    private func updateHome(dt: Double, cursor: CursorInput?, trayBusy: Bool) {
        tripClock += dt
        if pet.homeTrip != lastTrip || (ProcessInfo.processInfo.environment["HOME_TRACE"] != nil && Int(tripClock * 4) != Int((tripClock - dt) * 4)) {
            if ProcessInfo.processInfo.environment["HOME_TRACE"] != nil {
                print(String(format: "%.2f trip %@ state %@ at (%.0f, %.0f)", tripClock, "\(pet.homeTrip)", pet.statusLabel, pet.focus.x, pet.focus.y))
            }
            lastTrip = pet.homeTrip
        }
        home.homeDelay = notch.model.homeDelay > 0 ? Double(notch.model.homeDelay) * 60 : nil
        let L = settings.size.length
        let near = cursor.map { $0.position.distance(to: pet.focus) < 3 * L && $0.stillTime < 3 } ?? false
        if let cmd = home.update(dt: dt, trip: pet.homeTrip, attention: near || trayBusy) { send(cmd) }
    }

    /// Opening the notch (hover or click) only shows the room: the pet stays
    /// home until the door button is pressed (`HomeCoordinator.notchOpened`).
    private func doorButtonPressed() {
        if let cmd = home.doorButton(trip: pet.homeTrip) { send(cmd) }
    }

    /// A pomodoro just finished: the pet comes out with a happy lap.
    private var celebrateNext = false

    private func timerChanged(_ events: [PomodoroEvent]) {
        if events.contains(.finished(.focus)) { celebrateNext = true }
        let t = notch.model.timer
        let cmd = home.timer(events, phase: t.phase, running: t.isRunning, trip: pet.homeTrip)
        if let cmd { send(cmd) }
        celebrateNext = false
    }

    private func send(_ cmd: HomeCoordinator.Command) {
        switch cmd {
        case .goHome:
            pet.goHome(door: door)
        case .peek:
            guard settings.isVisible, pet.homeTrip == .home else { return }
            notch.model.room.isOut = true
            pet.peek(door: door)
            homeWasDrawn = false
            currentScreenID = nil
            frame(0)
        case .comeOut:
            guard settings.isVisible else { return }
            notch.model.room.isOut = true
            tray.setVisible(true)
            let open = notch.model.phase == .open
            pet.comeOut(door: door, clearance: open ? Double(notch.model.shapeSize(.open).height - notch.model.notchSize.height) : 0,
                        celebrating: celebrateNext)
            celebrateNext = false
            homeWasDrawn = false
            currentScreenID = nil
            frame(0)  // restarts the clock
        }
    }

    /// A different pet was chosen in the menu: the one outside goes home,
    /// and the new one comes out of the notch.
    private func changePet(to kind: PetKind) {
        notch.model.room.setActive(kind)
        switch pet.homeTrip {
        case .home:
            switchPet(to: kind)
            pet.settleAtHome(door: door)
            send(.comeOut)
        case .none, .toDoor, .entering, .leaving, .peeking:
            if pet.goHome(door: door) {
                pendingPet = kind
            } else {
                switchPet(to: kind)
            }
        }
    }

    // MARK: Settings

    private func simSettings() -> GeckoSimulation.Settings {
        .init(length: settings.size.length, speedMultiplier: settings.speed.multiplier)
    }

    private func world() -> World { World(areas: screens.map(\.walkable)) }

    private func apply(_ new: AppSettings) {
        let switching = petOverride == nil && new.pet != pet.kind
        for kind in PaintedPets.kinds where new.look(for: kind) != settings.look(for: kind) {
            PaintedPets.use(new.look(for: kind), for: kind, on: pet)
            notch.model.room.reloadLook()
        }
        settings = new
        settings.save()
        menu?.settings = new
        if notch.model.app != new { notch.model.app = new }
        if switching { changePet(to: new.pet) }
        // The chameleon matches colours exactly with Screen Recording: asked
        // once, when it is first chosen (never during a self-test).
        if pet.kind == .chameleon, selfTest == nil, SelfTest.requestedDuration() == nil { ColourSampler.requestAccess() }
        pet.configure(length: settings.size.length, speedMultiplier: settings.speed.multiplier)
        pet.followsCursor = new.followsCursor && notchDemo == nil && dragDemo == nil && panelDemo == nil && !HomeDemo.requested && !ReactionsDemo.requested
        overlay.setVisible(new.isVisible)
        tray.setVisible(new.isVisible)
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

    /// Diagnostics: around clicks near the pet, check the real window stack
    /// a moment after mouse-down and twice a second while held, and log
    /// anything out of place to ~/Library/Logs/Gecko.log.
    private func watchStack(layer: DrawLayer, layerID: String, dt: Double) {
        guard windowTracker.isHeld else { heldTime = -1; return }
        let scene = gecko?.simulation.surfaces.scene ?? windowTracker.scene
        if heldTime < 0 {
            heldTime = 0
            nextStackCheck = 0.1
            let cursor = DesktopGeometry.cursorLocation()
            let length = settings.size.length
            let near = cursor.distance(to: pet.focus) < 4 * length
                || (gecko.map { scene.frontmost(at: cursor) == $0.simulation.surface } ?? false)
            guard near else { nextStackCheck = .infinity; return }
            let where_ = gecko.map { "on \($0.simulation.surface), " } ?? ""
            DebugLog.write("Mouse down near the \(pet.displayName.lowercased()): \(where_)layer \(layer), "
                           + "stack \(scene.windows.prefix(4).map { scene.walls.contains($0.id) ? "\($0.id)(wall)" : "\($0.id)" })")
            return
        }
        heldTime += dt
        guard heldTime >= nextStackCheck else { return }
        nextStackCheck = heldTime + 0.5
        if let problem = overlay.stackProblem(for: layer, scene: scene, layerID: layerID) {
            DebugLog.write(String(format: "Stack problem %.2f s after mouse-down: ", heldTime) + problem)
        }
    }

    /// The gecko's overlay belongs to one Space, so during a swipe it slides
    /// away with the old desktop. Once the new desktop shows, the gecko walks
    /// in from the side of the desktop it left (`DesktopSwitch.entersFromRight`).
    /// The spider does the same, leaving its old web behind and building a
    /// new one on the new desktop.
    private func spaceChanged(retry: Int = 0) {
        windowTracker.nudge()
        guard let screen = DesktopGeometry.screen(containing: pet.focus, in: screens) else { return }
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
        _ = pet.desktopSwitched(to: screen.walkable, fromRight: fromRight)
        DebugLog.write("The \(pet.displayName.lowercased()) walks in on the new desktop at \(pet.focus)")
        currentScreenID = nil
        frame(0)
    }

    private func screensChanged() {
        screens = DesktopGeometry.screens()
        windowTracker.displays = screens.map(\.walkable)
        overlay.syncDisplays(screens)
        notch.relayout()
        pet.setDisplays(screens.map(\.walkable))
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
