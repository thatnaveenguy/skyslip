import SwiftUI

/// The bookmark beside Copy, filled on a bookmarked post. Adding one fills it
/// from the bottom with a small bump; removing one drains it, a little quicker,
/// with a small dip, so the two don't look alike. With Reduce Motion it
/// cross-fades. Give it the post's `id`, so it doesn't fill or drain when
/// another post takes its place.
struct BookmarkIcon: View {
    let isOn: Bool
    let size: CGFloat
    let outline: Color
    let fill: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let peak = reduceMotion ? 1 : isOn ? 1.25 : 0.85
        ZStack {
            Image(systemName: "bookmark")
                .foregroundStyle(outline)
                // There until it's covered, and back at once to drain over
                .opacity(isOn ? 0 : 1)
                .animation(isOn ? .linear(duration: 0.05).delay(0.15) : nil, value: isOn)
            Image(systemName: "bookmark.fill")
                .foregroundStyle(fill)
                .mask {
                    Rectangle().scaleEffect(y: isOn || reduceMotion ? 1 : 0, anchor: .bottom)
                }
                .opacity(isOn || !reduceMotion ? 1 : 0)
                .animation(isOn ? .bookmarkFill : .bookmarkDrain, value: isOn)
        }
        .font(.system(size: size, weight: .medium))
        .keyframeAnimator(initialValue: 1.0, trigger: isOn) { icon, scale in
            icon.scaleEffect(scale)
        } keyframes: { _ in
            CubicKeyframe(peak, duration: 0.1)
            CubicKeyframe(1, duration: 0.14)
        }
    }
}

/// The ribbon hanging from the top of a bookmarked card, which says it's
/// bookmarked when you come back to it: a card has no others beside it to
/// compare its icon with. It drops in and is pulled back up, quicker; with
/// Reduce Motion it fades. Off, it waits above the card, whose edge cuts it off.
struct CardRibbon: View {
    let isOn: Bool
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Above the card's edge even when it's down, for the drop's small overshoot.
    private static let spare: CGFloat = 10
    private static let length: CGFloat = 46

    var body: some View {
        Ribbon()
            .fill(colour)
            .frame(width: 15, height: Self.length)
            .offset(y: isOn || reduceMotion ? -Self.spare : -Self.length - Self.spare)
            .opacity(isOn || !reduceMotion ? 1 : 0)
            .animation(isOn ? (reduceMotion ? .bookmarkFill : .ribbonDrop) : .bookmarkDrain, value: isOn)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Ribbon: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: rect.origin)
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 6.5))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}

private extension Animation {
    static let bookmarkFill = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.24)
    static let bookmarkDrain = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    /// Past its place a little, then back
    static let ribbonDrop = Animation.timingCurve(0.3, 1.45, 0.5, 1, duration: 0.34)
}
