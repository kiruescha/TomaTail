import AppKit
import GeckoCore
import GeckoRender

/// A borderless, transparent, click-through window that hosts (part of) the gecko.
///
/// Why these settings:
/// - `ignoresMouseEvents = true` makes the WindowServer route every click,
///   drag and scroll to whatever is underneath, so the gecko never blocks the
///   user. This is reliable for the whole window, which is why the window is
///   kept as small as the gecko (see `OverlayController`).
/// - `isOpaque = false` + clear background: only drawn pixels are visible.
/// - Layering (Phase 4 polish): the window sits *in* the normal window stack,
///   directly above the window the gecko is on (or behind every window when
///   it is on the desktop), so the window server hides it behind the windows
///   in front: pixel-exact, rounded corners and shadows included, with no lag
///   while windows are dragged over it. Only on the frontmost window does it
///   use `.floating`, so a click that raises that window can't cover it.
///   See `OverlayController.render`.
/// - Collection behaviour: *not* on every Space. The window belongs to the
///   Space it was shown on, so when you swipe to another desktop it slides
///   away with that desktop; the app then lets the gecko walk in on the new
///   one (`AppDelegate.spaceChanged`). Not part of Mission Control or Cmd-`
///   cycling, allowed next to full-screen apps.
final class OverlayWindow: NSWindow {
    let petView = PetView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none  // no fade/zoom when shown, hidden or moved
        contentView = petView
    }

    /// Where it was last put in the window stack.
    var placement: OverlayController.Placement?
    /// The layer version last drawn (fixed layers skip redraws while it holds).
    var drawnVersion: Int?

    // Never take focus away from the user's app.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws one pet layer with Core Graphics. Layer-backed and redrawn only when told.
final class PetView: NSView {
    var paint: ((GeckoCanvas) -> Void)?
    /// World position of this view's bottom-left corner.
    var worldOrigin = Vec2.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // 8-bit backing store: the default on wide-gamut displays is 16-bit
        // float, which doubles the cost of every redraw for no visible gain.
        layer?.contentsFormat = .RGBA8Uint
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isOpaque: Bool { false }

    // Belt and braces: even if `ignoresMouseEvents` were off, the view claims no hits.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let paint, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        ctx.translateBy(x: -worldOrigin.x, y: -worldOrigin.y)
        paint(CGCanvas(context: ctx))
    }
}

