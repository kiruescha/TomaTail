import SwiftUI
import GeckoCore

/// Colours and type for the notch, after Apple's own dark UI: system tints
/// on black, SF Pro Rounded with monospaced digits for the timer (as in the
/// Clock app and Live Activities).
enum NotchStyle {
    static let focus = Color(red: 1.0, green: 0.62, blue: 0.04)   // systemOrange (dark)
    static let shortBreak = Color(red: 0.19, green: 0.82, blue: 0.35)  // systemGreen (dark)
    static let longBreak = Color(red: 0.39, green: 0.82, blue: 1.0)    // systemCyan (dark)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.32)
    static let fill = Color.white.opacity(0.1)
    /// Margins and gaps in the open notch (Apple's 8-point grid).
    static let margin: CGFloat = 16

    static func tint(_ phase: PomodoroPhase) -> Color {
        switch phase {
        case .focus: focus
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }

    /// The same tints as plain numbers, for the room's lamp.
    static func lampColour(_ phase: PomodoroPhase) -> RGBA {
        switch phase {
        case .focus: RGBA(1.0, 0.62, 0.04)
        case .shortBreak: RGBA(0.19, 0.82, 0.35)
        case .longBreak: RGBA(0.39, 0.82, 1.0)
        }
    }

    static func name(_ phase: PomodoroPhase) -> String {
        switch phase {
        case .focus: String(localized: "Focus", comment: "Pomodoro phase, as a title")
        case .shortBreak: String(localized: "Break", comment: "Pomodoro phase, as a title")
        case .longBreak: String(localized: "Long Break", comment: "Pomodoro phase, as a title")
        }
    }

    /// The phase's name inside a sentence or on the dial: "short break".
    static func inlineName(_ phase: PomodoroPhase) -> String {
        switch phase {
        case .focus: String(localized: "focus", comment: "Pomodoro phase inside a sentence and on the dial")
        case .shortBreak: String(localized: "break", comment: "Pomodoro phase inside a sentence and on the dial")
        case .longBreak: String(localized: "long break", comment: "Pomodoro phase inside a sentence and on the dial")
        }
    }

    /// "25 min".
    static func minutes(_ seconds: TimeInterval) -> String {
        String(localized: "\(Int(seconds / 60)) min", comment: "A number of minutes, short")
    }

    static func digits(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: Open panel

/// Inside the open notch: a header beside the camera, the pets' room on the
/// left, the timer on the right (or the settings over the whole width).
struct OpenPanel: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var room: PetRoom

    var body: some View {
        let timer = model.timer
        let tint = NotchStyle.tint(timer.phase)
        VStack(spacing: 0) {
            header(timer, tint: tint)
                .frame(height: model.notchSize.height)
            ZStack {
                if model.showsSettings {
                    SettingsView(model: model)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                } else {
                    HStack(alignment: .center, spacing: NotchStyle.margin) {
                        PetRoomView(room: room, tint: tint, shelf: model.shelf, dropTargeted: model.dropTargeted,
                                    dragItem: { model.dragItem?($0) }, onRemove: { model.onShelfRemove?($0) },
                                    onDoor: { model.onDoorButton?() })
                        TimerSection(model: model)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.bottom, 14)
        }
        // 16 pt from the panel's visible edge on both sides (the shape's
        // outward top corners take `radii.top` of its frame).
        .padding(.horizontal, model.radii(.open).top + NotchStyle.margin)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: model.showsSettings)
        // The whole open notch takes files: they go on the tray. (Not in
        // rendered previews, which can't draw the drop target's AppKit view.)
        .modifier(DropTarget(model: model))
    }

    /// Beside the camera: what is going on (left), tomatoes today and the
    /// settings button (right).
    private func header(_ timer: PomodoroTimer, tint: Color) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 7, height: 7)
                    .opacity(timer.isIdle ? 0.5 : 1)
                Text(statusLine(timer))
                    .font(NotchStyle.rounded(12, .semibold))
                    .foregroundStyle(NotchStyle.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: model.notchSize.width + 24)
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    TomatoGlyph().frame(width: 12, height: 12)
                        .saturation(timer.completedToday > 0 ? 1 : 0.2)
                    Text(verbatim: "\(timer.completedToday)")
                        .font(NotchStyle.rounded(12, .semibold).monospacedDigit())
                        .foregroundStyle(timer.completedToday > 0 ? NotchStyle.secondary : NotchStyle.tertiary)
                }
                .help(Text("Pomodoros today", comment: "Tooltip on the tomato counter"))
                Button { model.showsSettings.toggle() } label: {
                    Image(systemName: model.showsSettings ? "xmark" : "slider.horizontal.3")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(NotchStyle.fill))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.top, 4)
    }

    private func statusLine(_ t: PomodoroTimer) -> String {
        if model.showsSettings { return String(localized: "Settings", comment: "Notch header while the settings show") }
        if t.isIdle {
            switch t.phase {
            case .focus: return String(localized: "Ready to focus", comment: "Notch header, timer idle")
            case .shortBreak: return String(localized: "Break is ready", comment: "Notch header, timer idle")
            case .longBreak: return String(localized: "Long break is ready", comment: "Notch header, timer idle")
            }
        }
        let round = String(localized: "round \(t.round) of \(t.settings.rounds)", comment: "Notch header, after “Focus · ” or “Paused · ”")
        return (t.isPaused ? String(localized: "Paused", comment: "Notch header") : NotchStyle.name(t.phase)) + " · " + round
    }
}

