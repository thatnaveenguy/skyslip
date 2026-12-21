import AppKit
import DailyCore
import SwiftUI

/// ⌘F's field, over List: a magnifying glass, what's typed, and a reminder
/// that Esc puts it away. Drawn like the List | Cards switch.
struct SearchBar: View {
    @ObservedObject var model: NotchModel
    @Environment(\.isSnapshot) private var isSnapshot

    static let placeholder = "Search the week"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.muted)
            if isSnapshot {
                // ImageRenderer draws no AppKit views: the field as it looks
                Text(model.searchQuery.isEmpty ? Self.placeholder : model.searchQuery)
                    .font(Theme.body(14))
                    .foregroundStyle(model.searchQuery.isEmpty ? Theme.muted : Theme.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                SearchField(model: model)
                    .frame(maxWidth: .infinity)
            }
            Text("esc")
                .font(Theme.body(11, .medium))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 5)
                .frame(minHeight: 18)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Theme.border))
                .help("Esc closes the search")
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.segmentBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }
}

/// The text field itself: an AppKit one, so typing works as anywhere on the
/// Mac (accents, other alphabets' input methods, ⌥← and friends). It only
/// takes typing while the panel is pulled down, and the panel never
/// activates the app, so the app in front stays in front.
/// The keys the day uses (Esc, Return, ↑ and ↓, ⌘1–⌘9, ⌘C with nothing
/// selected) are taken before they get here (`NotchController.consumeWhileSearching`).
struct SearchField: NSViewRepresentable {
    @ObservedObject var model: NotchModel

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: model.searchQuery)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.textColor = NSColor(Theme.headline)
        field.placeholderAttributedString = NSAttributedString(
            string: SearchBar.placeholder,
            attributes: [.foregroundColor: NSColor(Theme.muted), .font: NSFont.systemFont(ofSize: 14)])
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search the week")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        model.searchField = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.model = model
        if model.searchField !== field { model.searchField = field }
        // Typed here, the model already has it; this is for a rebuilt view.
        if field.currentEditor() == nil, field.stringValue != model.searchQuery { field.stringValue = model.searchQuery }
        // ⌘F: the caret in the field, what's typed selected. Once it's in a
        // window: a field built hidden, as Cards switches to List, isn't yet.
        if context.coordinator.focus != model.searchFocus {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                context.coordinator.focus = model.searchFocus
                window.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: NotchModel
        /// The `searchFocus` last acted on.
        var focus = -1

        init(model: NotchModel) { self.model = model }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            model.setSearchQuery(field.stringValue)
        }
    }
}

/// What ⌘F found, in place of the day: List's own rows, from every day in the
/// feed, newest first, each with its section's colour and its day over it.
/// They behave as the day's rows do: a click opens one, ⌘1 to ⌘9 the first
/// nine, ↑ and ↓ step through them, ⌘C, drag out and right-click work on them.
struct WeekSearchList: View {
    @ObservedObject var model: NotchModel
    let results: [WeekSearch.Result]
    let query: String

    var body: some View {
        let text = TextSizing(model.textSize)
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.count(results.count)).kerning(0.6)
                .font(Theme.body(12, .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.bottom, 14)
            if results.isEmpty {
                Text("Nothing from the last week matches “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”. Search looks in headlines, gists and @handles.")
                    .font(Theme.body(text.points(14)))
                    .foregroundStyle(Theme.gist)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                let section = result.card.section
                ItemRow(model: model, item: result.card.item, colour: section.mark, panel: section.shades.first,
                        sizes: .list.scaled(model.textSize), shortcut: ListShortcut.number(forItemAt: index),
                        date: DayFormat.short(result.date))
                    .padding(.bottom, text.spacing(32))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    /// "12 RESULTS THIS WEEK"
    static func count(_ count: Int) -> String {
        switch count {
        case 0: "NO RESULTS THIS WEEK"
        case 1: "1 RESULT THIS WEEK"
        default: "\(count) RESULTS THIS WEEK"
        }
    }
}
