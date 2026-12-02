// Adapted from DynamicNotchKit's NotchShape (https://github.com/MrKai77/DynamicNotchKit),
// Copyright (c) 2025 Kai Azim, MIT License. See ThirdPartyNotices.md.

import SwiftUI

/// The notch outline: a flat top with the top corners curving *outward*
/// (so it flows into the menu bar, like the real notch), and rounded bottom
/// corners. Both radii animate, so the corners reshape as the notch grows.
struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let t = topCornerRadius, b = min(bottomCornerRadius, rect.height / 2, max(0, rect.width / 2 - t))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t), control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY), control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b), control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

extension AnyTransition {
    /// Content of the opening notch: comes out of a blur, growing down from
    /// the top (the way DynamicNotchKit and NotchNook reveal it).
    static var notchContent: AnyTransition {
        .modifier(active: NotchContentReveal(amount: 1), identity: NotchContentReveal(amount: 0))
    }
}

private struct NotchContentReveal: ViewModifier {
    var amount: CGFloat
    func body(content: Content) -> some View {
        content
            .blur(radius: 10 * amount)
            .scaleEffect(x: 1 - 0.1 * amount, y: 1 - 0.4 * amount, anchor: .top)
            .opacity(1 - amount)
    }
}
