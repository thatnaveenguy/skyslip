import AppKit
import DailyCore
import SwiftUI

/// The search box, always over List: a magnifying glass, what's typed, the
/// section it's searching, and the key that opens it, or once open, leaves it.
/// Drawn like the List | Cards switch. Bookmarks has the same one, for searching only them.
///
/// Until a click, ⌘F or / opens the search it's only a picture of a field. A real
/// one could take the keyboard as the panel opens, and with it the day's keys
/// (T, B, V, ?, /, ← and →).
struct SearchBar: View {
    @ObservedObject var model: NotchModel
    @Environment(\.isSnapshot) private var isSnapshot

    static func placeholder(_ scope: WeekSearch.Scope) -> String {
        scope == .bookmarks ? "Search bookmarks" : "Search the news and bookmarks"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.muted)
            if isSnapshot || !model.isSearching {
                // At rest, and in snapshots, as ImageRenderer draws no AppKit views: the field as it looks
                Text(model.searchQuery.isEmpty ? Self.placeholder(model.searchScope) : model.searchQuery)
                    .font(Theme.body(14))
                    .foregroundStyle(model.searchQuery.isEmpty ? Theme.muted : Theme.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.startSearch() }
            } else {
                SearchField(model: model)
                    .frame(maxWidth: .infinity)
            }
            SearchSectionButton(model: model)
            Text(model.isSearching ? "esc" : "⌘F")
                .font(Theme.body(11, .medium))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 5)
                .frame(minHeight: 18)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Theme.border))
                .hoverHint(keyHelp)
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.segmentBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
        .contentShape(Rectangle())
        // A click anywhere in it but its section menu. Once open, clicks are the field's.
        .gesture(TapGesture().onEnded { model.startSearch() }, including: model.isSearching ? .subviews : .all)
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private var keyHelp: String {
        guard model.isSearching else { return "⌘F or / searches from List or Cards" }
        return model.isSearchBlank ? "Esc closes the day" : "Esc goes back to the day"
    }
}

/// "All sections ⌄" at the field's end: a menu of the feed's sections, to see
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
        .hoverHint("Show only one section")
        .accessibilityLabel("Section")
        .accessibilityValue(section.map(WeekSearch.name(ofSection:)) ?? "All sections")
    }
}

/// The menu "All sections ⌄" opens: every section in the feed (or in
/// Bookmarks, of the bookmarks) with its dot and
/// how many items it has, the chosen one ticked. An `NSMenu`, as "+N more" on a
/// card is (`LinksMenu`), built when it opens.
@MainActor
enum SearchSectionMenu {
    static func show(model: NotchModel, under button: CGRect) {
        // There's no field until the search opens
        guard let view = (model.searchField?.window ?? model.listScrollView?.window)?.contentView else { return }
        let menu = NSMenu()
        // Dark on any Mac, as the panel it opens over is.
        menu.appearance = NSAppearance(named: .darkAqua)
        Target.shared.model = model
        let sections = model.searchSections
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

/// A text field that says when it's in a window, where it can take the caret.
private final class QueryField: NSTextField {
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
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
        let field = QueryField(string: model.searchQuery)
        field.onWindow = { [weak field, weak coordinator = context.coordinator] in
            if let field { coordinator?.focusIfAsked(field) }
        }
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.textColor = NSColor(Theme.headline)
        field.placeholderAttributedString = NSAttributedString(
            string: SearchBar.placeholder(model.searchScope),
            attributes: [.foregroundColor: NSColor(Theme.muted), .font: NSFont.systemFont(ofSize: 14)])
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        field.setAccessibilityLabel(SearchBar.placeholder(model.searchScope))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        model.searchFieldMade(field)
        return field
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.model.searchFieldRemoved(field)
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.model = model
        if model.searchField !== field { model.searchField = field }
        // Typed here, the model already has it; this is for a rebuilt view.
        if field.currentEditor() == nil, field.stringValue != model.searchQuery { field.stringValue = model.searchQuery }
        context.coordinator.focusIfAsked(field)
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: NotchModel
        /// The `searchFocus` last acted on.
        var focus = -1

        init(model: NotchModel) { self.model = model }

        /// ⌘F: the caret in the field, what's typed selected. Once it's in a
        /// window: a new field isn't always yet, and one built hidden, as Cards
        /// switches to List, isn't for longer. Left to the next update, that was
        /// the first key's, and the second key replaced it.
        func focusIfAsked(_ field: NSTextField) {
            guard focus != model.searchFocus else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, let window = field.window, self.focus != self.model.searchFocus else { return }
                self.focus = self.model.searchFocus
                window.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
            }
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            model.setSearchQuery(field.stringValue)
        }
    }
}

