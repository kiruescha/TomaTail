import AppKit
import GeckoCore
import GeckoRender

/// The pet as a copy tray (like Dropover or Yoink, but alive): drag files or
/// pictures onto it, it holds them as a little stack on its back, and you
/// drag them back off later.
///
/// - While anything is dragged on screen (`DragWatcher`), a ring shows
///   around the pet and its tray window takes drops. Over the ring the pet
///   holds still to be given the thing.
/// - On a drop the gecko gets the card tossed onto its back; the chameleon
///   snaps it out of the air with its tongue first.
/// - Hovering over the stack spreads it into a fan: drag one card out, or the
///   grip for all of them, double-click to open, ✕ to take one off.
///
/// The rest of the time the tray window ignores the mouse, like the pet's
/// own windows: it only catches it while a drag is on, or while the pointer
/// is right on the stack or the fan.
@MainActor
final class TrayController {
    let store: TrayStore
    private let watcher = DragWatcher()
    /// Something that can go on the tray is being dragged right now.
    var isDraggingContent: Bool { (watcher.isDragging && watcher.isTrayable) || demoDragging }
    /// The tray's contents changed (the notch's shelf follows it).
    var onItemsChange: (() -> Void)?
    /// Take an item off the tray once it has been dragged into another app
    /// (off: the tray keeps it, like a shelf).
    var removesAfterDragOut = UserDefaults.standard.bool(forKey: "trayRemovesAfterDragOut") {
        didSet { UserDefaults.standard.set(removesAfterDragOut, forKey: "trayRemovesAfterDragOut") }
    }
    /// A content drag started or ended anywhere on screen.
    var onDragChange: ((Bool) -> Void)?
    private let panel = TrayPanel()
    /// The menu's "Pause Moving" (restored after the tray paused the pet).
    var userPaused: () -> Bool = { false }

    private var isVisible = true
    private var time = 0.0
    private var hoverDrop = false
    private var pausedByTray = false
    private weak var pausedPet: AnyObject?
    // The fan.
    private var fanOpen = false
    private var fanSpot: CarrySpot?
    private var stackHover = 0.0
    private var fanAway = 0.0
    private var lastScene = TrayScene()
    private var lastFan: (world: Rect, cells: [(id: UUID, rect: Rect)], clear: Rect, grip: Rect)?
    // Things on their way onto the pet's back.
    private struct Arrival { var from: Vec2; var start: Double; var tongue: Bool }
    private var arrivals: [UUID: Arrival] = [:]
    private var lastDrop: (point: Vec2, time: Double)?
    private var landingUntil = -1.0
    private var known: Set<UUID>
    private var orderKey: [Int] = []
    private weak var pet: Pet?
    // Demo hooks (`--tray-demo`): a pretend pointer and a pretend drag.
    var mouseOverride: Vec2?
    var demoDragging = false

    init(store: TrayStore? = nil) {
        let store = store ?? TrayStore()
        self.store = store
        known = Set(store.items.map(\.id))
        store.onChange = { [weak self] in
            self?.storeChanged()
            self?.onItemsChange?()
        }
        let view = panel.trayView
        view.canAccept = { [weak self] p in self?.canAccept(Vec2(p)) ?? false }
        view.onHover = { [weak self] over in self?.hoverDrop = over }
        view.onDrop = { [weak self] pb, p in self?.drop(pb, at: Vec2(p)) ?? false }
        view.onClick = { [weak self] p, clicks in self?.click(at: Vec2(p), count: clicks) }
        view.dragItems = { [weak self] p in self?.itemsToDrag(from: Vec2(p)) ?? [] }
        view.onDragOutEnded = { [weak self] ids, op in
            // Dropped in another app: a copy went there. The tray keeps its
            // items unless "remove after dragging out" is on (⌥ flips it).
            guard let self, op != [] else { return }
            let remove = self.removesAfterDragOut != NSEvent.modifierFlags.contains(.option)
            if remove { self.store.remove(Set(ids), reason: "dragged out to another app") }
        }
        watcher.onChange = { [weak self] dragging in self?.onDragChange?(dragging) }
        watcher.start()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if !visible { panel.orderOut(nil); fanOpen = false }
    }

    /// The menu's "Put Clipboard on Pet".
    func takeClipboard() {
        lastDrop = nil
        store.add(from: .general)
    }

