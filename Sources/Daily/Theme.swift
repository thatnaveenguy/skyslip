import AppKit
import DailyCore
import SwiftUI

/// The blog's dark theme, so the notch reads like the Daily page.
enum Theme {
    static let headline = Color(hex: "#F0F6FC")
    static let gist = Color(hex: "#C9D1D9")
    static let muted = Color(hex: "#8B949E")
    static let border = Color(hex: "#30363D")
    static let segmentBackground = Color(hex: "#0D1117")
    static let segmentOn = Color(hex: "#21262D")
    static let unreadDot = Color(hex: "#F06A24")
    static let copiedGreen = Color(hex: "#3FB950")

    /// The blog's headings used to be `"Inter UI", sans-serif` with no font
    /// shipped, so a Mac without Inter UI showed the browser's sans-serif:
    /// Helvetica. The pill, the card labels, the card number and the key hints
    /// are still set that way. The blog ships Inter now, and List has moved to
    /// the system font (`ItemSizes`), the closest face a Mac has.
    /// Asked for by name: listing every installed family to look for it took
    /// 75 to 95 ms, during the first pill's animation.
    private static let headingFamily: String = {
        NSFont(name: "Inter UI", size: 12) != nil ? "Inter UI" : "Helvetica"
    }()

    static func heading(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .custom(headingFamily, size: size).weight(weight)
    }

    static func body(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// A section colour as the blog shows it in dark mode (mixed 86% with black).
    static func dark(_ hex: String) -> Color {
        Color(RGB(hex: hex).mixedWithBlack(keeping: RGB.darkModeMix))
    }
}

/// True while rendering `--snapshot` PNGs. ImageRenderer draws nothing inside a
/// ScrollView, so List lays out flat then.
private struct SnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

/// True while a card is drawn as the picture a drag out carries
/// (`PosterPicture`): the card as it looks at rest, without its Copy icon, a
/// sheet over it or the fade it has while being dragged.
private struct PictureKey: EnvironmentKey {
    static let defaultValue = false
}

/// A snapshot of the List's end instead of its start, where the prompts are.
private struct SnapshotListEndKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }

    var isPicture: Bool {
        get { self[PictureKey.self] }
        set { self[PictureKey.self] = newValue }
    }

    var snapshotListEnd: Bool {
        get { self[SnapshotListEndKey.self] }
        set { self[SnapshotListEndKey.self] = newValue }
    }
}

extension Color {
    init(hex: String) { self.init(RGB(hex: hex)) }

    init(_ rgb: RGB) { self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1) }
}

/// A rectangle with rounded bottom corners: the notch, grown.
struct NotchShape: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous).path(in: rect)
    }
}

extension Animation {
    /// The panel growing out of the notch, and between List and Cards: a spring
    /// with a little life in it, as the Dynamic Island has.
    static let panelOpen = Animation.spring(response: 0.38, dampingFraction: 0.82)
    /// The panel going back to the pill or the notch: quicker than opening, and
    /// with no overshoot, as the reader has already moved on.
    static let panelClose = Animation.spring(response: 0.28, dampingFraction: 1)
    /// With Reduce Motion on: things cross-fade in place instead of growing,
    /// sliding or springing.
    static let reducedMotion = Animation.easeOut(duration: 0.2)
    /// A press: shown at once, with a strong ease-out so it lands quickly.
    static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
}
