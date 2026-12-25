import AppKit
import DailyCore
import SwiftUI

/// ⌘F's field, over List: a magnifying glass, what's typed, the section it's
/// searching, and a reminder that Esc puts it away. Drawn like the List | Cards switch.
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
            SearchSectionButton(model: model)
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

/// "All sections ⌄" at the field's end: a menu of the week's sections, to see
/// only one. With one chosen it's named here, with its dot, as its bullets are.
struct SearchSectionButton: View {
    @ObservedObject var model: NotchModel
    @State private var isHovered = false
    @State private var frame = CGRect.zero

    var body: some View {
        let section = model.searchSection
        Button { SearchSectionMenu.show(model: model, under: frame) } label: {
            HStack(spacing: 6) {
                if let section, let mark = model.searchSectionMark {
                    Circle().fill(Theme.dark(mark)).frame(width: 6, height: 6)
                    Text(WeekSearch.name(ofSection: section))
                } else {
                    Text("All sections")
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(Theme.body(12))
            .foregroundStyle(section == nil ? Theme.muted : Theme.headline)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isHovered ? Theme.segmentOn : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { frame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, new in frame = new }
            }
        }
        .help("Show only one section")
        .accessibilityLabel("Section")
        .accessibilityValue(section.map(WeekSearch.name(ofSection:)) ?? "All sections")
    }
}

/// The menu "All sections ⌄" opens: every section of the week with its dot and
/// how many items it has, the chosen one ticked. An `NSMenu`, as "+N more" on a
/// card is (`LinksMenu`), built when it opens.
@MainActor
enum SearchSectionMenu {
    static func show(model: NotchModel, under button: CGRect) {
        guard let feed = model.feed, let view = model.searchField?.window?.contentView else { return }
        let menu = NSMenu()
        // Dark on any Mac, as the panel it opens over is.
        menu.appearance = NSAppearance(named: .darkAqua)
        Target.shared.model = model
        let sections = WeekSearch.sections(in: feed)
        func add(_ title: String, heading: String?, mark: String?, count: Int) {
            let item = NSMenuItem(title: title, action: #selector(Target.choose(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = heading
            item.state = heading == model.searchSection ? .on : .off
            item.badge = NSMenuItemBadge(string: "\(count)")
            item.image = mark.map(dot)
            menu.addItem(item)
        }
        add("All sections", heading: nil, mark: nil, count: sections.reduce(0) { $0 + $1.count })
        menu.addItem(.separator())
        for section in sections { add(section.name, heading: section.heading, mark: section.mark, count: section.count) }
        DebugHooks.log("sectionMenu open count=\(sections.count)")
        // Under the field, its right edge in line with the button's. SwiftUI
        // counts down from the top.
        let y = button.maxY + 9
        menu.popUp(positioning: nil, at: NSPoint(x: button.maxX - menu.size.width, y: view.isFlipped ? y : view.bounds.height - y), in: view)
    }

    private static func dot(_ hex: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor(Color(hex: hex)).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    @MainActor final class Target: NSObject {
        static let shared = Target()
        weak var model: NotchModel?

        @objc func choose(_ sender: NSMenuItem) {
            model?.setSearchSection(sender.representedObject as? String)
        }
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
/// Only the first few rows are here: the later ones go under them as the List
/// nears them (`ListDocument`), so a keystroke doesn't wait for the whole week.
struct WeekSearchList: View {
    @ObservedObject var model: NotchModel
    let results: [WeekSearch.Result]
    let query: String
    /// How many of the results are built here. All of them in a snapshot.
    var builtTogether = ListGrowth.first

    var body: some View {
        let text = TextSizing(model.textSize)
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.count(results.count)).kerning(0.6)
                .font(Theme.body(12, .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.bottom, 14)
                .padding(.horizontal, Self.margin)
            if results.isEmpty {
                Text("Nothing from the last week matches “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”\(model.searchSection.map { " in \(WeekSearch.name(ofSection: $0))" } ?? ""). Search looks in headlines, gists and @handles.")
                    .font(Theme.body(text.points(14)))
                    .foregroundStyle(Theme.gist)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Self.margin)
                    .padding(.bottom, Self.end)
            }
            ForEach(Array(results.prefix(builtTogether).enumerated()), id: \.element.id) { index, _ in
                WeekSearchRow(model: model, results: results, index: index, textSize: model.textSize)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Left and right of the List, and under its last row.
    fileprivate static let margin: CGFloat = 24, end: CGFloat = 20

    /// "12 RESULTS THIS WEEK"
    static func count(_ count: Int) -> String {
        switch count {
        case 0: "NO RESULTS THIS WEEK"
        case 1: "1 RESULT THIS WEEK"
        default: "\(count) RESULTS THIS WEEK"
        }
    }
}

/// One of ⌘F's results, with the room around it.
struct WeekSearchRow: View {
    let model: NotchModel
    let results: [WeekSearch.Result]
    let index: Int
    let textSize: TextSize

    var body: some View {
        let result = results[index], section = result.card.section
        ItemRow(model: model, item: result.card.item, colour: section.mark, panel: section.shades.first,
                sizes: .list.scaled(textSize), shortcut: ListShortcut.number(forItemAt: index),
                date: DayFormat.short(result.date), reportsFrame: index < ListGrowth.first)
            // A view of its own per result: one row's place taken by another's isn't that row changing
            .id(result.id)
            .padding(.horizontal, WeekSearchList.margin)
            .padding(.bottom, Self.spacing(textSize) + (index == results.count - 1 ? WeekSearchList.end : 0))
    }

    /// The room under a result.
    private static func spacing(_ size: TextSize) -> CGFloat { TextSizing(size).spacing(32) }

    /// Where the item itself is, in the row it was built in.
    static func item(in row: CGRect, isLast: Bool, textSize: TextSize) -> CGRect {
        CGRect(x: row.minX + WeekSearchList.margin, y: row.minY, width: row.width - 2 * WeekSearchList.margin,
               height: row.height - spacing(textSize) - (isLast ? WeekSearchList.end : 0))
    }
}