/// The dial and the controls.
private struct TimerSection: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let t = model.timer
        let tint = NotchStyle.tint(t.phase)
        HStack(spacing: NotchStyle.margin) {
            TimerDial(remaining: t.remaining(at: model.now), progress: t.progress(at: model.now),
                      label: NotchStyle.inlineName(t.phase), tint: tint, dimmed: t.isPaused)
                .frame(width: 122, height: 122)
            VStack(alignment: .leading, spacing: 12) {
                if t.isIdle {
                    PresetRow(model: model, tint: tint)
                } else {
                    NextUp(timer: t)
                }
                RoundPips(timer: t, now: model.now, tint: tint)
                // Spread across the column, so it ends on the right margin.
                HStack(spacing: 0) {
                    CircleButton(symbol: t.isIdle ? "arrow.counterclockwise" : "stop.fill",
                                 title: t.isIdle ? "Reset" : "Stop", tint: .white, filled: false) { model.stop() }
                        .disabled(t.isIdle && t.round == 1 && t.phase == .focus)
                        .opacity(t.isIdle && t.round == 1 && t.phase == .focus ? 0.4 : 1)
                    Spacer(minLength: 8)
                    CircleButton(symbol: t.isRunning ? "pause.fill" : "play.fill",
                                 title: t.isRunning ? "Pause" : (t.isPaused ? "Resume" : "Start"), tint: tint, filled: true) {
                        model.playPause()
                    }
                    Spacer(minLength: 8)
                    CircleButton(symbol: "forward.end.fill", title: "Skip", tint: .white, filled: false) {
                        model.skip()
                    }
                    .opacity(t.isIdle ? 0 : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A ring that empties as time runs out, Apple Clock style, with the time in
/// the middle.
struct TimerDial: View {
    let remaining: TimeInterval
    let progress: Double
    let label: String
    let tint: Color
    var dimmed = false
    var lineWidth: CGFloat = 7

    var body: some View {
        ZStack {
            Circle().stroke(NotchStyle.fill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.0001, 1 - progress))
                .stroke(tint.opacity(dimmed ? 0.45 : 1), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(dimmed ? 0 : 0.45), radius: 5)
            VStack(spacing: 1) {
                Text(NotchStyle.digits(remaining))
                    .font(NotchStyle.rounded(29, .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(dimmed ? 0.6 : 1))
                    .contentTransition(.numericText(countsDown: true))
                Text(label)
                    .font(NotchStyle.rounded(11, .medium))
                    .foregroundStyle(tint.opacity(0.9))
            }
        }
        .padding(lineWidth / 2)
    }
}

/// Ready-made sets, Apple "chip" style; the chosen one is tinted.
private struct PresetRow: View {
    @ObservedObject var model: NotchModel
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            ForEach(PomodoroSettings.presets, id: \.name) { preset in
                let on = model.timer.settings.focus == preset.settings.focus
                    && model.timer.settings.shortBreak == preset.settings.shortBreak
                Button { model.apply(preset.settings) } label: {
                    Text(preset.name)
                        .font(NotchStyle.rounded(12, .semibold).monospacedDigit())
                        .foregroundStyle(on ? tint : .white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(on ? tint.opacity(0.2) : NotchStyle.fill))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// What comes after this phase.
private struct NextUp: View {
    let timer: PomodoroTimer

    var body: some View {
        let next: PomodoroPhase = timer.phase == .focus
            ? (timer.round >= timer.settings.rounds ? .longBreak : .shortBreak) : .focus
        HStack(spacing: 5) {
            Text("Next", comment: "Before the phase that comes next, e.g. “Next  short break · 5 min”")
                .foregroundStyle(NotchStyle.tertiary)
            Text(verbatim: NotchStyle.inlineName(next) + " · " + NotchStyle.minutes(timer.settings.duration(of: next)))
                .foregroundStyle(NotchStyle.secondary)
        }
        .font(NotchStyle.rounded(12, .medium))
        .frame(height: 25)
    }
}

/// One pip per focus round: done ones full, the current one filling up.
private struct RoundPips: View {
    let timer: PomodoroTimer
    let now: Date
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...max(1, timer.settings.rounds), id: \.self) { i in
                let fill: Double = i < timer.round ? 1
                    : i == timer.round ? (timer.phase == .focus ? timer.progress(at: now) : 1) : 0
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(NotchStyle.fill)
                        Capsule().fill(NotchStyle.focus).frame(width: g.size.width * fill)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 4)
            }
        }
    }
}

/// A round button like the Clock app's Start / Cancel: tinted translucent
/// fill with a thin ring, the symbol in the tint.
private struct CircleButton: View {
    let symbol: String
    let title: LocalizedStringResource
    let tint: Color
    var filled: Bool
    var small = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: small ? 11 : 15, weight: .bold))
                .foregroundStyle(filled ? tint : .white.opacity(0.85))
                .frame(width: small ? 30 : 42, height: small ? 30 : 42)
                .background(Circle().fill(filled ? tint.opacity(hover ? 0.32 : 0.24) : Color.white.opacity(hover ? 0.16 : 0.1)))
                .overlay(Circle().strokeBorder(filled ? tint.opacity(0.35) : .clear, lineWidth: 1))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(Text(title))
        .onHover { hover = $0 }
        .scaleEffect(hover ? 1.06 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
    }
}

/// The Tomatail tomato: a little red fruit with a green leaf.
struct TomatoGlyph: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(Color(red: 1, green: 0.27, blue: 0.23))
                    .frame(width: s * 0.86, height: s * 0.8)
                    .offset(y: s * 0.08)
                Capsule().fill(Color(red: 0.19, green: 0.82, blue: 0.35))
                    .frame(width: s * 0.5, height: s * 0.2)
                    .offset(y: -s * 0.34)
            }
            .frame(width: s, height: s)
        }
    }
}

