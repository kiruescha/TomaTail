import SwiftUI
import AppKit
import GeckoCore

/// The three looks of the notch.
enum NotchPhase: Equatable {
    /// Just the notch (a real one is left alone; a virtual one is not drawn).
    case rest
    /// The pointer arrived: the notch swells a little and eyes peek out.
    case peek
    /// The panel with the timer and the pets' room.
    case open
    /// Closed while the timer runs: a ring and the time beside the camera.
    case compact
    /// A phase just ended: the notch pops down for a moment with a line of
    /// news (like an alert on the Dynamic Island).
    case banner
}

/// What the notch view shows. Owned by `NotchController`.
@MainActor
final class NotchModel: ObservableObject {
    @Published var phase: NotchPhase = .rest
    @Published var layout: NotchLayout
    /// Increments on every peek, so the eyes blink in again.
    @Published var peekCount = 0
    /// A pet is climbing through the door: a virtual notch (no camera cutout
    /// to hide it) is drawn at rest so the pet disappears under it.
    @Published var doorOpen = false
    @Published var timer = PomodoroTimer() { didSet { if persists, timer != oldValue { save() } } }
    /// The clock the views show (ticks once a second while the timer runs).
    @Published var now = Date()
    @Published var showsSettings = false
    /// Which settings are showing.
    @Published var settingsTab: SettingsTab = .pet
    enum SettingsTab: CaseIterable {
        case pet, timer, tray
        var title: String {
            switch self {
            case .pet: String(localized: "Pet", comment: "Settings tab")
            case .timer: String(localized: "Timer", comment: "Settings tab")
            case .tray: String(localized: "Tray", comment: "Settings tab: files dropped on the pet")
            }
        }
    }
    /// The app's settings (shown and changed in the notch's settings).
    @Published var app = AppSettings()
    var onAppChange: ((AppSettings) -> Void)?
    @Published var hasScreenAccess = false
    @Published var hasAccessibility = false
    var onRequestScreenAccess: (() -> Void)?
    var onRequestAccessibility: (() -> Void)?
    var onClearTray: (() -> Void)?
    var onTakeClipboard: (() -> Void)?
    @Published var removesAfterDragOut = false
    var onRemovesAfterDragOutChange: ((Bool) -> Void)?

    func changeApp(_ change: (inout AppSettings) -> Void) {
        var a = app
        change(&a)
        guard a != app else { return }
        app = a
        onAppChange?(a)
    }
    /// The news shown by `.banner`.
    @Published var bannerTitle = ""
    @Published var bannerPhase: PomodoroPhase = .focus
    /// Minutes before a pet out on the desktop goes home by itself (0: never).
    @Published var homeDelay = 10 { didSet { if persists { save() } } }
    let room: PetRoom
    /// The app hears about timer events and pet choices here.
    var onTimerEvents: (([PomodoroEvent]) -> Void)?
    /// The room's door button (Let Out / Call Home) was pressed. The only
    /// way the panel lets the pet out: hovering or clicking the notch doesn't.
    var onDoorButton: (() -> Void)?
    /// The tray's items, shown in the room while the pet is at home with them.
    @Published var shelf: [ShelfItem] = []
    /// A file is being dragged over the open notch.
    @Published var dropTargeted = false
    /// Rendering stills (`--notch-gallery`): no AppKit-backed pieces.
    var isPreview = false
    /// The real notch keeps its timer and settings across launches.
    private(set) var persists = false

    private static let timerKey = "pomodoroTimer", delayKey = "homeDelayMinutes"

