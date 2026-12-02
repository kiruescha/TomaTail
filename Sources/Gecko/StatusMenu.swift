import AppKit
import GeckoCore
import GeckoRender

/// Menu bar item.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var settings: AppSettings
    var onChange: ((AppSettings) -> Void)?
    var isPaused = false
    var onPauseToggle: ((Bool) -> Void)?
    var onRequestAccessibility: (() -> Void)?
    var onRequestScreenAccess: (() -> Void)?
    var hasScreenAccess: () -> Bool = { false }
    var onTakeClipboard: (() -> Void)?
    var onEmptyTray: (() -> Void)?
    var trayCount: () -> Int = { 0 }
    /// Pomodoro: "Start Focus" / "Pause" / "Resume", and whether it runs.
    var timerPlayTitle: () -> String = { "Start Focus" }
    var timerIsIdle: () -> Bool = { true }
    var onTimerPlayPause: (() -> Void)?
    var onTimerStop: (() -> Void)?
    /// The pet's home in the notch.
    var petIsHome: () -> Bool = { false }
    var onHomeToggle: (() -> Void)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        item.button?.image = Self.makeIcon()
        item.button?.toolTip = "Gecko"
        menu.delegate = self
        item.menu = menu
    }

    // Rebuilt each time it opens so checkmarks and titles are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let name = settings.pet.displayName
        menu.addItem(action(settings.isVisible ? "Hide \(name)" : "Show \(name)", #selector(toggleVisible), key: "g"))
        let pause = action(isPaused ? "Resume Moving" : "Pause Moving", #selector(togglePause))
        pause.isEnabled = settings.isVisible
        menu.addItem(pause)
        let follow = action("Follow Cursor", #selector(toggleFollowCursor))
        follow.state = settings.followsCursor ? .on : .off
        menu.addItem(follow)
        let windows = action("Interact with Windows", #selector(toggleWindows))
        windows.state = settings.interactsWithWindows ? .on : .off
        menu.addItem(windows)
        if settings.interactsWithWindows {
            if AccessibilityWatcher.isTrusted {
                let live = NSMenuItem(title: "Live Window Tracking: On", action: nil, keyEquivalent: "")
                live.isEnabled = false
                menu.addItem(live)
            } else {
                menu.addItem(action("Enable Live Window Tracking…", #selector(requestAccessibility)))
            }
        }
        if settings.pet == .chameleon {
            if hasScreenAccess() {
                let exact = NSMenuItem(title: "Exact Colour Matching: On", action: nil, keyEquivalent: "")
                exact.isEnabled = false
                menu.addItem(exact)
            } else {
                menu.addItem(action("Enable Exact Colour Matching…", #selector(requestScreenAccess)))
            }
        }
        menu.addItem(.separator())
        menu.addItem(action(timerPlayTitle(), #selector(timerPlayPause), key: "p"))
        let stop = action("Stop Timer", #selector(timerStop))
        stop.isEnabled = !timerIsIdle()
        menu.addItem(stop)
        let home = action(petIsHome() ? "Call \(name) Out" : "Send \(name) Home", #selector(homeToggle))
        home.isEnabled = settings.isVisible
        menu.addItem(home)
        menu.addItem(.separator())
        let take = action("Put Clipboard on \(name)", #selector(takeClipboard))
        take.isEnabled = settings.isVisible
        menu.addItem(take)
        let n = trayCount()
        let empty = action(n == 0 ? "Tray Is Empty" : "Empty Tray (\(n) \(n == 1 ? "item" : "items"))", #selector(emptyTray))
        empty.isEnabled = n > 0
        menu.addItem(empty)
        menu.addItem(.separator())
        menu.addItem(submenu("Pet", PetKind.available.map { ($0.displayName, $0 == settings.pet, $0.rawValue) },
                             #selector(pickPet(_:))))
        menu.addItem(submenu("Size", AppSettings.Size.allCases.map { ($0.title, $0 == settings.size, $0.rawValue) },
                             #selector(pickSize(_:))))
        menu.addItem(submenu("Animation Speed", AppSettings.Speed.allCases.map { ($0.title, $0 == settings.speed, $0.rawValue) },
                             #selector(pickSpeed(_:))))
        menu.addItem(.separator())
        menu.addItem(action("Quit Gecko", #selector(quit), key: "q"))
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ title: String, _ options: [(String, Bool, String)], _ sel: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (t, on, id) in options {
            let i = action(t, sel)
            i.state = on ? .on : .off
            i.representedObject = id
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    @objc private func toggleVisible() { settings.isVisible.toggle(); onChange?(settings) }
    @objc private func requestAccessibility() { onRequestAccessibility?() }
    @objc private func requestScreenAccess() { onRequestScreenAccess?() }
    @objc private func toggleWindows() { settings.interactsWithWindows.toggle(); onChange?(settings) }
    @objc private func toggleFollowCursor() { settings.followsCursor.toggle(); onChange?(settings) }
    @objc private func togglePause() { isPaused.toggle(); onPauseToggle?(isPaused) }
    @objc private func timerPlayPause() { onTimerPlayPause?() }
    @objc private func timerStop() { onTimerStop?() }
    @objc private func homeToggle() { onHomeToggle?() }

    @objc private func takeClipboard() { onTakeClipboard?() }
    @objc private func emptyTray() { onEmptyTray?() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func pickSize(_ sender: NSMenuItem) {
        guard let s = (sender.representedObject as? String).flatMap(AppSettings.Size.init(rawValue:)) else { return }
        settings.size = s; onChange?(settings)
    }

    @objc private func pickPet(_ sender: NSMenuItem) {
        guard let p = (sender.representedObject as? String).flatMap(PetKind.init(rawValue:)), p != settings.pet else { return }
        settings.pet = p; onChange?(settings)
    }

    @objc private func pickSpeed(_ sender: NSMenuItem) {
        guard let s = (sender.representedObject as? String).flatMap(AppSettings.Speed.init(rawValue:)) else { return }
        settings.speed = s; onChange?(settings)
    }

    /// Menu bar icon drawn from the gecko itself (a template image, so macOS
    /// tints it for light/dark menu bars).
    static func makeIcon() -> NSImage {
        let sim = GeckoSimulation(settings: .init(length: 100), world: World(areas: [Rect(x: -200, y: -200, width: 400, height: 400)]),
                                  start: Vec2(0, 50), heading: .pi / 2)
        let pose = sim.pose()
        let b = pose.bounds
        let side = max(b.width, b.height)
        let area = Rect(x: b.center.x - side / 2, y: b.center.y - side / 2, width: side, height: side)
        let px = 36.0  // 18 pt @2x
        let image = ImageExport.render(area: area, scale: px / side, background: nil) { canvas in
            GeckoPainter().paint(pose, on: canvas, style: .silhouette(RGBA(0, 0, 0)))
        }
        let ns = image.map { NSImage(cgImage: $0, size: NSSize(width: 18, height: 18)) } ?? NSImage()
        ns.isTemplate = true
        return ns
    }
}