// MARK: Settings

/// Durations, rounds and what starts by itself; and when pets go home.
private struct SettingsView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 10) {
            Segments(options: NotchModel.SettingsTab.allCases.map(\.title),
                     selected: NotchModel.SettingsTab.allCases.firstIndex(of: model.settingsTab) ?? 0, width: 92) { i in
                model.settingsTab = NotchModel.SettingsTab.allCases[i]
            }
            Group {
                switch model.settingsTab {
                case .pet: PetSettings(model: model)
                case .timer: TimerSettings(model: model)
                case .tray: TraySettings(model: model)
                }
            }
            .transition(.opacity)
            .id(model.settingsTab)
            Spacer(minLength: 0)
        }
        .animation(.easeInOut(duration: 0.18), value: model.settingsTab)
    }
}

/// Two columns of rows that share the width evenly.
private struct Columns<L: View, R: View>: View {
    @ViewBuilder let left: L
    @ViewBuilder let right: R

    var body: some View {
        HStack(alignment: .top, spacing: 2 * NotchStyle.margin) {
            VStack(spacing: 8) { left }.frame(maxWidth: .infinity)
            VStack(spacing: 8) { right }.frame(maxWidth: .infinity)
        }
    }
}

private struct PetSettings: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let a = model.app
        Columns {
            PickerRow(title: "Pet", options: PetKind.available.map { PetRoom.name(of: $0) },
                      selected: PetKind.available.firstIndex(of: a.pet) ?? 0, width: 74) { i in
                model.changeApp { $0.pet = PetKind.available[i] }
            }
            PickerRow(title: "Size", options: ["S", "M", "L"],
                      selected: AppSettings.Size.allCases.firstIndex(of: a.size) ?? 1, width: 30) { i in
                model.changeApp { $0.size = AppSettings.Size.allCases[i] }
            }
            PickerRow(title: "Speed", options: [String(localized: "Calm", comment: "Pet speed"), String(localized: "Normal", comment: "Pet speed"),
                                                 String(localized: "Lively", comment: "Pet speed")],
                      selected: AppSettings.Speed.allCases.firstIndex(of: a.speed) ?? 1, width: 52) { i in
                model.changeApp { $0.speed = AppSettings.Speed.allCases[i] }
            }
            PickerRow(title: "Home after", options: NotchModel.homeDelays.map { $0 == 0 ? "∞" : "\($0)" },
                      selected: NotchModel.homeDelays.firstIndex(of: model.homeDelay) ?? 1, width: 26) { i in
                model.homeDelay = NotchModel.homeDelays[i]
            }
            .help(Text("Minutes without attention before the pet goes home on its own", comment: "Tooltip on “Home after”"))
        } right: {
            ToggleRow(title: "Follows the pointer", on: a.followsCursor) { v in model.changeApp { $0.followsCursor = v } }
            ToggleRow(title: "Walks on windows", on: a.interactsWithWindows) { v in model.changeApp { $0.interactsWithWindows = v } }
            ToggleRow(title: "Visible on screen", on: a.isVisible) { v in model.changeApp { $0.isVisible = v } }
            if a.pet == .chameleon {
                ActionRow(title: "Exact chameleon colors", action: model.hasScreenAccess ? nil : "Allow") {
                    model.onRequestScreenAccess?()
                }
            } else {
                ActionRow(title: "Precise window tracking", action: model.hasAccessibility ? nil : "Allow") {
                    model.onRequestAccessibility?()
                }
            }
        }
    }
}

