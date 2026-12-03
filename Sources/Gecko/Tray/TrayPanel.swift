import AppKit

/// The small window that carries the tray on the pet: it draws the stack of
/// cards on its back, catches drops, spreads the cards out (the fan) and
/// lets you drag them back out.
///
/// It is a non-activating panel: clicking or dragging on it never takes focus
/// from the app you are in. Like the pet's own windows it normally ignores
/// the mouse; `TrayController` lets it catch the mouse only while a drag is
/// going on or the pointer is right on the stack or the fan.
final class TrayPanel: NSPanel {
    let trayView = TrayView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isFloatingPanel = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        contentView = trayView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What the tray view shows, in the window's own coordinates.
struct TrayScene {
    struct Card {
        var id: UUID
        var image: NSImage
        var center: CGPoint
        /// Rotation in radians (counter-clockwise).
        var angle: CGFloat
        var side: CGFloat
        var alpha: CGFloat = 1
    }

    struct Cell {
        var id: UUID
        var image: NSImage
        var title: String
        var rect: CGRect
        var hovered: Bool
    }

    struct Fan {
        var rect: CGRect
        var title: String
        var cells: [Cell]
        /// The "Clear" button in the header.
        var clear: CGRect
        var clearHovered: Bool
        /// The grip in the header: dragging it drags everything.
        var grip: CGRect
        /// Where the fan's little pointer touches the stack.
        var tail: CGPoint
    }

    var cards: [Card] = []
    var badge: (center: CGPoint, count: Int)?
    /// The ring around the pet while something is dragged (`active`: over it).
    var halo: (center: CGPoint, radius: CGFloat, active: Bool)?
    var fan: Fan?
    /// Card border colour (the chameleon tints it with its own colours).
    var border: NSColor = .white
}

/// The view inside `TrayPanel`: draws a `TrayScene`, takes drops, starts drags.
final class TrayView: NSView, NSDraggingSource {
    var scene = TrayScene() { didSet { needsDisplay = true } }

    /// Drop handling, filled in by the controller.
    var canAccept: ((NSPoint) -> Bool)?
    var onHover: ((Bool) -> Void)?
    var onDrop: ((NSPasteboard, NSPoint) -> Bool)?
    /// Mouse handling (points in screen coordinates).
    var onClick: ((NSPoint, Int) -> Void)?
    var dragItems: ((NSPoint) -> [(writer: NSPasteboardWriting, image: NSImage, id: UUID)])?
    var onDragOutEnded: (([UUID], NSDragOperation) -> Void)?

    private var mouseDownAt: NSPoint?
    private var draggingIDs: [UUID] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes(TrayStore.readableTypes)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isOpaque: Bool { false }
    override var isFlipped: Bool { false }
    // The first click on an inactive app's window counts.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        if let halo = scene.halo { drawHalo(halo) }
        for card in scene.cards { drawCard(card) }
        if let badge = scene.badge { drawBadge(badge) }
        if let fan = scene.fan { drawFan(fan) }
    }

    private func drawHalo(_ h: (center: CGPoint, radius: CGFloat, active: Bool)) {
        let r = h.radius
        let rect = CGRect(x: h.center.x - r, y: h.center.y - r, width: 2 * r, height: 2 * r)
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
        let accent = NSColor.controlAccentColor
        accent.withAlphaComponent(h.active ? 0.16 : 0.06).setFill()
        ring.fill()
        ring.lineWidth = h.active ? 3 : 2
        if !h.active { ring.setLineDash([7, 6], count: 2, phase: 0) }
        accent.withAlphaComponent(h.active ? 0.85 : 0.45).setStroke()
        ring.stroke()
    }