/// Keeps small overlay windows for the pet: for every layer (the creature,
/// a web) one window per display, each just large enough for that layer.
///
/// Design choice: instead of a full-screen transparent window per display we
/// use a window just large enough for the drawing. Full-screen transparent
/// windows cost tens of MB of backing store per display and are composited
/// every frame. A gecko-sized one is cheap.
///
/// A window is clipped to its display so it never straddles two screens. With
/// "Displays have separate Spaces" (the macOS default) a straddling window
/// would only appear on one of them, cutting the gecko in half at the seam.
///
/// Layers come front to back. When two layers share a draw layer, the later
/// one is ordered directly behind the earlier one on the same display, so a
/// spider stays in front of its web wherever both are in the window stack.
@MainActor
final class OverlayController {
    /// layer id → display → window.
    private var windows: [String: [CGDirectDisplayID: OverlayWindow]] = [:]
    private(set) var isVisible = true
    /// Diagnostics (self-test): windows made, frame changes, re-placements in the stack.
    private(set) var created = 0
    private(set) var resized = 0
    private(set) var resizedByLayer: [String: Int] = [:]
    private(set) var moved = 0
    private(set) var placements = 0

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if !visible { allWindows.forEach { $0.orderOut(nil) } }
    }

    /// Drops windows for displays that no longer exist.
    func syncDisplays(_ screens: [DesktopScreen]) {
        let ids = Set(screens.map(\.id))
        for layer in windows.keys {
            for (id, w) in windows[layer]! where !ids.contains(id) {
                w.orderOut(nil)
                windows[layer]![id] = nil
            }
        }
    }

    /// Tears down every window (switching to another pet).
    func removeAll() {
        allWindows.forEach { $0.orderOut(nil) }
        windows = [:]
        placedGeneration = [:]
    }

    /// Where an overlay window goes in the window stack.
    enum Placement: Equatable {
        /// `.floating` level, above every app window.
        case floating
        /// Normal level, directly above this window.
        case above(UInt32)
        /// Normal level, directly below this window. Used for "above the
        /// gecko's window" when another window is in front of it: in a
        /// full-screen app's Space, macOS won't order anything just above the
        /// full-screen window, but ordering below a window in front works.
        case below(UInt32)
        /// Normal level, behind every window.
        case back
        /// Directly behind another overlay window of ours (the pet's layer in
        /// front of this one), at that window's level.
        case behindOverlay(Int, floating: Bool)
        /// Above the menu bar but under the notch (climbing into the notch).
        case menuBar
    }

    /// Bumped by the caller whenever the window stack may have changed, so
    /// the overlay re-places itself even if its own layer didn't change.
    private var placedGeneration: [String: Int] = [:]
    /// Windows left on the previous Space, closed once its slide-out is over.
    private var retiring: [OverlayWindow] = []

    /// - Parameters:
    ///   - layers: the pet's layers, front to back.
    ///   - scene: the windows, to find the one in front of the pet's.
    ///   - generation: changes whenever the window stack changed.
    ///   - reassert: re-place the window even if nothing seems to have
    ///     changed (while a mouse button is held, windows get raised).
    func render(_ layers: [PetLayer], screens: [DesktopScreen], scene: DesktopScene = .empty,
                generation: Int = 0, reassert: Bool = false) {
        guard isVisible else { return }
        // Layers that went away (a faded web) lose their windows.
        let ids = Set(layers.map(\.id))
        for (id, ws) in windows where !ids.contains(id) {
            ws.values.forEach { $0.orderOut(nil) }
            windows[id] = nil
        }
        for screen in screens {
            var previous: (layer: DrawLayer, window: OverlayWindow, replaced: Bool)?
            for layer in layers {
                let key = "\(layer.id)#\(screen.id)"
                guard let part = layer.bounds.intersection(screen.frame) else {
                    windows[layer.id]?[screen.id]?.orderOut(nil)
                    windows[layer.id]?[screen.id]?.placement = nil
                    continue
                }
                let window = windows[layer.id]?[screen.id] ?? makeWindow(layer.id, screen.id)
                let frame = Self.windowFrame(current: window.frame, needed: part.cg.integral, screen: screen.frame.cg)
                let moved = window.frame != frame
                window.petView.paint = layer.paint
                window.petView.worldOrigin = Vec2(frame.origin)
                if moved {
                    if window.frame.size != frame.size {
                        resized += 1
                        resizedByLayer[layer.id.hasPrefix("web") ? "web" : layer.id, default: 0] += 1
                    } else { self.moved += 1 }
                    window.setFrame(frame, display: false)
                }
                if moved || layer.kind == .moving || window.drawnVersion != layer.version {
                    window.petView.needsDisplay = true
                    window.drawnVersion = layer.version
                }
                var placement: Placement = switch layer.drawLayer {
                case .top: .floating
                case .above(let id):
                    if let i = scene.index(of: id), i > 0 { .below(scene.windows[i - 1].id) } else { .above(id) }
                case .desktop: .back
                case .menuBar: .menuBar
                }
                var force = false
                if let p = previous, p.layer == layer.drawLayer, p.window.isVisible {
                    placement = .behindOverlay(p.window.windowNumber, floating: layer.drawLayer == .top)
                    force = p.replaced
                }
                var replaced = false
                if force || reassert || placement != window.placement || placedGeneration[key] != generation || !window.isVisible {
                    place(window, placement)
                    placedGeneration[key] = generation
                    replaced = true
                }
                previous = (layer.drawLayer, window, replaced)
            }
        }
    }

    private func place(_ w: OverlayWindow, _ p: Placement) {
        placements += 1
        switch p {
        case .floating:
            w.level = .floating
            w.orderFrontRegardless()
        case .above(let id):
            w.level = .normal
            w.order(.above, relativeTo: Int(id))
        case .below(let id):
            w.level = .normal
            w.order(.below, relativeTo: Int(id))
        case .back:
            w.level = .normal
            w.order(.below, relativeTo: 0)
        case .behindOverlay(let number, let floating):
            w.level = floating ? .floating : .normal
            w.order(.below, relativeTo: number)
        case .menuBar:
            w.level = .statusBar
            w.orderFrontRegardless()
        }
        w.placement = p
    }

    /// Checks the real window stack: is the overlay where `layer` says?
    /// Only windows in `scene` count (invisible helper windows, like a
    /// full-screen app's transparent title bar, don't). Nil when it is (or
    /// nothing is shown), otherwise what's wrong. Looks at the front layer's windows.
    func stackProblem(for layer: DrawLayer, scene: DesktopScene, layerID: String) -> String? {
        let relevant = Set(scene.windows.map { Int($0.id) })
        let ours = Set((windows[layerID] ?? [:]).values.filter(\.isVisible).map(\.windowNumber))
        guard !ours.isEmpty else { return nil }
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let stack = info.compactMap { d -> (id: Int, layer: Int)? in
            guard let n = d[kCGWindowNumber as String] as? Int, let l = d[kCGWindowLayer as String] as? Int else { return nil }
            return (n, l)
        }
        guard let ov = stack.firstIndex(where: { ours.contains($0.id) }) else { return "overlay not on screen" }
        let normalAbove = stack[..<ov].filter { relevant.contains($0.id) }.map(\.id)
        switch layer {
        case .top:
            return stack[ov].layer > 0 || normalAbove.isEmpty ? nil : "should be on top, but under \(normalAbove)"
        case .above(let id):
            guard let t = stack.firstIndex(where: { $0.id == Int(id) }) else { return "window \(id) not on screen" }
            if t < ov { return "should be above \(id), but is below it" }
            let between = stack[(ov + 1)..<t].filter { relevant.contains($0.id) }.map(\.id)
            return between.isEmpty ? nil : "above \(id), but \(between) in between"
        case .desktop, .menuBar:
            return nil
        }
    }

    /// The overlay on `display` is on another Space than the one showing now
    /// (the user switched desktops). Nil when it isn't shown.
    func isLeftBehind(on display: CGDirectDisplayID) -> Bool? {
        let shown = windows.values.compactMap { $0[display] }.filter(\.isVisible)
        guard let w = shown.first else { return nil }
        return !w.isOnActiveSpace
    }

    /// Any overlay window is on the active Space (nil: none is shown).
    func isOnActiveSpace() -> Bool? {
        let shown = allWindows.filter(\.isVisible)
        guard !shown.isEmpty else { return nil }
        return shown.contains { $0.isOnActiveSpace }
    }

    /// Leaves the current windows on the Space they belong to (they finish
    /// sliding out with it) and starts fresh ones on the active Space.
    func abandonSpace() {
        let old = allWindows
        windows = [:]
        placedGeneration = [:]
        retiring += old
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                for w in old { w.orderOut(nil) }
                self.retiring.removeAll { r in old.contains { $0 === r } }
            }
        }
    }

    /// Keeps the current frame while the drawing fits inside it, otherwise a
    /// new frame with some slack, its size rounded up to a coarse grid. The
    /// window is then mostly just moved, and resized (which reallocates its
    /// backing store) only now and then. Whole points keep it on the pixel
    /// grid; the drawing is offset by the exact origin so motion stays smooth.
    static func windowFrame(current: CGRect, needed: CGRect, screen: CGRect) -> CGRect {
        let slack: CGFloat = 24, grid: CGFloat = 32
        if current.contains(needed), current.width <= 2.5 * (needed.width + 2 * slack) + grid,
           current.height <= 2.5 * (needed.height + 2 * slack) + grid {
            return current
        }
        // Resizing reallocates the backing store and can show as a one-frame
        // flicker, so a window only grows (and is otherwise just moved),
        // shrinking only when it has become far too big.
        var w = ((needed.width + 2 * slack) / grid).rounded(.up) * grid
        var h = ((needed.height + 2 * slack) / grid).rounded(.up) * grid
        if current.width >= w, current.width <= 2.5 * w { w = current.width }
        if current.height >= h, current.height <= 2.5 * h { h = current.height }
        var f = CGRect(x: (needed.midX - w / 2).rounded(), y: (needed.midY - h / 2).rounded(), width: w, height: h)
        // Slide it inside the display rather than clipping it (a clipped
        // window would change size again as soon as the drawing moves).
        if w <= screen.width { f.origin.x = min(max(f.minX, screen.minX), screen.maxX - w) }
        if h <= screen.height { f.origin.y = min(max(f.minY, screen.minY), screen.maxY - h) }
        return f.intersection(screen)
    }

    private func makeWindow(_ layer: String, _ display: CGDirectDisplayID) -> OverlayWindow {
        let w = OverlayWindow()
        created += 1
        windows[layer, default: [:]][display] = w
        return w
    }

    private var allWindows: [OverlayWindow] { windows.values.flatMap { $0.values } }

    /// Diagnostics for the self-test.
    var windowList: [OverlayWindow] { allWindows }
    /// The windows of one layer (self-test).
    func windows(of layer: String) -> [OverlayWindow] { Array((windows[layer] ?? [:]).values) }
}
