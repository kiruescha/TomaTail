import AppKit
import SwiftUI
import GeckoCore
import GeckoRender

/// The window that holds the notch. Same recipe as boring.notch, NotchDrop
/// and DynamicNotchKit: a borderless, non-activating panel above the menu
/// bar (`.mainMenu + 3`, below system alerts and the screen saver), on every
/// Space and next to full-screen apps, that never takes focus from your app.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        level = .mainMenu + 3
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        ignoresMouseEvents = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Runs the notch: where it is, when the pointer means it (hover intent),
/// and the panel window.
///
/// Hover intent, so it never gets in the way:
/// - The pointer arriving on the notch makes it peek at once (with a light
///   trackpad tick); it opens after resting there `openDelay`, or on a click.
/// - Nothing happens while a mouse button is held (moving a window, selecting
///   text) or when the pointer just flies past the top of the screen.
/// - Open, it stays open while the pointer is over it and closes
///   `closeDelay` after it leaves, or at once on a click elsewhere.
/// - The window ignores the mouse except while the pointer is inside the
///   open panel, so the menu bar beside the notch keeps working.
///
/// The pointer is read from global mouse-move events (no permission needed,
/// nothing runs while the mouse is still), the way NotchDrop does it.
@MainActor
final class NotchController {
    let model: NotchModel
    private let panel = NotchPanel()
    private var monitors: [Any] = []
    private var openTimer: DispatchWorkItem?
    private var closeTimer: DispatchWorkItem?
    private var lastPoint: Vec2?
    private var lastTime: TimeInterval = 0
    private var speed = 0.0

    static let openDelay = 0.25
    static let closeDelay = 0.35
    /// Faster than this (points per second) is a pointer passing by.
    static let flyBySpeed = 2600.0
    /// Room around the open panel for the spring's overshoot and the shadow.
    static let margin: CGFloat = 40

    /// Called whenever the phase changes (demos log it).
    var onPhaseChange: ((NotchPhase) -> Void)?
    /// The notch opened (the app may let the pet out).
    var onOpen: (() -> Void)?
    /// The timer did something (the app sends the pet home or out).
    var onTimer: (([PomodoroEvent]) -> Void)?
    /// `--notch-demo`: a scripted pointer instead of the real one.
    var pointerOverride: Vec2? { didSet { if let p = pointerOverride { pointerMoved(to: p, buttonDown: false) } } }

    init() {
        model = NotchModel(layout: NotchController.currentLayout()
            ?? NotchLayout(screen: Rect(x: 0, y: 0, width: 1440, height: 900),
                           notch: Rect(x: 625, y: 876, width: 190, height: 24), isHardware: false, menuBarHeight: 24))
        let host = NSHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        model.onTimerEvents = { [weak self] events in self?.timerEvents(events) }
        if !CommandLine.arguments.contains(where: { $0.hasSuffix("-demo") || $0 == "--notch-gallery" || $0 == "--selftest" }) {
            model.restore()
        }
    }

    /// Something happened on the timer: the room's mood follows it (quiet
    /// during focus), and the clocks start or stop.
    private func timerEvents(_ events: [PomodoroEvent]) {
        let t = model.timer
        model.room.mood = t.phase == .focus && t.isRunning ? .quiet : .awake
        model.room.lamp = NotchStyle.lampColour(t.phase)
        updateClocks()
        for e in events {
            if case .finished(let p) = e { phaseFinished(p) }
        }
        if model.phase == .rest || model.phase == .compact, model.phase != model.restingPhase { set(model.restingPhase) }
        onTimer?(events)
    }

    // MARK: Setup

    static func currentLayout() -> NotchLayout? {
        let layouts = NSScreen.screens.map { s in
            NotchLayout.make(frame: Rect(s.frame), visible: Rect(s.visibleFrame), safeTop: Double(s.safeAreaInsets.top),
                             leftAux: s.auxiliaryTopLeftArea.map { Rect($0) }, rightAux: s.auxiliaryTopRightArea.map { Rect($0) })
        }
        return NotchPlacement.choose(layouts)
    }