    private func drawCard(_ c: TrayScene.Card) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setAlpha(c.alpha)
        ctx.translateBy(x: c.center.x, y: c.center.y)
        ctx.rotate(by: c.angle)
        let s = c.side
        let rect = CGRect(x: -s / 2, y: -s / 2, width: s, height: s)
        let radius = s * 0.14
        let outer = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.05)
        shadow.shadowBlurRadius = s * 0.12
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.set()
        scene.border.setFill()
        outer.fill()
        NSGraphicsContext.restoreGraphicsState()
        let inset = max(1.5, s * 0.06)
        let inner = rect.insetBy(dx: inset, dy: inset)
        let clip = NSBezierPath(roundedRect: inner, xRadius: radius * 0.7, yRadius: radius * 0.7)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor(white: 0.96, alpha: 1).setFill()
        clip.fill()
        drawAspectFill(c.image, in: inner)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    /// Photos fill the card; icons and symbols sit inside it.
    private func drawAspectFill(_ image: NSImage, in rect: CGRect) {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return }
        if image.isTemplate {
            let r = rect.insetBy(dx: rect.width * 0.22, dy: rect.height * 0.22)
            let tinted = image.copy() as! NSImage
            tinted.lockFocus()
            NSColor.darkGray.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()
            tinted.draw(in: r)
            return
        }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        image.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h),
                   from: .zero, operation: .sourceOver, fraction: 1)
    }

    private func drawBadge(_ b: (center: CGPoint, count: Int)) {
        let text = "\(b.count)" as NSString
        let font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = text.size(withAttributes: attrs)
        let h: CGFloat = 16
        let w = max(h, size.width + 9)
        let rect = CGRect(x: b.center.x - w / 2, y: b.center.y - h / 2, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.set()
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: rect, xRadius: h / 2, yRadius: h / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
        text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
    }

    private func drawFan(_ f: TrayScene.Fan) {
        let bg = NSBezierPath(roundedRect: f.rect, xRadius: 14, yRadius: 14)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.set()
        NSColor.windowBackgroundColor.withAlphaComponent(0.96).setFill()
        bg.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        bg.lineWidth = 0.5
        bg.stroke()

        // Header: grip, title, Clear.
        let gripDots = NSBezierPath()
        for row in 0..<2 { for col in 0..<3 {
            let p = CGPoint(x: f.grip.minX + 5 + CGFloat(col) * 5, y: f.grip.midY - 2.5 + CGFloat(row) * 5)
            gripDots.appendOval(in: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4))
        } }
        NSColor.tertiaryLabelColor.setFill()
        gripDots.fill()
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                                         .foregroundColor: NSColor.labelColor]
        let title = f.title as NSString
        let ts = title.size(withAttributes: titleAttrs)
        title.draw(at: CGPoint(x: f.grip.maxX + 4, y: f.grip.midY - ts.height / 2), withAttributes: titleAttrs)
        let clearAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: f.clearHovered ? NSColor.controlAccentColor : NSColor.secondaryLabelColor]
        let clear = String(localized: "Clear", comment: "Button: empty the tray") as NSString
        let cs = clear.size(withAttributes: clearAttrs)
        clear.draw(at: CGPoint(x: f.clear.midX - cs.width / 2, y: f.clear.midY - cs.height / 2), withAttributes: clearAttrs)

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        let nameAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5),
                                                        .foregroundColor: NSColor.labelColor,
                                                        .paragraphStyle: para]
        for cell in f.cells {
            if cell.hovered {
                NSColor.selectedContentBackgroundColor.withAlphaComponent(0.18).setFill()
                NSBezierPath(roundedRect: cell.rect, xRadius: 8, yRadius: 8).fill()
            }
            let side = cell.rect.width - 16
            let imageRect = CGRect(x: cell.rect.midX - side / 2, y: cell.rect.maxY - 6 - side, width: side, height: side)
            drawCard(TrayScene.Card(id: cell.id, image: cell.image, center: CGPoint(x: imageRect.midX, y: imageRect.midY),
                                    angle: 0, side: side))
            (cell.title as NSString).draw(in: CGRect(x: cell.rect.minX + 3, y: cell.rect.minY + 3,
                                                     width: cell.rect.width - 6, height: 14), withAttributes: nameAttrs)
            if cell.hovered {
                // The little ✕ that takes it off the tray.
                let x = CGRect(x: imageRect.minX - 5, y: imageRect.maxY - 11, width: 16, height: 16)
                NSColor(white: 0.25, alpha: 0.9).setFill()
                NSBezierPath(ovalIn: x).fill()
                let cross = NSBezierPath()
                cross.move(to: CGPoint(x: x.midX - 3.2, y: x.midY - 3.2)); cross.line(to: CGPoint(x: x.midX + 3.2, y: x.midY + 3.2))
                cross.move(to: CGPoint(x: x.midX - 3.2, y: x.midY + 3.2)); cross.line(to: CGPoint(x: x.midX + 3.2, y: x.midY - 3.2))
                cross.lineWidth = 1.6
                cross.lineCapStyle = .round
                NSColor.white.setStroke()
                cross.stroke()
            }
        }
    }

    /// The ✕ of a hovered fan cell (the controller checks clicks against it).
    static func removeButton(of cell: CGRect) -> CGRect {
        let side = cell.width - 16
        return CGRect(x: cell.midX - side / 2 - 5, y: cell.maxY - 6 - 11, width: 16, height: 16)
    }

    // MARK: Mouse: clicks and dragging out

    private func screenPoint(_ event: NSEvent) -> NSPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownAt = screenPoint(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownAt else { return }
        let p = screenPoint(event)
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        mouseDownAt = nil
        let items = dragItems?(start) ?? []
        guard !items.isEmpty else { return }
        draggingIDs = items.map(\.id)
        let local = convert(window?.convertPoint(fromScreen: start) ?? .zero, from: nil)
        let side: CGFloat = 56
        let dragging = items.enumerated().map { i, entry -> NSDraggingItem in
            let d = NSDraggingItem(pasteboardWriter: entry.writer)
            let o = CGFloat(min(i, 4)) * 4
            d.setDraggingFrame(CGRect(x: local.x - side / 2 + o, y: local.y - side / 2 - o, width: side, height: side),
                               contents: entry.image)
            return d
        }
        let session = beginDraggingSession(with: dragging, event: event, source: self)
        session.draggingPasteboard.addTypes([TrayStore.internalType], owner: nil)
        session.draggingPasteboard.setData(Data(), forType: TrayStore.internalType)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = mouseDownAt else { return }
        mouseDownAt = nil
        onClick?(start, event.clickCount)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Hand over a copy; the originals stay where they are.
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let ids = draggingIDs
        draggingIDs = []
        onDragOutEnded?(ids, operation)
    }

    // MARK: Drops

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        guard (sender.draggingSource as? TrayView) !== self else { return false }
        let p = window?.convertPoint(toScreen: sender.draggingLocation) ?? sender.draggingLocation
        return canAccept?(p) ?? false
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = accepts(sender)
        onHover?(ok)
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onHover?(false) }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let p = window?.convertPoint(toScreen: sender.draggingLocation) ?? sender.draggingLocation
        return onDrop?(sender.draggingPasteboard, p) ?? false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { onHover?(false) }
}
