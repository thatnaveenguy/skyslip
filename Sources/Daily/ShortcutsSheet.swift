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
                    column(groups, rowHeight: 21, spacing: 12)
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
                        let isSwitched = row.title == ShortcutList.openFromAnyApp
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Text(row.title)
                                    .font(Theme.body(13))
                                    .foregroundStyle(Theme.headline)
                                Spacer(minLength: 8)
                                ForEach(Array(row.keys.enumerated()), id: \.offset) { _, part in
                                    self.part(part)
                                }
                            }
                            .opacity(isSwitched && !model.opensWithControl ? 0.45 : 1)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(row.title): \(row.spokenKeys)")
                            if isSwitched { SheetSwitch(label: row.title, isOn: $model.opensWithControl) }
                        }
                        .lineLimit(1)
                        .frame(height: rowHeight)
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

/// A small switch in a sheet's row. Drawn here, as macOS's own is grey in a
/// panel that isn't its app's active window.
private struct SheetSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(isOn ? Theme.gist : Theme.border)
                .frame(width: 26, height: 16)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(isOn ? CoverSheetStyle.ground : Theme.muted).padding(2.5)
                }
                .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .hoverHint(isOn ? "Turn off" : "Turn on")
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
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
