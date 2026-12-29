import SwiftUI

/// Where a sheet that covers the day sits (What's New, Keyboard Shortcuts):
/// over the poster in Cards (and the "Showing …" line above it, if there is
/// one), or over List, as tall as what's in it up to the panel's height.
struct CoverLayer<Sheet: View>: View {
    @ObservedObject var model: NotchModel
    /// The sheet, told whether to fill the room it's given or fit its content.
    @ViewBuilder let sheet: (_ fills: Bool) -> Sheet

    var body: some View {
        switch model.viewMode {
        case .cards:
            let waiting = model.showsWaitingLine ? NotchLayout.Cards.waitingLineHeight + NotchLayout.Cards.spacing : 0
            sheet(true)
                .frame(width: Poster.size.width, height: Poster.size.height + waiting)
        case .list:
            let room = NotchLayout.size(for: .expanded, model: model).height - model.topInset
                - NotchLayout.Cards.navTop - NotchLayout.Cards.navHeight - NotchLayout.Cards.navBottom - 16
            ZStack(alignment: .top) {
                // The day dims under the sheet, so none of it shows at its
                // edges, and a click on it puts the sheet away.
                Color.black.opacity(0.82)
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeCover() }
                    .accessibilityHidden(true)
                // As tall as its content, or the panel's height with it scrolling.
                ViewThatFits(in: .vertical) {
                    sheet(false)
                    sheet(true)
                }
                .frame(maxHeight: room, alignment: .top)
                .padding(.horizontal, 16)
            }
        }
    }
}

enum CoverSheetStyle {
    static let ground = Color(hex: "#161B22")
}

/// A sheet over the day: its heading and × at the top, then its content. With a
/// `subheading`, the heading is a title of its own size over it.
struct CoverSheet<Content: View>: View {
    let heading: String
    var subheading: String?
    /// Fill the room it's given, rather than fitting the content.
    let fills: Bool
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            content
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(CoverSheetStyle.ground))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
        // Clicks on the sheet stay on it: nothing under it opens or drags.
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel(heading)
    }

    @ViewBuilder private var header: some View {
        if let subheading {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(heading).font(Theme.body(17, .semibold)).foregroundStyle(Theme.headline)
                    Text(subheading).font(Theme.body(12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                SheetCloseButton(colour: Theme.headline, action: close)
                    .padding(.top, -4)
            }
            .padding(.bottom, 14)
        } else {
            SheetHeader(title: heading, titleColour: Theme.muted, closeColour: Theme.headline, close: close)
                .padding(.bottom, 18)
        }
    }
}

/// A cover's notes, between its heading and its foot: as tall as they are, or
/// scrolling in the room there is, fading where there's more.
struct CoverNotes<Notes: View>: View {
    let fills: Bool
    @ViewBuilder let notes: Notes
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.snapshotListEnd) private var snapshotAtEnd

    private static var fade: CGFloat { 36 }

    var body: some View {
        if fills {
            scrolling.frame(maxHeight: .infinity)
                .padding(.bottom, 14)
        } else {
            notes.padding(.bottom, 18)
        }
    }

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
        LinearGradient(colors: [CoverSheetStyle.ground.opacity(0), CoverSheetStyle.ground], startPoint: edge == .top ? .bottom : .top, endPoint: edge)
            .frame(height: Self.fade)
    }
}