    // MARK: Frame

    /// Called every frame after the pet moved. Returns true while the tray is
    /// animating or interactive (the frame clock should run at full rate).
    @discardableResult
    func frame(dt: Double, pet: Pet, overlay: OverlayController, layerID: String?) -> Bool {
        self.pet = pet
        time += dt
        watcher.poll()
        guard isVisible else { pet.attend(to: nil); releasePause(); return false }

        let mouse = mouseOverride ?? Vec2(NSEvent.mouseLocation)
        let liveSpot = pet.carrySpot
        let catching = (watcher.isDragging && watcher.isTrayable) || hoverDrop || demoDragging
        if catching { fanOpen = false }
        let spot = fanOpen ? (fanSpot ?? liveSpot) : liveSpot
        arrivals = arrivals.filter { time - $0.value.start < 1.2 }

        if store.isEmpty && !catching && arrivals.isEmpty {
            fanOpen = false
            pet.attend(to: nil)
            releasePause()
            if panel.isVisible { panel.orderOut(nil) }
            return false
        }

        // Hover over the stack opens the fan; leaving it closes it again.
        let onStack = !store.isEmpty && mouse.distance(to: spot.point) < 0.85 * spot.size
        if !catching && !fanOpen {
            stackHover = onStack && !watcher.isDragging ? stackHover + dt : 0
            if stackHover > 0.35 { openFan(spot) }
        }
        if fanOpen, let fan = lastFan {
            let inside = fan.world.insetBy(-12).contains(mouse) || onStack
            fanAway = inside ? 0 : fanAway + dt
            if fanAway > 0.45 || store.isEmpty { fanOpen = false; stackHover = 0 }
        }

        // The pet holds still while it is being given something or browsed.
        // From the moment a file is picked up anywhere on screen it eases to
        // a stop and watches it come (pets that can't, are simply paused).
        // While you reach for the stack or browse the fan it stands exactly
        // where it is (head only), so the cards don't slide away from you.
        let browsing = fanOpen || mouse.distance(to: spot.point) < 1.6 * spot.size
        let watching = catching || browsing
        if pet.attend(to: watching ? mouse : nil, turning: catching && !browsing) {
            releasePause()
        } else if hoverDrop || fanOpen {
            holdStill(pet)
        } else {
            releasePause()
        }

        // Lay out everything in world (screen) coordinates.
        var world = TrayScene()
        world.border = border(for: pet)
        let stackItems = Array(store.items.suffix(3))
        for (k, item) in stackItems.enumerated() where arrivals[item.id] == nil {
            world.cards.append(card(item, k, spot))
        }
        for (id, a) in arrivals.sorted(by: { $0.value.start < $1.value.start }) {
            guard let item = store.items.first(where: { $0.id == id }) else { continue }
            let k = stackItems.firstIndex(of: item) ?? 2
            world.cards.append(arriving(item, a, card(item, k, spot), pet: pet))
        }
        if store.count > 1 {
            world.badge = ((spot.point + Vec2(0.6, 0.6) * spot.size).cg, store.count)
        }
        if catching {
            world.halo = (spot.point.cg, CGFloat(spot.dropRadius), hoverDrop)
        }

        // The window: big enough for the ring while catching (and for a moment
        // after a drop, while the card flies in), the fan when open, else the stack.
        let stackR = 1.4 * spot.size
        var frame = Rect(x: spot.point.x - stackR, y: spot.point.y - stackR, width: 2 * stackR, height: 2 * stackR)
        if catching || time < landingUntil {
            let r = max(spot.dropRadius + 10, stackR)
            frame = frame.union(Rect(x: spot.point.x - r, y: spot.point.y - r, width: 2 * r, height: 2 * r))
            if let d = lastDrop, time < landingUntil {
                let r = 1.2 * spot.size
                frame = frame.union(Rect(x: d.point.x - r, y: d.point.y - r, width: 2 * r, height: 2 * r))
            }
        }
        if fanOpen {
            let fan = layoutFan(spot, mouse: mouse)
            world.fan = fan
            frame = frame.union(Rect(fan.rect).insetBy(-24))
        }
        frame = Rect(frame.cg.integral)

        // Into the window's coordinates.
        let o = CGPoint(x: frame.minX, y: frame.minY)
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - o.x, y: p.y - o.y) }
        var scene = world
        scene.cards = world.cards.map { var c = $0; c.center = local(c.center); return c }
        scene.badge = world.badge.map { (local($0.center), $0.count) }
        scene.halo = world.halo.map { (local($0.center), $0.radius, $0.active) }
        if var fan = world.fan {
            fan.rect = fan.rect.offsetBy(dx: -o.x, dy: -o.y)
            fan.clear = fan.clear.offsetBy(dx: -o.x, dy: -o.y)
            fan.grip = fan.grip.offsetBy(dx: -o.x, dy: -o.y)
            fan.tail = local(fan.tail)
            fan.cells = fan.cells.map { var c = $0; c.rect = c.rect.offsetBy(dx: -o.x, dy: -o.y); return c }
            scene.fan = fan
        }

        if panel.frame != frame.cg { panel.setFrame(frame.cg, display: false) }
        panel.trayView.scene = scene
        lastScene = world
        // Only catch the mouse where it is wanted.
        panel.ignoresMouseEvents = !(catching || fanOpen && frame.contains(mouse) || onStack)
        order(over: overlay, layerID: layerID, spot: spot)
        return catching || fanOpen || !arrivals.isEmpty
    }

    // MARK: Pausing the pet

    private func holdStill(_ pet: Pet) {
        guard !pausedByTray else { return }
        pausedByTray = true
        pausedPet = pet
        pet.isPaused = true
    }

    private func releasePause() {
        guard pausedByTray else { return }
        pausedByTray = false
        (pausedPet as? Pet)?.isPaused = userPaused()
        pausedPet = nil
    }

    // MARK: Cards

    /// A stable small random number per item, for the messy stack.
    private static func jitter(_ id: UUID, _ salt: Int) -> Double {
        var h = UInt64(truncatingIfNeeded: salt &* 0x9E37_79B9)
        withUnsafeBytes(of: id.uuid) { for b in $0 { h = (h ^ UInt64(b)) &* 0x100_0000_01B3 } }
        return Double(h % 10_000) / 5_000 - 1
    }

    private func card(_ item: TrayItem, _ k: Int, _ spot: CarrySpot) -> TrayScene.Card {
        // Upright along the body (the top of the card toward the head), a bit
        // askew, each card a little further back on the pile.
        let along = Vec2.fromAngle(spot.angle), side = along.perpendicular
        let s = spot.size
        let offset = side * (Self.jitter(item.id, 1) * 0.08 * s) - along * (Double(k) * 0.07 * s)
        let angle = spot.angle - .pi / 2 + Self.jitter(item.id, 2) * 0.2
        return TrayScene.Card(id: item.id, image: thumbnail(item), center: (spot.point + offset).cg,
                              angle: CGFloat(angle), side: CGFloat(s))
    }

    private func thumbnail(_ item: TrayItem) -> NSImage {
        store.thumbnail(for: item) { [weak self] in self?.panel.trayView.needsDisplay = true }
    }

    /// A card on its way from where it was dropped onto the pet's back.
    private func arriving(_ item: TrayItem, _ a: Arrival, _ rest: TrayScene.Card, pet: Pet) -> TrayScene.Card {
        var c = rest
        let age = time - a.start
        let to = Vec2(rest.center)
        let big = rest.side * 1.5
        if a.tongue, let chameleon = pet as? ChameleonPet {
            // Snapped out of the air: stuck to the tongue tip, reeled in to
            // the mouth, then flicked onto the back.
            let head = chameleon.head
            let look = chameleon.look
            switch age {
            case ..<0.1:
                c.center = a.from.cg
                c.side = big
            case ..<0.62:
                let tip = look.tongueTip ?? a.from
                c.center = Vec2.lerp(head, tip, look.tongueOut).cg
                c.side = big * CGFloat(0.55 + 0.45 * look.tongueOut)
            default:
                let u = GMath.easeInOut(GMath.clamp((age - 0.62) / 0.3, 0, 1))
                c.center = (Vec2.lerp(head, to, u) + Vec2(0, sin(.pi * u) * 0.25 * Double(rest.side))).cg
                c.side = big * 0.55 + (rest.side - big * 0.55) * CGFloat(u)
            }
            c.angle = rest.angle * CGFloat(GMath.clamp((age - 0.62) / 0.3, 0, 1))
            if age > 0.95 { arrivals[item.id] = nil }
            return c
        }
        // Tossed onto its back in a little arc, with a bounce on landing.
        let u = GMath.clamp(age / 0.42, 0, 1)
        let e = GMath.easeInOut(u)
        let arc = sin(.pi * u) * 0.5 * Double(rest.side)
        c.center = (Vec2.lerp(a.from, to, e) + Vec2(0, arc)).cg
        let land = GMath.clamp((age - 0.42) / 0.2, 0, 1)
        let bounce = 1 + 0.12 * sin(.pi * land)
        c.side = (big + (rest.side - big) * CGFloat(e)) * CGFloat(u < 1 ? 1 : bounce)
        c.angle = rest.angle * CGFloat(e) + CGFloat((1 - e) * Self.jitter(item.id, 3) * 0.5)
        if age > 0.64 { arrivals[item.id] = nil }
        return c
    }

    private func border(for pet: Pet) -> NSColor {
        guard let chameleon = pet as? ChameleonPet else { return .white }
        // The chameleon's cards take on its own light colour, nearly white.
        let l = chameleon.look.palette.light
        let mix = 0.35
        return NSColor(srgbRed: CGFloat(1 - mix + mix * l.r), green: CGFloat(1 - mix + mix * l.g),
                       blue: CGFloat(1 - mix + mix * l.b), alpha: 1)
    }

    // MARK: The fan

    private func openFan(_ spot: CarrySpot) {
        fanOpen = true
        fanSpot = spot
        fanAway = 0
    }

    private func layoutFan(_ spot: CarrySpot, mouse: Vec2) -> TrayScene.Fan {
        let items = Array(store.items.reversed())  // newest first
        let cols = min(items.count, 5), rows = (items.count + 4) / 5
        let cw = 78.0, ch = 88.0, pad = 10.0, header = 28.0
        let w = 2 * pad + Double(cols) * cw
        let h = pad + header + Double(rows) * ch + pad
        let screen = NSScreen.screens.first { $0.frame.contains(spot.point.cg) } ?? NSScreen.main
        let area = screen.map { Rect($0.visibleFrame) } ?? Rect(x: -1e5, y: -1e5, width: 2e5, height: 2e5)
        var x = spot.point.x - w / 2
        var y = spot.point.y + 0.9 * spot.size
        if y + h > area.maxY - 4 { y = spot.point.y - 0.9 * spot.size - h }  // no room above: below
        x = GMath.clamp(x, area.minX + 4, max(area.minX + 4, area.maxX - 4 - w))
        y = GMath.clamp(y, area.minY + 4, max(area.minY + 4, area.maxY - 4 - h))
        let rect = Rect(x: x, y: y, width: w, height: h)
        let top = rect.maxY - pad
        let grip = Rect(x: rect.minX + pad, y: top - header + 6, width: 20, height: 18)
        let clear = Rect(x: rect.maxX - pad - 48, y: top - header + 5, width: 48, height: 20)
        var cells: [TrayScene.Cell] = []
        var hit: [(id: UUID, rect: Rect)] = []
        for (i, item) in items.enumerated() {
            let r = Rect(x: rect.minX + pad + Double(i % 5) * cw, y: top - header - Double(i / 5 + 1) * ch,
                         width: cw, height: ch).insetBy(2)
            cells.append(TrayScene.Cell(id: item.id, image: thumbnail(item), title: item.name, rect: r.cg,
                                        hovered: r.contains(mouse)))
            hit.append((item.id, r))
        }
        lastFan = (rect, hit, clear, grip)
        let n = items.count
        return TrayScene.Fan(rect: rect.cg, title: String(localized: "\(n) items", comment: "Header of the tray fan; has plural forms"), cells: cells, clear: clear.cg,
                             clearHovered: clear.contains(mouse), grip: grip.cg, tail: spot.point.cg)
    }

    // MARK: Mouse

    private func click(at p: Vec2, count: Int) {
        if fanOpen, let fan = lastFan {
            if fan.clear.insetBy(-3).contains(p) {
                store.removeAll(reason: "Clear in the fan")
                fanOpen = false
                return
            }
            for cell in fan.cells where cell.rect.contains(p) {
                if Rect(TrayView.removeButton(of: cell.rect.cg)).insetBy(-3).contains(p) {
                    store.remove([cell.id], reason: "cross on a card in the fan")
                } else if count >= 2, let item = store.items.first(where: { $0.id == cell.id }) {
                    store.open(item)
                }
                return
            }
            return
        }
        // A click on the stack opens the fan right away.
        if let pet, p.distance(to: pet.carrySpot.point) < 0.85 * pet.carrySpot.size { openFan(pet.carrySpot) }
    }

    private func itemsToDrag(from p: Vec2) -> [(writer: NSPasteboardWriting, image: NSImage, id: UUID)] {
        var chosen = store.items
        if fanOpen, let fan = lastFan {
            if let cell = fan.cells.first(where: { $0.rect.contains(p) }) {
                chosen = store.items.filter { $0.id == cell.id }
            } else if !fan.grip.insetBy(-4).contains(p), fan.world.contains(p) {
                return []
            }
        }
        return chosen.reversed().compactMap { item in
            store.pasteboardWriter(for: item).map { ($0, thumbnail(item), item.id) }
        }
    }

    // MARK: Drops

    private func canAccept(_ p: Vec2) -> Bool {
        guard let pet else { return false }
        return p.distance(to: pet.carrySpot.point) <= pet.carrySpot.dropRadius
    }

    private func drop(_ pb: NSPasteboard, at p: Vec2) -> Bool {
        hoverDrop = false
        lastDrop = (p, time)
        landingUntil = time + 1.2
        releasePause()
        let added = store.add(from: pb)
        watcher.end()
        return added > 0
    }

    /// Demo: the pointer hovers over the pet with a drag (`over`), as a real drag would.
    func demoHover(_ over: Bool) { hoverDrop = over }

    /// Demo: drops `urls` at `p` as if they had been dragged there.
    func demoDrop(_ urls: [URL], at p: Vec2) {
        let pb = NSPasteboard(name: NSPasteboard.Name("tomatail.tray-demo"))
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        demoDragging = false
        _ = drop(pb, at: p)
    }

    private func storeChanged() {
        let ids = store.items.map(\.id)
        let new = ids.filter { !known.contains($0) }
        known = Set(ids)
        guard !new.isEmpty, let pet else { panel.trayView.needsDisplay = true; return }
        let spot = pet.carrySpot
        // From the drop (promised files arrive a moment later), else (the
        // clipboard) they drop in from above.
        let recent = lastDrop.flatMap { time - $0.time < 4 ? $0.point : nil }
        let from = recent ?? spot.point + Vec2(0, 2.2 * spot.size)
        let chameleon = pet as? ChameleonPet
        if let chameleon, recent != nil { chameleon.shootTongue(at: from) }
        landingUntil = time + 1.2
        if recent == nil { lastDrop = (from, time) }
        for (i, id) in new.enumerated() {
            arrivals[id] = Arrival(from: from, start: time + 0.06 * Double(i), tongue: chameleon != nil && recent != nil)
        }
    }

    // MARK: Window stack

    /// Keeps the tray directly above the pet's own window, so a window in
    /// front of the pet hides the stack too. The open fan floats on top.
    private func order(over overlay: OverlayController, layerID: String?, spot: CarrySpot) {
        if fanOpen {
            let key = [-1]
            if orderKey != key || !panel.isVisible {
                panel.level = .floating
                panel.orderFrontRegardless()
                orderKey = key
            }
            return
        }
        let pets = layerID.map { overlay.windows(of: $0).filter(\.isVisible) } ?? []
        guard let petWindow = pets.first(where: { $0.frame.contains(spot.point.cg) }) ?? pets.first else {
            if panel.isVisible { panel.orderOut(nil) }
            orderKey = []
            return
        }
        let key = [petWindow.windowNumber, petWindow.level.rawValue, overlay.placements]
        guard key != orderKey || !panel.isVisible else { return }
        panel.level = petWindow.level
        panel.order(.above, relativeTo: petWindow.windowNumber)
        orderKey = key
    }
}

private extension Rect {
    func union(_ o: Rect) -> Rect {
        let x0 = min(minX, o.minX), y0 = min(minY, o.minY)
        return Rect(x: x0, y: y0, width: max(maxX, o.maxX) - x0, height: max(maxY, o.maxY) - y0)
    }
}
