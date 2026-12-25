import AppKit
import DailyCore
import SwiftUI

/// The notes the app ships with: `WHATS_NEW.md`, which `scripts/bundle.sh`
/// copies into the bundle's Resources. Read and parsed the first time the
/// right-click menu asks, never at launch.
@MainActor
enum WhatsNewNotes {
    static let shipped: WhatsNew? = load()

    private static func load() -> WhatsNew? {
        var url = Bundle.main.url(forResource: "WHATS_NEW", withExtension: "md")
        #if DEBUG
        // `swift build` and `--snapshot` run outside a bundle: the repo's copy.
        if url == nil { url = repoRoot.appendingPathComponent("WHATS_NEW.md") }
        #endif
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        do {
            return try WhatsNew.parse(text)
        } catch {
            NSLog("couldn't read What's new: \(error)")
            return nil
        }
    }

    /// Every release, on GitHub: "All release notes ↗" and "+ N more ↗".
    static var allReleasesURL: URL? { repository?.appendingPathComponent("releases") }

    private static var repository: URL? {
        #if DEBUG
        // `--snapshot` runs outside a bundle, with no Info.plist: the repo's.
        if Product.repository == nil {
            let plist = repoRoot.appendingPathComponent("Support/Info.plist")
            let info = NSDictionary(contentsOf: plist)
            return (info?["DailyRepositoryURL"] as? String).flatMap(URL.init(string:))
        }
        #endif
        return Product.repository
    }

    #if DEBUG
    private static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    #endif
}

/// Where the sheet sits: over the poster in Cards (and the "Showing …" line
/// above it, if there is one), or over List, as tall as its notes up to the
/// panel's height.
struct WhatsNewLayer: View {
    @ObservedObject var model: NotchModel
    let sheet: WhatsNew.Sheet

    var body: some View {
        switch model.viewMode {
        case .cards:
            let waiting = model.showsWaitingLine ? NotchLayout.Cards.waitingLineHeight + NotchLayout.Cards.spacing : 0
            WhatsNewSheet(model: model, sheet: sheet, fills: true)
                .frame(width: Poster.size.width, height: Poster.size.height + waiting)
        case .list:
            let room = NotchLayout.size(for: .expanded, model: model).height - model.topInset
                - NotchLayout.Cards.navTop - NotchLayout.Cards.navHeight - NotchLayout.Cards.navBottom - 16
            ZStack(alignment: .top) {
                // The day dims under the notes, so none of it shows at their
                // edges, and a click on it puts the notes away.
                Color.black.opacity(0.82)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeWhatsNew() }
                    .accessibilityHidden(true)
                // As tall as the notes, or the panel's height with the notes scrolling.
                ViewThatFits(in: .vertical) {
                    WhatsNewSheet(model: model, sheet: sheet, fills: false)
                    WhatsNewSheet(model: model, sheet: sheet, fills: true)
                }
                .frame(maxHeight: room, alignment: .top)
                .padding(.horizontal, 16)
            }
        }
    }
}

/// What's new, inside the panel, never in a window: a heading, each version's
/// notes with an SF Symbol beside each, and at the foot "All release notes ↗"
/// and Got it. A sheet of several versions labels each one, newest first.
struct WhatsNewSheet: View {
    @ObservedObject var model: NotchModel
    let sheet: WhatsNew.Sheet
    /// Fill the room it's given, the notes scrolling inside it, rather than
    /// fitting them.
    let fills: Bool
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.snapshotListEnd) private var snapshotAtEnd

    static let ground = Color(hex: "#161B22")
    private static let fade: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: sheet.heading, titleColour: Theme.muted, closeColour: Theme.headline, close: model.closeWhatsNew)
                .padding(.bottom, 18)
            if fills {
                scrolling.frame(maxHeight: .infinity)
                    .padding(.bottom, 14)
            } else {
                notes.padding(.bottom, 18)
            }
            footer
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.ground))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
        // Clicks on the sheet stay on it: nothing under it opens or drags.
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sheet.heading)
    }

    /// The notes scroll between the heading and the foot, fading where there's more.
    @ViewBuilder private var scrolling: some View {
        if isSnapshot {
            // ImageRenderer draws nothing inside a ScrollView: the top of the
            // notes, or with `snapshotListEnd` their end, as if scrolled down.
            GeometryReader { space in
                notes.frame(width: space.size.width, height: space.size.height, alignment: snapshotAtEnd ? .bottom : .top)
                    .clipped()
                    .overlay(alignment: snapshotAtEnd ? .top : .bottom) { fadeOut(towards: snapshotAtEnd ? .top : .bottom) }
            }
        } else {
            ScrollView(.vertical) {
                // Room at the end so the last line clears the fade
                notes.padding(.bottom, Self.fade - 12).padding(.trailing, 8)
            }
            .padding(.trailing, -8)
            .overlay(alignment: .bottom) { fadeOut(towards: .bottom).allowsHitTesting(false) }
        }
    }

    private func fadeOut(towards edge: UnitPoint) -> some View {
        LinearGradient(colors: [Self.ground.opacity(0), Self.ground], startPoint: edge == .top ? .bottom : .top, endPoint: edge)
            .frame(height: Self.fade)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(sheet.releases, id: \.version) { release in
                VStack(alignment: .leading, spacing: 16) {
                    if sheet.since != nil {
                        HStack(spacing: 8) {
                            Text(release.version)
                                .font(Theme.heading(10, .semibold))
                                .kerning(0.8)
                                .foregroundStyle(Theme.muted)
                            Rectangle().fill(Theme.border).frame(height: 1)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Version \(release.version)")
                        .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                        row(item)
                    }
                }
            }
            if sheet.more > 0, let since = sheet.since {
                link("+ \(sheet.more) more since \(since) ↗", size: 13)
                    .padding(.leading, 38)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: WhatsNew.Item) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.headline)
                .frame(width: 24, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(Theme.body(15, .semibold))
                    .foregroundStyle(Theme.headline)
                Text(Self.inline(item.text))
                    .font(Theme.body(13.5))
                    .foregroundStyle(Theme.gist)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack {
            link("All release notes ↗", size: 12)
            Spacer()
            Button { model.closeWhatsNew() } label: {
                Text("Got it")
                    .font(Theme.body(12, .semibold))
                    .foregroundStyle(Theme.segmentBackground)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(Theme.headline))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func link(_ title: String, size: CGFloat) -> some View {
        if let url = WhatsNewNotes.allReleasesURL {
            Button { model.open(url) } label: {
                Text(title).underline().font(Theme.body(size)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .help(url.absoluteString)
        }
    }

    /// A note's line with its `code` and **bold** drawn, as on GitHub.
    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
