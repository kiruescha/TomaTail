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
    let geckoView = GeckoView()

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
        contentView = geckoView
    }

    /// Where it was last put in the window stack.
    var placement: OverlayController.Placement?

    // Never take focus away from the user's app.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws the gecko with Core Graphics. Layer-backed and redrawn only when told.
final class GeckoView: NSView {
    var pose: GeckoPose?
    /// World position of this view's bottom-left corner.
    var worldOrigin = Vec2.zero
    var painter = GeckoPainter()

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
        guard let pose, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        ctx.translateBy(x: -worldOrigin.x, y: -worldOrigin.y)
        painter.paint(pose, on: CGCanvas(context: ctx))
    }
}

/// Keeps one small overlay window per display and moves it with the gecko.
///
/// Design choice: instead of a full-screen transparent window per display we
/// use a window just large enough for the gecko. Full-screen transparent
/// windows cost tens of MB of backing store per display and are composited
/// every frame. A gecko-sized window is cheap.
///
/// A window is clipped to its display so it never straddles two screens. With
/// "Displays have separate Spaces" (the macOS default) a straddling window
/// would only appear on one of them, cutting the gecko in half at the seam.
@MainActor
final class OverlayController {
    private var windows: [CGDirectDisplayID: OverlayWindow] = [:]
    private(set) var isVisible = true

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if !visible { windows.values.forEach { $0.orderOut(nil) } }
    }

    /// Drops windows for displays that no longer exist.
    func syncDisplays(_ screens: [DesktopScreen]) {
        let ids = Set(screens.map(\.id))
        for (id, w) in windows where !ids.contains(id) {
            w.orderOut(nil)
            windows[id] = nil
        }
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
    }

    /// Bumped by the caller whenever the window stack may have changed, so
    /// the overlay re-places itself even if its own layer didn't change.
    private var placedGeneration: [CGDirectDisplayID: Int] = [:]
    /// Windows left on the previous Space, closed once its slide-out is over.
    private var retiring: [OverlayWindow] = []

    /// - Parameters:
    ///   - layer: where the gecko is in the window stack.
    ///   - scene: the windows, to find the one in front of the gecko's.
    ///   - generation: changes whenever the window stack changed.
    ///   - reassert: re-place the window even if nothing seems to have
    ///     changed (while a mouse button is held, windows get raised).
    func render(_ pose: GeckoPose, screens: [DesktopScreen], layer: DrawLayer = .top, scene: DesktopScene = .empty,
                generation: Int = 0, reassert: Bool = false) {
        guard isVisible else { return }
        let box = pose.bounds
        for screen in screens {
            guard let part = box.intersection(screen.frame) else {
                windows[screen.id]?.orderOut(nil)
                windows[screen.id]?.placement = nil
                continue
            }
            let window = windows[screen.id] ?? makeWindow(for: screen.id)
            let frame = Self.windowFrame(current: window.frame, needed: part.cg.integral, screen: screen.frame.cg)
            window.geckoView.pose = pose
            window.geckoView.worldOrigin = Vec2(frame.origin)
            if window.frame != frame { window.setFrame(frame, display: false) }
            window.geckoView.needsDisplay = true
            let placement: Placement = switch layer {
            case .top: .floating
            case .above(let id):
                if let i = scene.index(of: id), i > 0 { .below(scene.windows[i - 1].id) } else { .above(id) }
            case .desktop: .back
            }
            if reassert || placement != window.placement || placedGeneration[screen.id] != generation || !window.isVisible {
                place(window, placement)
                placedGeneration[screen.id] = generation
            }
        }
    }

    private func place(_ w: OverlayWindow, _ p: Placement) {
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
        }
        w.placement = p
    }

    /// Checks the real window stack: is the overlay where `layer` says?
    /// Only windows in `scene` count (invisible helper windows, like a
    /// full-screen app's transparent title bar, don't). Nil when it is (or
    /// nothing is shown), otherwise what's wrong.
    func stackProblem(for layer: DrawLayer, scene: DesktopScene) -> String? {
        let relevant = Set(scene.windows.map { Int($0.id) })
        let ours = Set(windows.values.filter(\.isVisible).map(\.windowNumber))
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
        case .desktop:
            return nil
        }
    }

    /// The overlay on `display` is on another Space than the one showing now
    /// (the user switched desktops). Nil when it isn't shown.
    func isLeftBehind(on display: CGDirectDisplayID) -> Bool? {
        guard let w = windows[display], w.isVisible else { return nil }
        return !w.isOnActiveSpace
    }

    /// Leaves the current windows on the Space they belong to (they finish
    /// sliding out with it) and starts fresh ones on the active Space.
    func abandonSpace() {
        let old = Array(windows.values)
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

    /// Keeps the current frame while the gecko fits inside it, otherwise a
    /// new frame with some slack, its size rounded up to a coarse grid. The
    /// window is then mostly just moved, and resized (which reallocates its
    /// backing store) only now and then. Whole points keep it on the pixel
    /// grid; the drawing is offset by the exact origin so motion stays smooth.
    static func windowFrame(current: CGRect, needed: CGRect, screen: CGRect) -> CGRect {
        let slack: CGFloat = 24, grid: CGFloat = 32
        if current.contains(needed), current.width <= needed.width + 3 * slack + grid,
           current.height <= needed.height + 3 * slack + grid {
            return current
        }
        let w = ((needed.width + 2 * slack) / grid).rounded(.up) * grid
        let h = ((needed.height + 2 * slack) / grid).rounded(.up) * grid
        let f = CGRect(x: (needed.midX - w / 2).rounded(), y: (needed.midY - h / 2).rounded(), width: w, height: h)
        return f.intersection(screen)
    }

    private func makeWindow(for id: CGDirectDisplayID) -> OverlayWindow {
        let w = OverlayWindow()
        windows[id] = w
        return w
    }

    /// Diagnostics for the self-test.
    var windowList: [OverlayWindow] { Array(windows.values) }
}
