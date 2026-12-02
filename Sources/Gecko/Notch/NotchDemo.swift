import AppKit
import GeckoCore
import UniformTypeIdentifiers
import GeckoRender

/// A pretend mouse pointer for screen recordings: an arrow (optionally
/// carrying a file icon) in its own little window above everything. The real
/// pointer is never moved.
@MainActor
final class DemoPointer {
    private let window: NSWindow
    private let imageView = NSImageView()
    private let arrow = NSCursor.arrow
    private var carrying: NSImage?

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        imageView.imageScaling = .scaleNone
        imageView.frame = NSRect(x: 0, y: 0, width: 80, height: 80)
        window.contentView = imageView
        redraw()
    }

    /// Shows a file icon under the arrow, as during a drag (nil: none).
    func carry(_ icon: NSImage?) {
        carrying = icon
        redraw()
    }

    func move(to p: Vec2) {
        // The arrow's hot spot sits at the top-left of its image.
        let hot = arrow.hotSpot
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: p.x - hot.x, y: p.y - (size.height - hot.y)))
        window.orderFrontRegardless()
    }

    func hide() { window.orderOut(nil) }

    private func redraw() {
        let size = NSSize(width: 80, height: 80)
        let img = NSImage(size: size, flipped: true) { [arrow, carrying] _ in
            if let icon = carrying {
                icon.draw(in: NSRect(x: 8, y: 10, width: 48, height: 48), from: .zero, operation: .sourceOver, fraction: 0.85)
            }
            arrow.image.draw(in: NSRect(origin: .zero, size: arrow.image.size))
            return true
        }
        imageView.image = img
    }
}

/// `Gecko --notch-demo`: plays the notch through on its own for a screen
/// recording: hover, peek, open, move about inside, leave (it closes), a
/// pointer flying past (nothing happens), a short hover that changes its
/// mind, and a click to open and a click elsewhere to close.
@MainActor
final class NotchDemo {
    static var requested: Bool { CommandLine.arguments.contains("--notch-demo") }

    private let notch: NotchController
    private let pointer = DemoPointer()
    private var time = 0.0
    private var path: [(t: Double, p: Vec2)] = []
    private var clicks: [Double] = []
    private var clicked = 0

    private let backdrop: DemoBackdrop

    init(notch: NotchController) {
        self.notch = notch
        notch.ignoresFullScreen = true
        let start = ProcessInfo.processInfo.systemUptime
        notch.onPhaseChange = { phase in
            print(String(format: "notch %.2f s: %@", ProcessInfo.processInfo.systemUptime - start, "\(phase)"))
        }
        let l = notch.model.layout
        backdrop = DemoBackdrop(area: Rect(x: l.notch.center.x - 520, y: l.screen.maxY - 420, width: 1040, height: 420),
                                screen: l.screen)
        let door = l.door
        let open = notch.model.shapeRect(.open)
        let away = Vec2(door.x + 360, door.y - 330)
        // (time, where the pointer is); moves are eased between keys.
        path = [
            (0, away), (1.0, away), (1.9, door + Vec2(14, 18)),        // hover: peek, then open
            (3.2, door + Vec2(14, 18)), (3.9, Vec2(open.minX + 90, open.minY + 80)),
            (5.0, Vec2(open.minX + 90, open.minY + 80)), (5.6, Vec2(open.minX + 300, open.minY + 70)),
            (6.6, Vec2(open.minX + 300, open.minY + 70)), (7.2, away),  // leave: it closes
            (8.6, away), (8.7, Vec2(l.notch.minX - 400, l.screen.maxY - 8)),
            (8.86, Vec2(l.notch.maxX + 400, l.screen.maxY - 8)),         // flies past the top: nothing
            (9.8, Vec2(l.notch.maxX + 400, l.screen.maxY - 8)), (10.4, away),
            (11.4, away), (12.1, door + Vec2(-20, 0)),  // a brief touch: peek only
            (12.3, door + Vec2(-60, -60)), (12.9, away), (14.0, away), (14.8, door + Vec2(20, 16)),  // click: opens at once
            (16.2, door + Vec2(20, 16)), (16.6, Vec2(open.maxX - 40, open.minY + 30)),
            (16.9, Vec2(open.maxX + 160, open.minY - 120)),  // a click out here closes it straight away
            (19, Vec2(open.maxX + 160, open.minY - 120)),
        ]
        clicks = [14.68, 16.95]
    }

