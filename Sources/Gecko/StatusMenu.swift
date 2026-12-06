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
    var onOpenSettings: (() -> Void)?
    /// Sparkle: "Check for Updates…" (hidden when updates are off, e.g. `swift run`).
    var updatesEnabled: () -> Bool = { false }
    var canCheckForUpdates: () -> Bool = { false }
    var onCheckForUpdates: (() -> Void)?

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

    // Rebuilt each time it opens so the titles are current. Only quick
    // actions here: every setting lives in the notch ("Settings…").
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let pet = settings.pet
        menu.addItem(action(settings.isVisible ? PetText.hide(pet) : PetText.show(pet), #selector(toggleVisible), key: "g"))
        let pause = action(isPaused ? String(localized: "Walk Again", comment: "Menu item: the paused pet moves again")
                                    : String(localized: "Hold Still", comment: "Menu item: pause the pet where it is"), #selector(togglePause))
        pause.isEnabled = settings.isVisible
        menu.addItem(pause)
        let home = action(petIsHome() ? String(localized: "Let Out of the Notch", comment: "Menu item") : String(localized: "Call Home", comment: "Menu item: the pet walks back to its home in the notch"), #selector(homeToggle))
        home.isEnabled = settings.isVisible
        menu.addItem(home)
        menu.addItem(.separator())
        menu.addItem(action(timerPlayTitle(), #selector(timerPlayPause), key: "p"))
        let stop = action(String(localized: "Stop Timer", comment: "Menu item"), #selector(timerStop))
        stop.isEnabled = !timerIsIdle()
        menu.addItem(stop)
        menu.addItem(.separator())
        let painted = PaintedPets.looks(for: pet)
        if !painted.isEmpty {
            let current = settings.look(for: pet)
            // A look id that no longer exists shows as the first painting (that's what the pet wears).
            let shown = current == PaintedPets.drawn || painted.contains { $0.id == current } ? current : painted[0].id
            let looks = painted.map { ($0.name, shown == $0.id, $0.id) }
                + [(String(localized: "Drawn", comment: "Menu item: the pet drawn in code, not a painted character"),
                    shown == PaintedPets.drawn, PaintedPets.drawn)]
            menu.addItem(submenu(String(localized: "Look", comment: "Menu: which painted character the pet is"), looks, #selector(pickLook)))
            menu.addItem(.separator())
        }
        let take = action(PetText.putClipboard(pet), #selector(takeClipboard))
        take.isEnabled = settings.isVisible
        menu.addItem(take)
        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Settings…", comment: "Menu item"), #selector(openSettings), key: ","))
        if updatesEnabled() {
            let check = action(String(localized: "Check for Updates…", comment: "Menu item: look for a newer Tomatail version"), #selector(checkForUpdates))
            check.isEnabled = canCheckForUpdates()
            menu.addItem(check)
        }
        menu.addItem(action(String(localized: "Quit", comment: "Menu item"), #selector(quit), key: "q"))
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
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func checkForUpdates() { onCheckForUpdates?() }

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

    @objc private func pickLook(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != settings.look(for: settings.pet) else { return }
        settings.setLook(id, for: settings.pet); onChange?(settings)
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
