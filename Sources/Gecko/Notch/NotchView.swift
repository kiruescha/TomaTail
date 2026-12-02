import SwiftUI
import GeckoCore

/// The three looks of the notch.
enum NotchPhase: Equatable {
    /// Just the notch (a real one is left alone; a virtual one is not drawn).
    case rest
    /// The pointer arrived: the notch swells a little and eyes peek out.
    case peek
    /// The panel with the timer and the pets' room.
    case open
}

/// What the notch view shows. Owned by `NotchController`.
@MainActor
final class NotchModel: ObservableObject {
    @Published var phase: NotchPhase = .rest
    @Published var layout: NotchLayout
    /// Increments on every peek, so the eyes blink in again.
    @Published var peekCount = 0

    /// The open panel (points), the notch included.
    static let openSize = CGSize(width: 560, height: 190)

    init(layout: NotchLayout) { self.layout = layout }

    var notchSize: CGSize { CGSize(width: layout.notch.width, height: layout.notch.height) }

    /// Size of the black shape in each phase. `NotchShape` draws its outward
    /// top corners inside its frame, so they are added to the width.
    func shapeSize(_ p: NotchPhase) -> CGSize {
        let r = radii(p)
        switch p {
        case .rest: return CGSize(width: notchSize.width + 2 * r.top, height: notchSize.height)
        case .peek: return CGSize(width: notchSize.width + 2 * r.top + 2 * Self.peekEar, height: notchSize.height + 3)
        case .open: return Self.openSize
        }
    }

    /// Top (outward) and bottom corner radii: these values follow boring.notch
    /// and DynamicNotchKit, which match the real notch at rest.
    func radii(_ p: NotchPhase) -> (top: CGFloat, bottom: CGFloat) {
        switch p {
        case .rest: (6, 14)
        case .peek: (7, 15)
        case .open: (19, 24)
        }
    }

    /// How far the peeking notch reaches past the cutout on each side.
    static let peekEar: CGFloat = 26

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
            if phase == .open {
                OpenNotchContent(notchHeight: model.notchSize.height)
                    .padding(.horizontal, r.top + 14)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .transition(.notchContent)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(phase == .open ? 0.55 : 0), radius: 10, y: 3)
        // A real notch at rest is left alone (the shape would only add a
        // faint outline around the cutout); a virtual one isn't there at all.
        .opacity(phase == .rest ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(animation(for: phase), value: phase)
        .environment(\.colorScheme, .dark)
    }

    private func animation(for phase: NotchPhase) -> Animation {
        switch phase {
        case .open: Self.openSpring
        case .peek: Self.peekSpring
        case .rest: Self.closeSpring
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
        .padding(.leading, 22)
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

/// Stage 1 placeholder for the open notch: the layout the timer and the
/// pets' room will fill (stage 2 and 3).
private struct OpenNotchContent: View {
    let notchHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)  // the camera cutout
            HStack(alignment: .center, spacing: 22) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 6)
                    Circle().trim(from: 0, to: 0.0001).stroke(Color.red, lineWidth: 6)
                    Text("25:00")
                        .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .frame(width: 108, height: 108)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Pomodoro")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Таймер и комната питомцев появятся здесь")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                    HStack(spacing: 8) {
                        ForEach(["25/5", "50/10", "15/3"], id: \.self) { t in
                            Text(t)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Capsule().fill(Color.white.opacity(0.1)))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            Spacer(minLength: 0)
        }
    }
}