    /// Loads the saved timer (a running one keeps counting toward its end
    /// time, so a restart doesn't lose it) and settings, and saves changes.
    func restore() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.timerKey), let t = try? JSONDecoder().decode(PomodoroTimer.self, from: data) {
            timer = t
        }
        if d.object(forKey: Self.delayKey) != nil { homeDelay = d.integer(forKey: Self.delayKey) }
        now = Date()
        persists = true
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(timer) { d.set(data, forKey: Self.timerKey) }
        d.set(homeDelay, forKey: Self.delayKey)
    }
    /// Something was dropped on the notch (read it from the drag pasteboard).
    var onDrop: (() -> Bool)?
    /// A file dropped on the notch, read from its item provider.
    var onDropFile: ((URL) -> Void)?
    /// What a shelf item hands to the app it is dragged to.
    var dragItem: ((UUID) -> NSItemProvider?)?
    var onShelfRemove: ((UUID) -> Void)?

    /// The open panel (points), the notch included.
    static let openSize = CGSize(width: 640, height: 204)
    static let roomSize = CGSize(width: 204, height: 140)
    /// The open notch grows a little while the settings show.
    static let settingsHeight: CGFloat = 222
    /// Width of each side of the compact notch, beside the camera.
    static let compactEar: CGFloat = 58
    static let homeDelays = [5, 10, 20, 30, 0]
    static func homeDelayTitle(_ m: Int) -> String { m == 0 ? String(localized: "never", comment: "The pet never goes home on its own") : NotchStyle.minutes(Double(m) * 60) }

    init(layout: NotchLayout, room: PetRoom? = nil) {
        self.layout = layout
        self.room = room ?? PetRoom(size: Self.roomSize)
    }

    /// Where the notch settles when nobody is pointing at it.
    var restingPhase: NotchPhase { timer.isIdle ? .rest : .compact }

    // MARK: Timer controls

    func playPause() {
        now = Date()
        if timer.isRunning { timer.pause(at: now); onTimerEvents?([]) } else { onTimerEvents?(timer.start(at: now)) }
    }

    func stop() {
        let events = timer.stop()
        now = Date()
        onTimerEvents?(events)
    }

    func skip() {
        now = Date()
        onTimerEvents?(timer.skip(at: now))
    }

    func apply(_ s: PomodoroSettings) { timer.apply(s) }

    func edit(_ change: (inout PomodoroSettings) -> Void) {
        var s = timer.settings
        change(&s)
        timer.settings = s
    }

    func tick() {
        now = Date()
        let events = timer.tick(at: now)
        if !events.isEmpty { onTimerEvents?(events) }
    }


    var notchSize: CGSize { CGSize(width: layout.notch.width, height: layout.notch.height) }

    /// Size of the black shape in each phase. `NotchShape` draws its outward
    /// top corners inside its frame, so they are added to the width.
    func shapeSize(_ p: NotchPhase) -> CGSize {
        let r = radii(p)
        switch p {
        case .rest: return CGSize(width: notchSize.width + 2 * r.top, height: notchSize.height)
        case .peek: return CGSize(width: notchSize.width + 2 * r.top + 2 * Self.peekEar, height: notchSize.height + 3)
        case .open: return showsSettings ? CGSize(width: Self.openSize.width, height: Self.settingsHeight) : Self.openSize
        case .compact: return CGSize(width: notchSize.width + 2 * r.top + 2 * Self.compactEar, height: notchSize.height)
        case .banner: return CGSize(width: max(notchSize.width + 2 * r.top + 2 * Self.compactEar, 360), height: notchSize.height + 34)
        }
    }

    /// Top (outward) and bottom corner radii: these values follow boring.notch
    /// and DynamicNotchKit, which match the real notch at rest.
    func radii(_ p: NotchPhase) -> (top: CGFloat, bottom: CGFloat) {
        switch p {
        case .rest, .compact: (6, 14)
        case .peek: (7, 15)
        case .open: (19, 24)
        case .banner: (12, 20)
        }
    }

    /// How far the peeking notch reaches past the cutout on each side.
    static let peekEar: CGFloat = 34

    /// The shape in AppKit screen coordinates, for hit testing.
    func shapeRect(_ p: NotchPhase) -> Rect {
        let s = shapeSize(p)
        return layout.hanging(width: Double(s.width), height: Double(s.height))
    }
}

/// The notch: one black shape that grows from the camera cutout into the
/// panel and back, NotchNook style. Opening is a spring with a little
/// overshoot (response 0.42, damping 0.8); closing settles without one
/// (0.45, 1.0): the values boring.notch uses to recreate NotchNook. The
/// content appears out of a blur once the shape is on its way.
struct NotchView: View {
    @ObservedObject var model: NotchModel

    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.45, dampingFraction: 1.0)
    static let peekSpring = Animation.spring(response: 0.3, dampingFraction: 0.62)
    static let bannerSpring = Animation.spring(response: 0.4, dampingFraction: 0.68)

    var body: some View {
        let phase = model.phase
        let size = model.shapeSize(phase)
        let r = model.radii(phase)
        let shape = NotchShape(topCornerRadius: r.top, bottomCornerRadius: r.bottom)
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            if phase == .peek {
                PeekEyes(seed: model.peekCount)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .transition(.scale(scale: 0.4, anchor: .leading).combined(with: .opacity))
            }
            if phase == .compact {
                CompactTimer(model: model)
                    .padding(.horizontal, r.top)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            if phase == .banner {
                BannerView(model: model)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .transition(.notchContent)
            }
            if phase == .open {
                OpenPanel(model: model, room: model.room)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .transition(.notchContent)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(phase == .open ? 0.55 : 0), radius: 10, y: 3)
        // A real notch at rest is left alone (the shape would only add a
        // faint outline around the cutout); a virtual one isn't there at all.
        .opacity(phase == .rest && !(model.doorOpen && !model.layout.isHardware) ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(animation(for: phase), value: phase)
        .animation(Self.openSpring, value: model.showsSettings)
        .environment(\.colorScheme, .dark)
    }

    private func animation(for phase: NotchPhase) -> Animation {
        switch phase {
        case .open: Self.openSpring
        case .peek: Self.peekSpring
        case .banner: Self.bannerSpring
        case .rest, .compact: Self.closeSpring
        }
    }
}

/// Two amber eyes peeking out of the left side of the notch, with a blink.
private struct PeekEyes: View {
    let seed: Int
    @State private var open = false

    var body: some View {
        HStack(spacing: 5) {
            eye
            eye
        }
        .scaleEffect(y: open ? 1 : 0.15)
        .padding(.leading, 15)
        .padding(.top, 13)
        .onAppear {
            withAnimation(.easeOut(duration: 0.16).delay(0.08)) { open = true }
            // One blink a moment later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                withAnimation(.easeIn(duration: 0.07)) { open = false }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    withAnimation(.easeOut(duration: 0.12)) { open = true }
                }
            }
        }
    }

    private var eye: some View {
        ZStack {
            Circle().fill(Color(red: 0.96, green: 0.68, blue: 0.2))
            Capsule().fill(Color.black).frame(width: 1.6, height: 4.2)
        }
        .frame(width: 6.5, height: 6.5)
        .shadow(color: Color(red: 1, green: 0.7, blue: 0.2).opacity(0.6), radius: 2)
    }
}

/// One thing on the tray, as the notch's shelf shows it.
struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let image: NSImage
}