    func frame(dt: Double) {
        time += dt
        let p = position(at: time)
        pointer.move(to: p)
        notch.pointerOverride = p
        if ProcessInfo.processInfo.environment["NOTCH_DEMO_TRACE"] != nil, (11.9...12.7).contains(time) || (14.6...15.3).contains(time) {
            print(String(format: "demo t=%.2f p=(%.0f, %.0f) hot=%d phase=%@", time, p.x, p.y,
                         notch.model.layout.hotZone.contains(p) ? 1 : 0, "\(notch.model.phase)"))
        }
        while clicked < clicks.count, time >= clicks[clicked] {
            clicked += 1
            notch.demoClick()
        }
        if time > 19.5 { pointer.hide(); backdrop.hide() }
    }

    private func position(at t: Double) -> Vec2 {
        guard let next = path.firstIndex(where: { $0.t > t }) else { return path.last!.p }
        guard next > 0 else { return path[0].p }
        let a = path[next - 1], b = path[next]
        let u = GMath.easeInOut(GMath.clamp((t - a.t) / (b.t - a.t), 0, 1))
        return Vec2.lerp(a.p, b.p, u)
    }
}

/// `Gecko --drag-demo`: the pet is walking (then running) when a file is
/// picked up somewhere on screen and carried around it: it eases to a stop,
/// follows the file with its head and turns to face it, then goes back to
/// its business once the drag ends.
@MainActor
final class DragDemo {
    static var requested: Bool { CommandLine.arguments.contains("--drag-demo") }

    private let pointer = DemoPointer()
    private var time = 0.0
    private var done: Set<Int> = []
    private var centre = Vec2.zero
    private var backdrop: DemoBackdrop?

    func frame(dt: Double, tray: TrayController, pet: Pet) {
        time += dt
        func at(_ t: Double, _ step: Int, _ action: () -> Void) {
            if time >= t, !done.contains(step) { done.insert(step); action() }
        }
        let sim = (pet as? SimulatedPet)?.simulation
        at(0.05, 0) {
            pet.followsCursor = false
            tray.store.removeAll()
            pointer.move(to: pet.focus + Vec2(500, 300))
            // The desktop picture behind the pet (it walks on the plain desktop
            // in this demo), above any app windows.
            if let s = NSScreen.screens.first(where: { $0.frame.contains(pet.focus.cg) }) {
                backdrop = DemoBackdrop(area: Rect(s.frame), screen: Rect(s.frame), level: NSWindow.Level(rawValue: 2))
            }
        }
        at(1.2, 1) { sim?.force(.walk) }
        at(2.4, 2) { centre = pet.focus; startDrag(tray) }
        at(7.4, 3) { endDrag(tray) }
        at(10.0, 4) { sim?.force(.run) }
        at(10.5, 5) { centre = pet.focus; startDrag(tray) }
        at(15.0, 6) { endDrag(tray) }
        if tray.demoDragging {
            // The file circles slowly around where the pet was, at arm's length.
            let a = time * 0.55
            let p = centre + Vec2(cos(a) * 320, sin(a) * 190)
            tray.mouseOverride = p
            pointer.move(to: p)
        }
        if time > 18 { pointer.hide(); backdrop?.hide() }
    }

    private func startDrag(_ tray: TrayController) {
        pointer.carry(NSWorkspace.shared.icon(for: .pdf))
        tray.demoDragging = true
    }

    private func endDrag(_ tray: TrayController) {
        tray.demoDragging = false
        tray.mouseOverride = nil
        pointer.carry(nil)
    }
}

/// For recordings: the desktop picture behind the area being recorded, just
/// under the menu bar, so the video shows the notch on a calm desktop
/// whatever is open on screen.
@MainActor
final class DemoBackdrop {
    private let window: NSWindow