/// What ⌘F found, in place of the day, or the bookmarks: List's own rows, from
/// any day, each with its section's colour and its day over it. Closest match
/// first, or with nothing typed newest first, the bookmarks under a label for
/// each month. They behave as the day's rows do: a click opens one, ⌘1 to ⌘9 the
/// first nine, ↑ and ↓ step through them, ⌘C, ⌘D, drag out and right-click work on them.
///
/// Like the rows, it doesn't watch the model, which would go through every
/// result on each change to it: what it reads there has to be in `key`.
struct WeekSearchList: View {
    let model: NotchModel
    let results: [WeekSearch.Result]
    let query: String
    let key: DailyList.ContentKey

    private var isBookmarks: Bool { model.searchScope == .bookmarks }
    private var isNarrowed: Bool { model.searchSection != nil || !typed.isEmpty }
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let text = model.textSize
        let shown = Array(results.prefix(model.resultLimit).enumerated())
        let groups = groups(of: shown.map(\.element))
        VStack(alignment: .leading, spacing: 0) {
            // With no bookmarks at all, `NoBookmarks` says so instead
            if !model.hasNothingBookmarked {
                if isNarrowed {
                    label(header)
                        .padding(.bottom, 14)
                }
                if results.isEmpty { empty(text) }
                if !mended.isEmpty {
                    note("No exact match for “\(typed)”. Showing \(mended.map { "“\($0)”" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).", text)
                        .padding(.bottom, text.spacing(24))
                }
            }
            ForEach(shown, id: \.element.id) { index, result in
                if let group = groups[index] {
                    label(group.uppercased())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, index == 0 ? 0 : 13)
                        .padding(.bottom, 14)
                        // Where ↑ and ↓ bring the group's first bookmark to, label and all
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: ListLabelTopsKey.self, value: [group: proxy.frame(in: .named(ListItemFramesKey.space)).minY])
                            }
                        }
                }
                let section = result.card.section
                ItemRow(model: model, item: result.card.item, colour: section.mark, panel: section.shades.first,
                        sizes: .list.scaled(model.textSize), shortcut: ListShortcut.number(forItemAt: index),
                        date: DayFormat.short(result.date, asOf: model.feed?.latest.date ?? result.date),
                        highlight: result.highlight, marksBookmarked: !isBookmarks)
                    .padding(.bottom, text.spacing(32))
            }
            if results.count > shown.count {
                Button { model.showMoreResults() } label: {
                    Text("Show more")
                        .font(Theme.body(13, .semibold))
                        .foregroundStyle(Theme.headline)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    private func label(_ title: String) -> some View {
        Text(title).kerning(0.6)
            .font(Theme.body(12, .semibold))
            .foregroundStyle(Theme.muted)
    }

    /// With nothing typed in Bookmarks, the label over each first bookmark of
    /// this week, this month and each month before, by its place.
    private func groups(of shown: [WeekSearch.Result]) -> [Int: String] {
        guard isBookmarks, !isNarrowed, let feed = model.feed else { return [:] }
        var groups: [Int: String] = [:], last: String?
        for (index, result) in shown.enumerated() {
            let group = Bookmarks.group(of: result.date, in: feed)
            if group != last { groups[index] = group }
            last = group
        }
        return groups
    }

    /// "12 RESULTS", for what's typed or a section alone. In Bookmarks, "2 OF 8 BOOKMARKS".
    private var header: String {
        if isBookmarks {
            let all = model.bookmarks.all.count
            let count = results.filter { model.isBookmarked($0.card.item) }.count
            return "\(count) OF \(all) BOOKMARK\(all == 1 ? "" : "S")"
        }
        return results.isEmpty ? "NO RESULTS" : results.count == 1 ? "1 RESULT" : "\(results.count) RESULTS"
    }

    @ViewBuilder private func empty(_ text: TextSize) -> some View {
        let section = model.searchSection.map { " in \(WeekSearch.name(ofSection: $0))" } ?? ""
        if isBookmarks {
            note(typed.isEmpty ? "No bookmarks\(section)." : "None of your bookmarks match “\(typed)”\(section). Search looks in headlines, gists and @handles.", text)
        } else {
            note("Nothing in the news or your bookmarks matches “\(typed)”\(section). Search looks in headlines, gists and @handles.", text)
        }
    }

    /// The spellings the results are for, when what's typed has a typo.
    private var mended: [String] {
        var seen = Set<String>()
        return results.compactMap(\.mended).filter { seen.insert($0).inserted }
    }

    private func note(_ words: String, _ text: TextSize) -> some View {
        Text(words)
            .font(Theme.body(text.points(14)))
            .foregroundStyle(Theme.gist)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Bookmarks before anything is kept: how to keep one, in the middle of the
/// space under the field.
struct NoBookmarks: View {
    let textSize: TextSize

    var body: some View {
        VStack(spacing: 4) {
            Text("Nothing bookmarked yet")
                .font(Theme.body(textSize.points(16), .semibold))
                .foregroundStyle(Theme.headline)
            Text("Point at a post and click \(Image(systemName: "bookmark")), or press ⌘D. Bookmarks stay here until you remove them.")
                .font(Theme.body(textSize.points(14)))
                .foregroundStyle(Theme.gist)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
