import DailyCore
import SwiftUI

/// Every shortcut, over the day: from ? or Keyboard Shortcuts in the menu.
struct ShortcutsLayer: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        CoverLayer(model: model) { fills in
            CoverSheet(heading: "Keyboard Shortcuts", fills: fills, close: model.closeShortcutsSheet) {
                let groups = ShortcutList.groups(arrows: model.cardArrowKeys)
                switch model.viewMode {
                case .cards:
                    // One column, all of it in the poster's height
                    column(groups, rowHeight: 21, spacing: 14)
                case .list:
                    HStack(alignment: .top, spacing: 36) {
                        column(Array(groups.prefix(1)), rowHeight: 26, spacing: 18)
                        column(Array(groups.dropFirst()), rowHeight: 26, spacing: 18)
                    }
                }
            }
        }
    }

    private func column(_ groups: [ShortcutList.Group], rowHeight: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title)
                        .font(Theme.body(11, .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(height: 18, alignment: .top)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.rows, id: \.title) { row in
                        HStack(spacing: 4) {
                            Text(row.title)
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.headline)
                            Spacer(minLength: 8)
                            ForEach(Array(row.keys.enumerated()), id: \.offset) { _, part in
                                self.part(part)
                            }
                        }
                        .lineLimit(1)
                        .frame(height: rowHeight)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.title): \(row.spokenKeys)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func part(_ part: ShortcutList.Part) -> some View {
        switch part {
        case .key(let key): KeyCap(symbol: key, colour: Theme.gist)
        case .word(let word): Text(word).font(Theme.heading(11, .regular)).foregroundStyle(Theme.muted)
        }
    }
}

/// A key, drawn as an outlined cap: in the sheet, and under the poster in Cards.
struct KeyCap: View {
    let symbol: String
    var colour = Theme.muted

    var body: some View {
        Text(symbol)
            .font(Theme.heading(11, .regular))
            .foregroundStyle(colour)
            .padding(.horizontal, 3)
            .frame(minWidth: 18, minHeight: 18)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Theme.border))
    }
}