    init(area: Rect, screen: Rect, level: NSWindow.Level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)) {
        window = NSWindow(contentRect: area.cg, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // By default over the menu bar (in this area only), under the notch.
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSImageView(frame: NSRect(origin: .zero, size: area.cg.size))
        view.imageScaling = .scaleAxesIndependently
        if let ns = NSScreen.screens.first(where: { Rect($0.frame) == screen }),
           let url = NSWorkspace.shared.desktopImageURL(for: ns), let img = NSImage(contentsOf: url) {
            // The part of the wallpaper (scaled to fill the display) under `area`.
            let s = max(screen.width / img.size.width, screen.height / img.size.height)
            let ox = (img.size.width * s - screen.width) / 2, oy = (img.size.height * s - screen.height) / 2
            let src = NSRect(x: (area.minX - screen.minX + ox) / s, y: (area.minY - screen.minY + oy) / s,
                             width: area.width / s, height: area.height / s)
            view.image = NSImage(size: area.cg.size, flipped: false) { r in
                img.draw(in: r, from: src, operation: .copy, fraction: 1)
                return true
            }
        } else {
            window.backgroundColor = NSColor(calibratedRed: 0.2, green: 0.36, blue: 0.5, alpha: 1)
        }
        window.contentView = view
        window.orderFrontRegardless()
    }

    func hide() { window.orderOut(nil) }
}

/// `Gecko --panel-demo`: opens the notch and uses the panel for a recording:
/// the pets' room comes alive, Start is pressed (the ring and digits run),
/// a pet is sent out from the room, the settings open and close, and the
/// pointer leaves (the notch closes to the compact timer).
@MainActor
final class PanelDemo {
    static var requested: Bool { CommandLine.arguments.contains("--panel-demo") }

    private let notch: NotchController
    private let pointer = DemoPointer()
    private let backdrop: DemoBackdrop
    private var time = 0.0
    private var path: [(t: Double, p: Vec2)] = []
    private var actions: [(t: Double, run: () -> Void)] = []
    private var next = 0

    init(notch: NotchController) {
        self.notch = notch
        notch.ignoresFullScreen = true
        let m = notch.model
        let l = m.layout
        backdrop = DemoBackdrop(area: Rect(x: l.notch.center.x - 520, y: l.screen.maxY - 420, width: 1040, height: 420),
                                screen: l.screen)
        let open = m.shapeRect(.open)
        let x0 = open.minX + Double(m.radii(.open).top) + 14
        let contentTop = open.maxY - Double(m.notchSize.height)
        let mid = contentTop - (Double(NotchModel.openSize.height) - Double(m.notchSize.height) - 14) / 2
        let play = Vec2(x0 + 360 + 42 + 12 + 21, mid - 26)
        let gear = Vec2(open.maxX - Double(m.radii(.open).top) - 14 - 12, open.maxY - Double(m.notchSize.height) / 2 - 2)
        let roomBottom = mid - 70
        let chip = Vec2(x0 + 150, roomBottom + 18)
        let away = Vec2(l.door.x + 380, l.door.y - 330)
        path = [
            (0, away), (0.8, away), (1.6, l.door + Vec2(10, 16)),
            (3.6, l.door + Vec2(10, 16)), (4.3, play),
            (6.8, play), (7.5, chip),
            (9.6, chip), (10.3, gear),
            (11.0, gear), (13.6, gear), (14.4, away), (19, away),
        ]
        actions = [
            (4.55, { m.playPause(); notch.updateClocks() }),
            (10.55, { m.showsSettings = true }),
            (13.0, { m.showsSettings = false }),
        ]
    }

    func frame(dt: Double) {
        time += dt
        let p = position(at: time)
        pointer.move(to: p)
        notch.pointerOverride = p
        while next < actions.count, time >= actions[next].t {
            next += 1
            actions[next - 1].run()  // after counting it: an action may re-enter here
        }
        if time > 18.5 { pointer.hide(); backdrop.hide() }
    }

    private func position(at t: Double) -> Vec2 {
        guard let n = path.firstIndex(where: { $0.t > t }) else { return path.last!.p }
        guard n > 0 else { return path[0].p }
        let a = path[n - 1], b = path[n]
        return Vec2.lerp(a.p, b.p, GMath.easeInOut(GMath.clamp((t - a.t) / (b.t - a.t), 0, 1)))
    }
}

/// `Gecko --home-demo`: the pet's life with its home, for a recording. It
/// climbs out of the notch, a focus starts (it walks home and climbs in),
/// the notch is opened (it is in its room, and stays in: it's focus time),
/// the focus is skipped to a break (it comes out under the open panel),
/// and the pointer leaves (the notch shows the break's time).
@MainActor
final class HomeDemo {
    static var requested: Bool { CommandLine.arguments.contains("--home-demo") }