    func start() {
        relayout()
        panel.orderFrontRegardless()
        // A timer restored from the last run: show it, and catch up on
        // anything that ended while the app was closed.
        if !model.timer.isIdle {
            model.tick()
            set(model.restingPhase)
            updateClocks()
        }
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clicked() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.clicked() }
            return e
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        set(.rest)
        panel.orderOut(nil)
    }

    /// Displays changed: find the notch again and move the window there.
    func relayout() {
        if let l = Self.currentLayout() { model.layout = l }
        let open = NotchModel.openSize
        let w = open.width + 2 * Self.margin, h = max(open.height, NotchModel.settingsHeight) + Self.margin
        let l = model.layout
        let frame = NSRect(x: l.notch.center.x - Double(w) / 2, y: l.screen.maxY - Double(h), width: Double(w), height: Double(h))
        panel.setFrame(frame, display: true)
    }

    // MARK: Pointer

    private func pointerMoved() {
        guard pointerOverride == nil else { return }
        pointerMoved(to: Vec2(NSEvent.mouseLocation), buttonDown: NSEvent.pressedMouseButtons != 0)
    }

    private func pointerMoved(to p: Vec2, buttonDown: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPoint, now > lastTime {
            let instant = p.distance(to: last) / max(now - lastTime, 1.0 / 240)
            speed = now - lastTime > 0.15 ? instant : 0.5 * speed + 0.5 * instant
        }
        lastPoint = p
        lastTime = now
        let hot = model.layout.hotZone.contains(p)

        // A file carried to the notch: open straight away to take it.
        if model.phase != .open, buttonDown, hot, isContentDrag() {
            set(.open)
            return
        }

        switch model.phase {
        case .rest, .compact, .banner:
            guard hot, !buttonDown, speed < Self.flyBySpeed, openTimer == nil else {
                if !hot { cancel(&openTimer) }
                return
            }
            // A full-screen app (a video, a game) on that display: leave it be.
            if !ignoresFullScreen, Self.fullScreenApp(on: model.layout.screen) { return }
            // At rest it peeks first; showing the timer it just opens after the pause.
            if model.phase == .rest { set(.peek) }
            if model.phase == .banner { cancel(&bannerTimer) }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            schedule(&openTimer, after: Self.openDelay) { [weak self] in
                guard let self, [.peek, .compact, .banner].contains(self.model.phase) else { return }
                self.openTimer = nil
                let still = self.model.layout.hotZone.contains(self.pointer)
                if still { self.set(.open) } else { self.set(self.model.restingPhase) }
            }
        case .peek:
            if !hot { cancel(&openTimer); set(model.restingPhase) }
        case .open:
            let shape = model.shapeRect(.open)
            panel.ignoresMouseEvents = !shape.contains(p)
            if shape.contains(p) { pinnedOpen = false }
            if shape.insetBy(-10).contains(p) || hot || pinnedOpen {
                cancel(&closeTimer)
            } else if closeTimer == nil {
                schedule(&closeTimer, after: Self.closeDelay) { [weak self] in
                    guard let self else { return }
                    self.set(self.model.restingPhase)
                }
            }
        }
    }

    private var pointer: Vec2 { pointerOverride ?? Vec2(NSEvent.mouseLocation) }

    private func clicked() {
        let p = pointer
        switch model.phase {
        case .rest, .peek, .compact, .banner:
            if model.layout.hotZone.contains(p) { set(.open) }
        case .open:
            if !model.shapeRect(.open).contains(p) { set(model.restingPhase) }
        }
    }

    /// The app says whether a file (or anything the tray takes) is being
    /// dragged: then the notch opens at once under it, to take the drop.
    var isContentDrag: () -> Bool = { false }

    private var dragTimer: Timer?

    /// A drag of something the tray takes started or ended: while it lasts,
    /// the pointer is followed on a timer too (mouse events can be sparse
    /// during a drag session), and the notch closes again if it isn't dropped.
    func contentDragChanged(_ dragging: Bool) {
        dragTimer?.invalidate()
        dragTimer = nil
        if dragging {
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
            RunLoop.main.add(t, forMode: .common)
            dragTimer = t
        } else {
            model.dropTargeted = false
            if model.phase == .open, !model.shapeRect(.open).contains(pointer) { set(model.restingPhase) }
        }
    }

    /// Opened from the menu: stays open until the pointer has been in it (or
    /// a click elsewhere), since the pointer starts far away, in the menu bar.
    private var pinnedOpen = false

    /// The menu's "Settings…": opens the notch on its settings.
    func openSettings() {
        model.showsSettings = true
        pinnedOpen = true
        set(.open)
    }

    /// `--notch-demo` plays even over a full-screen app.
    var ignoresFullScreen = false

    /// True when another app's window covers the whole display (a full-screen
    /// app, or a full-screen video in a browser). Read from the window list
    /// only when the pointer reaches the notch, so it costs nothing otherwise.
    static func fullScreenApp(on screen: Rect) -> Bool {
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let q = CGRect(dictionaryRepresentation: b) else { continue }
            let r = Rect(DesktopGeometry.appKitRect(fromQuartz: q))
            if abs(r.minX - screen.minX) < 1, abs(r.maxY - screen.maxY) < 1,
               abs(r.width - screen.width) < 1, abs(r.height - screen.height) < 1 { return true }
        }
        return false
    }

    /// Demo: a click at the current (scripted) pointer.
    func demoClick() { clicked() }

    // MARK: Phase

    func set(_ phase: NotchPhase) {
        cancel(&openTimer)
        cancel(&closeTimer)
        guard model.phase != phase else { return }
        if phase == .peek { model.peekCount += 1 }
        if phase != .open { model.showsSettings = false }
        model.phase = phase
        updateClocks()
        panel.ignoresMouseEvents = !(phase == .open && model.shapeRect(.open).contains(pointer))
        onPhaseChange?(phase)
        if phase == .open { onOpen?() }
    }

    // MARK: End of a phase

    private var bannerTimer: DispatchWorkItem?

    /// A phase ended: a soft sound, and the notch pops down with the news
    /// for a few seconds (unless it is open already).
    private func phaseFinished(_ p: PomodoroPhase) {
        let t = model.timer
        if t.settings.sound { NSSound(named: p == .focus ? "Glass" : "Pop")?.play() }
        guard model.phase != .open else { return }
        if p == .focus {
            let next = t.phase
            model.bannerTitle = String(localized: "Pomodoro done · \(NotchStyle.inlineName(next)), \(NotchStyle.minutes(t.settings.duration(of: next)))", comment: "Banner when a focus phase ends: what comes next, e.g. “short break, 5 min”")
        } else {
            model.bannerTitle = String(localized: "Break’s over · back to work", comment: "Banner when a break ends")
        }
        model.bannerPhase = p
        set(.banner)
        schedule(&bannerTimer, after: 3.6) { [weak self] in
            guard let self, self.model.phase == .banner else { return }
            self.set(self.model.restingPhase)
        }
    }

    // MARK: Clocks

    private var tickTimer: Timer?
    private var roomTimer: Timer?

    /// The timer ticks once a second while it runs (or the panel shows it);
    /// the room is animated only while the panel is open.
    func updateClocks() {
        let ticking = !model.timer.isIdle || model.phase == .open
        if ticking, tickTimer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickNow() }
            }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)
            tickTimer = t
        } else if !ticking {
            tickTimer?.invalidate()
            tickTimer = nil
        }
        let animating = model.phase == .open
        if animating, roomTimer == nil {
            model.room.step(dt: 0)
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.room.step(dt: 1.0 / 30) }
            }
            RunLoop.main.add(t, forMode: .common)
            roomTimer = t
        } else if !animating {
            roomTimer?.invalidate()
            roomTimer = nil
        }
    }

    private func tickNow() {
        withAnimation(.snappy) { model.tick() }
        // The timer stopped or started while closed: show or hide the compact notch.
        if model.phase == .rest || model.phase == .compact, model.phase != model.restingPhase {
            set(model.restingPhase)
        }
        updateClocks()
    }

    private func schedule(_ slot: inout DispatchWorkItem?, after seconds: Double, _ work: @escaping @MainActor () -> Void) {
        slot?.cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        slot = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func cancel(_ slot: inout DispatchWorkItem?) {
        slot?.cancel()
        slot = nil
    }
}