private struct TimerSettings: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let s = model.timer.settings
        Columns {
            StepperRow(title: "Focus", value: Int(s.focus / 60), minutes: true, range: 5...120, step: 5) { v in
                model.edit { $0.focus = Double(v) * 60 }
            }
            StepperRow(title: "Break", value: Int(s.shortBreak / 60), minutes: true, range: 1...30, step: 1) { v in
                model.edit { $0.shortBreak = Double(v) * 60 }
            }
            StepperRow(title: "Long break", value: Int(s.longBreak / 60), minutes: true, range: 5...60, step: 5) { v in
                model.edit { $0.longBreak = Double(v) * 60 }
            }
            StepperRow(title: "Rounds to long break", value: s.rounds, minutes: false, range: 2...8, step: 1) { v in
                model.edit { $0.rounds = v }
            }
        } right: {
            ToggleRow(title: "Breaks start on their own", on: s.autoStartBreaks) { v in model.edit { $0.autoStartBreaks = v } }
            ToggleRow(title: "Focus starts on its own", on: s.autoStartFocus) { v in model.edit { $0.autoStartFocus = v } }
            ToggleRow(title: "Sound when a phase ends", on: s.sound) { v in model.edit { $0.sound = v } }
            ToggleRow(title: "Pet sounds (soft snoring)", on: model.app.petSounds) { v in model.changeApp { $0.petSounds = v } }
        }
    }
}