    private let notch: NotchController
    private let pointer = DemoPointer()
    private var backdrop: DemoBackdrop?
    private var time = 0.0
    private var path: [(t: Double, p: Vec2)] = []
    private var actions: [(t: Double, run: () -> Void)] = []
    private var next = 0

    init(notch: NotchController, comeOut: @escaping () -> Void) {
        self.notch = notch
        notch.ignoresFullScreen = true
        let m = notch.model
        let l = m.layout
        backdrop = DemoBackdrop(area: l.screen, screen: l.screen, level: NSWindow.Level(rawValue: 2))
        let open = m.shapeRect(.open)
        let x0 = open.minX + Double(m.radii(.open).top) + 14
        let contentTop = open.maxY - Double(m.notchSize.height)
        let mid = contentTop - (Double(NotchModel.openSize.height) - Double(m.notchSize.height) - 14) / 2
        let play = Vec2(x0 + 360 + 42 + 12 + 21, mid - 26)
        let skip = Vec2(play.x + 21 + 12 + 15, play.y)
        let away = Vec2(l.door.x + 420, l.door.y - 380)
        path = [
            (0, away), (2.6, away), (3.3, l.door + Vec2(12, 14)),      // open the notch
            (4.0, l.door + Vec2(12, 14)), (4.6, play),                  // start a focus
            (5.4, play), (6.1, away),                                   // leave: it walks home
            (13.5, away), (14.2, l.door + Vec2(-10, 14)),               // open again: it is in its room
            (16.0, l.door + Vec2(-10, 14)), (16.6, skip),               // skip to the break: it comes out
            (20.0, skip), (20.7, away), (26, away),
        ]
        actions = [
            (0.6, comeOut),
            (4.8, { m.playPause() }),
            (16.9, { m.skip() }),
        ]
    }

    func frame(dt: Double) {
        time += dt
        let p = position(at: time)
        pointer.move(to: p)
        notch.pointerOverride = p
        while next < actions.count, time >= actions[next].t {
            next += 1
            actions[next - 1].run()  // after counting it: an action may re-enter here
        }
        if time > 25.5 { pointer.hide(); backdrop?.hide() }
    }

    private func position(at t: Double) -> Vec2 {
        guard let n = path.firstIndex(where: { $0.t > t }) else { return path.last!.p }
        guard n > 0 else { return path[0].p }
        let a = path[n - 1], b = path[n]
        return Vec2.lerp(a.p, b.p, GMath.easeInOut(GMath.clamp((t - a.t) / (b.t - a.t), 0, 1)))
    }
}

/// `Gecko --reactions-demo`: the pet reacts to the timer, for a recording.
/// It is at home in a focus; in the last minute it peeks out under the
/// notch and ducks back in; then the pomodoro finishes: a sound, the notch
/// pops down with the news, and the pet comes out with a happy lap.
@MainActor
final class ReactionsDemo {
    static var requested: Bool { CommandLine.arguments.contains("--reactions-demo") }

    private let notch: NotchController
    private var backdrop: DemoBackdrop?
    private var time = 0.0
    private var actions: [(t: Double, run: () -> Void)] = []
    private var next = 0

    init(notch: NotchController) {
        self.notch = notch
        let m = notch.model
        let l = m.layout
        backdrop = DemoBackdrop(area: l.screen, screen: l.screen, level: NSWindow.Level(rawValue: 2))
        actions = [
            (0.5, {
                // A 95-minute... no: a 95-second focus, 33 s in (the last minute comes in about 2 s).
                m.timer.settings.focus = 95
                let now = Date()
                let events = m.timer.start(at: now.addingTimeInterval(-33))
                m.now = now
                m.onTimerEvents?(events)
            }),
            (11.0, {
                // Skip ahead: the same focus, 1.5 s before its end (a short
                // one this time, so the last-minute peek doesn't come again).
                _ = m.timer.stop()
                m.timer.settings.focus = 80
                let now = Date()
                _ = m.timer.start(at: now.addingTimeInterval(-78.5))
                m.now = now
                m.onTimerEvents?([])
            }),
        ]
    }

    func frame(dt: Double) {
        time += dt
        while next < actions.count, time >= actions[next].t {
            next += 1
            actions[next - 1].run()
        }
        if time > 24 { backdrop?.hide() }
    }
}