private struct TraySettings: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let n = model.shelf.count
        Columns {
            ActionRow(title: n == 0 ? "The tray is empty" : "On the tray: \(n)", action: n == 0 ? nil : "Clear") {
                model.onClearTray?()
            }
            ActionRow(title: "Clipboard onto the pet", action: "Put") { model.onTakeClipboard?() }
        } right: {
            ToggleRow(title: "Remove after dragging out", on: model.removesAfterDragOut) { v in
                model.removesAfterDragOut = v
                model.onRemovesAfterDragOutChange?(v)
            }
            Text("Drop a file on the pet or into the notch. Hold ⌥ while dragging out to do the opposite.", comment: "Hint under the tray settings")
                .font(NotchStyle.rounded(11))
                .foregroundStyle(NotchStyle.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A title and a segmented picker.
private struct PickerRow: View {
    let title: LocalizedStringResource
    let options: [String]
    let selected: Int
    var width: CGFloat = 26
    let choose: (Int) -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(NotchStyle.rounded(12, .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 6)
            Segments(options: options, selected: selected, width: width, choose: choose)
        }
        .frame(height: 26)
    }
}

/// A title and a small button (or nothing when there's nothing to do).
private struct ActionRow: View {
    let title: LocalizedStringResource
    let action: LocalizedStringResource?
    let run: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(NotchStyle.rounded(12, .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 6)
            if let action {
                Button(action: run) {
                    Text(action)
                        .font(NotchStyle.rounded(11.5, .semibold))
                        .foregroundStyle(NotchStyle.focus)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(NotchStyle.focus.opacity(0.16)))
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(NotchStyle.shortBreak)
            }
        }
        .frame(height: 26)
    }
}

private struct StepperRow: View {
    let title: LocalizedStringResource
    let value: Int
    /// Shows the value as minutes ("25 min") rather than a bare number.
    let minutes: Bool
    let range: ClosedRange<Int>
    let step: Int
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(NotchStyle.rounded(12, .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 4)
            mini("minus") { set(max(range.lowerBound, value - step)) }
                .opacity(value <= range.lowerBound ? 0.35 : 1)
            Text(verbatim: minutes ? NotchStyle.minutes(Double(value) * 60) : "\(value)")
                .font(NotchStyle.rounded(12, .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 48)
                .contentTransition(.numericText())
            mini("plus") { set(min(range.upperBound, value + step)) }
                .opacity(value >= range.upperBound ? 0.35 : 1)
        }
        .frame(height: 26)
    }

    private func mini(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(Circle().fill(NotchStyle.fill))
        }
        .buttonStyle(.plain)
    }
}

private struct ToggleRow: View {
    let title: LocalizedStringResource
    let on: Bool
    let set: (Bool) -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(NotchStyle.rounded(12, .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Toggle(isOn: Binding(get: { on }, set: set)) { Text(title) }
                .toggleStyle(NotchSwitch())
                .labelsHidden()
        }
        .frame(height: 26)
    }
}

// MARK: Compact (closed, timer running)

/// The closed notch while the timer runs, like a Live Activity: a ring on
/// the left of the camera, the time on the right.
struct CompactTimer: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let t = model.timer
        let tint = NotchStyle.tint(t.phase)
        HStack(spacing: 0) {
            ZStack {
                Circle().stroke(NotchStyle.fill, lineWidth: 2.5)
                Circle().trim(from: 0, to: max(0.0001, 1 - t.progress(at: model.now)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if t.isPaused {
                    Image(systemName: "pause.fill").font(.system(size: 6, weight: .black)).foregroundStyle(tint)
                }
            }
            .frame(width: 15, height: 15)
            .frame(width: NotchModel.compactEar, alignment: .center)
            Spacer(minLength: model.notchSize.width)
            Text(NotchStyle.digits(t.remaining(at: model.now)))
                .font(NotchStyle.rounded(13.5, .semibold).monospacedDigit())
                .foregroundStyle(tint.opacity(t.isPaused ? 0.6 : 1))
                .contentTransition(.numericText(countsDown: true))
                .frame(width: NotchModel.compactEar, alignment: .center)
        }
        .frame(height: model.notchSize.height)
    }
}

/// A small switch drawn in SwiftUI (the AppKit one can't be tinted on a
/// black panel and doesn't show in rendered previews).
struct NotchSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Capsule()
            .fill(on ? NotchStyle.shortBreak : Color.white.opacity(0.16))
            .frame(width: 30, height: 18)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: on)
            .onTapGesture { configuration.isOn.toggle() }
    }
}

/// A compact segmented control in the notch's style.
struct Segments: View {
    let options: [String]
    let selected: Int
    var width: CGFloat = 26
    let choose: (Int) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i])
                    .font(NotchStyle.rounded(11, .semibold).monospacedDigit())
                    .foregroundStyle(i == selected ? .black : .white.opacity(0.7))
                    .frame(width: width, height: 20)
                    .background {
                        if i == selected {
                            Capsule().fill(NotchStyle.focus).matchedGeometryEffect(id: "sel", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { choose(i) }
            }
        }
        .padding(2)
        .background(Capsule().fill(NotchStyle.fill))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
    }
}

// MARK: Banner (a phase just ended)

/// The notch pops down with one line under the camera: a tomato for a
/// finished focus, a leaf-green dot for the end of a break.
struct BannerView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let tint = NotchStyle.tint(model.bannerPhase)
        VStack(spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            HStack(spacing: 8) {
                if model.bannerPhase == .focus {
                    TomatoGlyph().frame(width: 15, height: 15)
                        .symbolEffect(.bounce, value: model.bannerTitle)
                } else {
                    Circle().fill(tint).frame(width: 8, height: 8)
                }
                Text(model.bannerTitle)
                    .font(NotchStyle.rounded(13.5, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(height: 30)
        }
    }
}

private struct DropTarget: ViewModifier {
    @ObservedObject var model: NotchModel

    func body(content: Content) -> some View {
        if model.isPreview {
            content
        } else {
            content.onDrop(of: [.fileURL, .url, .image, .plainText, .data], delegate: NotchDropDelegate(model: model))
        }
    }
}

/// Takes files dropped on the open notch. Drags that started on the tray
/// itself are turned away (the tray already has them). Files are read from
/// the item providers, asynchronously, so apps that hand them over late
/// (Photos, Notes, Mail) work too; anything else falls back to the drag
/// pasteboard.
private struct NotchDropDelegate: DropDelegate {
    let model: NotchModel

    private var isOurs: Bool { TrayStore.isInternal(NSPasteboard(name: .drag)) }

    func validateDrop(info: DropInfo) -> Bool { !isOurs }

    func dropEntered(info: DropInfo) { model.dropTargeted = !isOurs }
    func dropExited(info: DropInfo) { model.dropTargeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: isOurs ? .forbidden : .copy) }

    func performDrop(info: DropInfo) -> Bool {
        model.dropTargeted = false
        guard !isOurs else { return false }
        let files = info.itemProviders(for: [.fileURL])
        if files.isEmpty {
            return model.onDrop?() ?? false
        }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                DispatchQueue.main.async {
                    if let url { model.onDropFile?(url) } else {
                        DebugLog.write("Notch drop: a file could not be read (\(error?.localizedDescription ?? "no URL"))")
                    }
                }
            }
        }
        return true
    }
}
