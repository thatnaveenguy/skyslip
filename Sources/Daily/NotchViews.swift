import AppKit
import DailyCore
import SwiftUI

/// Everything drawn in the panel: a black shape that grows out of the notch
/// (or a rounded floating popover under the menu bar icon in Menu Bar mode),
/// with the current mode's content inside.
struct NotchRootView: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The mode on screen before the latest change, to tell opening from closing.
    @State private var shownMode: NotchMode?

    var body: some View {
        Group {
            if model.placement == .menuBar {
                menuBarBody
            } else {
                notchBody
            }
        }
        .id(model.renderToken)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.placement == .menuBar ? .topTrailing : .top)
        .background(MotionProbe(openings: model.watchedOpenings, model: model).animation(modeAnimation, value: model.watchedOpenings))
        .animation(modeAnimation, value: model.mode)
        // List and Cards are different sizes: the shape springs between them as it
        // does between modes, and when the "Showing …" line comes or goes.
        .animation(reduceMotion ? .reducedMotion : .panelOpen, value: model.viewMode)
        .animation(reduceMotion ? nil : .panelOpen, value: model.showsWaitingLine)
        // Outside `.animation(..., value: model.mode)` so hiding/restoring the
        // settled hidden shape behind the physical notch snaps without fading.
        .opacity(model.placement == .notch && model.isHiddenSettled ? 0 : 1)
        .onChange(of: model.mode, initial: true) { _, mode in shownMode = mode }
        .environment(\.openURL, OpenURLAction { url in
            model.open(url)
            return .handled
        })
        .contextMenu { NotchMenu(model: model) }
    }

    /// Opening springs out of the notch; closing is quicker and doesn't
    /// overshoot. With Reduce Motion, each shape cross-fades in at its size.
    private var modeAnimation: Animation {
        if reduceMotion { return .reducedMotion }
        return PanelMotion.isClosing(from: shownMode, to: model.mode) ? .panelClose : .panelOpen
    }

    /// With Reduce Motion, each mode and view is its own shape, so changing
    /// one cross-fades the panel at its new size rather than growing it.
    private var shapeIdentity: String {
        reduceMotion ? "\(model.mode)-\(model.viewMode)" : ""
    }

    private var notchBody: some View {
        let size = model.mode == .hidden
            ? CGSize(width: model.geometry.notchWidth, height: model.geometry.notchHeight)
            : NotchLayout.size(for: model.mode, model: model)
        let radius = NotchLayout.cornerRadius(for: model.mode, placement: .notch)
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
        return ZStack(alignment: .top) {
            if model.mode != .hidden || model.geometry.hasNotch {
                shape.fill(Color.black)
            }
            content
                .transition(.opacity.animation(.easeOut(duration: 0.15)))
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // Over the foot of the panel, as the List's own foot runs past it
        .overlay(alignment: .bottom) { TextSizeLimitLayer(model: model) }
        .clipShape(shape)
        .id(shapeIdentity)
        .transition(.opacity)
    }

    @ViewBuilder
    private var menuBarBody: some View {
        if model.mode == .peek || model.mode == .expanded {
            let size = NotchLayout.size(for: model.mode, model: model)
            let radius = NotchLayout.cornerRadius(for: model.mode, placement: .menuBar)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            ZStack(alignment: .top) {
                shape.fill(Color.black)
                content
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            // Over the foot of the panel, as the List's own foot runs past it
            .overlay(alignment: .bottom) { TextSizeLimitLayer(model: model) }
            .clipShape(shape)
            .overlay(shape.stroke(Theme.border, lineWidth: 1))
            // Open, the panel fits List and Cards both; each sits where it
            // would in a panel its own size.
            .offset(x: -model.menuBarShapeInset)
            .id(shapeIdentity)
            .transition(.opacity)
        }
    }

    @ViewBuilder private var content: some View {
        if let feed = model.feed {
            switch model.mode {
            case .hidden: Color.clear
            case .pill: PillView(model: model, day: feed.latest)
            case .peek: PeekView(model: model, day: feed.latest)
            case .expanded:
                if let day = model.day { ExpandedView(model: model, feed: feed, day: day) }
            }
        }
    }
}

/// Draws nothing: it's animated along with an opening NotchController watches,
/// and tells the model how far that got. Outside the views `renderToken`
/// rebuilds, so a rebuild can't make a stalled animation look finished.
private struct MotionProbe: View, Animatable {
    var openings: Double
    let model: NotchModel

    nonisolated var animatableData: Double {
        get { openings }
        set { openings = newValue }
    }

    var body: some View {
        let _ = model.shownOpenings = openings
        Color.clear
    }
}

/// Right-click anywhere on the panel (or on the menu bar icon in Menu Bar mode).
/// The app has no Dock icon, so this is where Quit lives.
struct NotchMenu: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        // ⌘F, shown here so it can be found: the menu's own copy of the key
        // only works while the menu is open.
        if model.feed != nil {
            Button("Search the News") { model.searchTheNews() }
                .keyboardShortcut("f")
            Button("Bookmarks") { model.showBookmarks() }
                .keyboardShortcut("b", modifiers: [])
            Divider()
        }
        Toggle("Open at Login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
        NaturalArrowKeysToggle(model: model)
        Button(model.movePlacementTitle) {
            model.setPlacement(model.placement == .menuBar ? .notch : .menuBar)
        }
        TextSizePicker(model: model)
        Divider()
        let updates = model.updates.flatMap { $0.isRunning ? $0 : nil }
        let hasNotes = model.whatsNewSheet != nil
        if let updates {
            UpdatesMenuItems(model: model, updates: updates)
        }
        if hasNotes {
            Button("What’s New in \(Product.name)") { model.showWhatsNew() }
        }
        if updates != nil || hasNotes { Divider() }
        Button("About \(Product.name)") { model.showAbout() }
        if model.feed != nil {
            Button("Keyboard Shortcuts") { model.showShortcutsSheet() }
                .keyboardShortcut("?", modifiers: [])
        }
        if Product.repository != nil {
            Button("Report a Bug") { model.reportBug() }
        }
        Divider()
        Button("Quit \(Product.name)") { NSApp.terminate(nil) }
    }
}

/// "Natural Arrow Keys", ticked by default: ↑ shows what's next in Cards and
/// List, as a finger pushes a feed up. Unticked, ↓ does. Worded like the Mac's
/// "Natural scrolling".
struct NaturalArrowKeysToggle: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        Toggle(CardArrowKeys.menuTitle, isOn: Binding(
            get: { model.cardArrowKeys == .upForNext },
            set: { model.cardArrowKeys = $0 ? .upForNext : .downForNext }
        ))
    }
}

/// "List Text Size ›" with Large, Medium and Small, the one in use ticked.
/// ⌘+ and ⌘− step through them while List is open.
struct TextSizePicker: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        Picker(TextSize.menuTitle, selection: $model.textSize) {
            ForEach(TextSize.menuOrder, id: \.self) { size in
                Text(size.title).tag(size)
            }
        }
        .pickerStyle(.menu)
    }
}

/// "Check for Updates", or "Update to X" once a check has found a version, and
/// "Automatic Updates", ticked while they install by themselves.
struct UpdatesMenuItems: View {
    let model: NotchModel
    @ObservedObject var updates: Updates

    var body: some View {
        Button(updates.waiting.map { "Update to \($0)" } ?? "Check for Updates") { model.checkForUpdates() }
        Toggle(Updates.automaticTitle, isOn: Binding(get: { updates.isAutomatic }, set: { updates.setAutomatic($0) }))
    }
}

// MARK: - Pill

/// The notch grows small wings: today's section colours on the left, the count
/// on the right. Hover it to see it, click to pull the day down.
struct PillView: View {
    @ObservedObject var model: NotchModel
    let day: Feed.Day

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(day.sections.filter { !$0.isPrompts }) { section in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color(hex: section.mark))
                        .frame(width: 8, height: 8)
                }
            }
            Spacer(minLength: model.geometry.hasNotch ? model.geometry.notchWidth + 8 : 12)
            HStack(spacing: 6) {
                if model.isUnread {
                    Circle().fill(Theme.unreadDot).frame(width: 6, height: 6)
                    Text("\(day.count) new")
                } else if model.waitingStatus?.isYesterday == true {
                    Text("Yesterday")
                } else {
                    Text(DayFormat.weekdayShort(day.date))
                }
            }
            .lineLimit(1)
            .font(Theme.heading(12, .semibold))
            .foregroundStyle(Theme.headline)
        }
        .padding(.horizontal, 14)
        .frame(height: model.geometry.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture { model.expand() }
        // Leaving the pill is decided from where the pointer really is, in
        // NotchController.mouseMoved, not with onHover: rebuilding the views
        // (renderToken) reports a hover end with the pointer still on the pill,
        // which hid it under a resting pointer and made it flicker.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily AI news, \(day.count) stories for \(DayFormat.weekday(day.date))")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Peek

/// Once a day: the top story only, the way List shows an item but a step smaller
/// (`ItemSizes.peek`, at List's text size), so the 4 lines reach the source. The panel
/// is as tall as this view's content, so a shorter story gives a shorter peek
/// with the buttons the same distance below it.
struct PeekView: View {
    @ObservedObject var model: NotchModel
    let day: Feed.Day

    /// The peek's height for the model's latest day: this view's own height at
    /// the peek's width. Measured once per top story (see NotchModel.peekHeight).
    static func height(model: NotchModel, day: Feed.Day) -> CGFloat {
        let host = NSHostingView(rootView: PeekView(model: model, day: day).frame(width: NotchLayout.peekWidth))
        return ceil(host.fittingSize.height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("DAILY · TOP STORY").kerning(0.6)
                Spacer()
                if day.count > 1 {
                    Text("+\(day.count - 1) more").font(Theme.body(12))
                }
            }
            .font(Theme.body(12, .semibold))
            .foregroundStyle(Theme.muted)

            if let top = day.topStory ?? day.cards.first {
                // At most 4 lines, then "…". The same room above the buttons at any length.
                ItemRow(model: model, item: top.item, colour: top.section.mark, panel: top.section.shades.first, sizes: .peek.scaled(model.textSize))
                    .lineLimit(4)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 8) {
                Spacer()
                Button { model.hideForToday() } label: {
                    Text("Hide for today")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.gist)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .overlay(Capsule().stroke(Theme.border))
                        .contentShape(Capsule())
                }
                Button { model.expand() } label: {
                    Text("See all \(day.count)")
                        .font(Theme.body(12, .semibold))
                        .foregroundStyle(Theme.segmentBackground)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Capsule().fill(Theme.headline))
                        .contentShape(Capsule())
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.top, model.topInset + 10)
        .padding(.bottom, 16)
    }
}

// MARK: - Pulled down

struct ExpandedView: View {
    @ObservedObject var model: NotchModel
    let feed: Feed
    let day: Feed.Day
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            DayNav(model: model, feed: feed)
                .padding(.top, model.topInset + NotchLayout.Cards.navTop)
                .padding(.bottom, NotchLayout.Cards.navBottom)
            ZStack(alignment: .top) {
                // While `switchView(to:)` builds the other view, it's here too,
                // hidden. The List is laid out at its own width, the panel's in
                // List, so it's built once, not again as the panel widens.
                if model.hasView(.list) {
                    DailyList(model: model, day: day)
                        .frame(width: NotchLayout.expandedSize(viewMode: .list, topInset: model.topInset, placement: model.placement, showsWaitingLine: model.showsWaitingLine).width)
                        .opacity(model.viewMode == .list ? 1 : 0)
                        .allowsHitTesting(model.viewMode == .list)
                }
                if model.hasView(.cards) {
                    DailyCards(model: model, day: day)
                        .opacity(model.viewMode == .cards ? 1 : 0)
                        .allowsHitTesting(model.viewMode == .cards)
                }
                if let sheet = model.whatsNew {
                    WhatsNewLayer(model: model, sheet: sheet)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
                }
                if model.showsShortcutsSheet {
                    ShortcutsLayer(model: model)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
                }
                if model.showsUpdateSheet, let updates = model.updates {
                    UpdateLayer(model: model, updates: updates)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
                }
            }
            .animation(.easeOut(duration: 0.2), value: model.whatsNew)
            .animation(.easeOut(duration: 0.2), value: model.showsShortcutsSheet)
            .animation(.easeOut(duration: 0.2), value: model.showsUpdateSheet)
        }
        .id(day.date)
        .transition(.opacity)
        .animation(.easeOut(duration: 0.18), value: day.date)
    }
}

/// Where `TextSizeLimitTip` comes and goes: in List, while it's open.
struct TextSizeLimitLayer: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.mode == .expanded, model.viewMode == .list, let limit = model.textSizeLimit {
                TextSizeLimitTip(limit: limit)
                    .padding(.bottom, 18)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.textSizeLimit)
    }
}

/// For a moment after ⌘+ or ⌘− at the biggest or smallest List text: a quiet
/// capsule over the foot of the List that says so, and which key goes back.
/// It's drawn like the List | Cards switch, and lets the pointer through.
struct TextSizeLimitTip: View {
    let limit: TextSize.Limit

    var body: some View {
        HStack(spacing: 6) {
            Text(limit.message).foregroundStyle(Theme.headline)
            Text("·").foregroundStyle(Theme.muted)
            Text(limit.hint).foregroundStyle(Theme.muted)
        }
        .font(Theme.body(12, .medium))
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Capsule().fill(Theme.segmentBackground))
        .overlay(Capsule().stroke(Theme.border))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The blog's day links either side of the List | Cards switch: "‹ Sat" to the
/// day before, "Mon ›" to the day after, and "Today" once two or more days back.
/// Past a week back, a date: "‹ 28 Nov". The feed's days page inside the notch,
/// and "‹" stops at the oldest.
/// At the end is the button for the bookmarks. While they show, the row says so
/// instead: "‹ Fri" goes back to the day, and their count is where the switch was.
struct DayNav: View {
    @ObservedObject var model: NotchModel
    let feed: Feed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One highlight that slides from List to Cards and back, as macOS's
    /// segmented controls do, rather than one fading out as the other fades in.
    @Namespace private var segmentHighlight

    var body: some View {
        ZStack {
            HStack {
                if model.isShowingBookmarks {
                    if let day = model.day {
                        link("‹ \(DayFormat.link(day.date, asOf: feed.latest.date))", help: "Back to \(label(day.date)) (Esc)") { model.closeSearch() }
                    }
                } else if let older = feed.older(than: model.dayIndex) {
                    link("‹ \(DayFormat.link(feed.days[older].date, asOf: feed.latest.date))", help: "Previous day, \(label(feed.days[older].date)) (←)") { model.showOlderDay() }
                }
                Spacer()
                if let updates = model.updates {
                    DayNavEnd(model: model, updates: updates, isOlderDay: !model.isShowingBookmarks && feed.newer(than: model.dayIndex) != nil) { newerLinks }
                } else {
                    HStack(spacing: 14) {
                        if !model.isShowingBookmarks { newerLinks }
                        BookmarksButton(model: model)
                    }
                }
            }
            if model.isShowingBookmarks {
                bookmarksTitle
            } else {
                viewSwitch
            }
        }
        .frame(height: NotchLayout.Cards.navHeight)
        .padding(.horizontal, NotchLayout.Cards.inset)
    }

    @ViewBuilder private var newerLinks: some View {
        if let newer = feed.newer(than: model.dayIndex) {
            link("\(DayFormat.link(feed.days[newer].date, asOf: feed.latest.date)) ›", help: "Next day, \(label(feed.days[newer].date)) (→)") { model.showNewerDay() }
        }
        if model.dayIndex >= 2 {
            let title = model.waitingStatus != nil ? "Latest" : "Today"
            let help = model.waitingStatus != nil ? "Back to latest (T)" : "Back to today (T)"
            link(title, help: help) { model.showToday() }
        }
    }

    private var viewSwitch: some View {
        HStack(spacing: 2) {
            segment(.list, "List")
            segment(.cards, "Cards")
        }
        .padding(3)
        .background(Capsule().fill(Theme.segmentBackground))
        .overlay(Capsule().stroke(Theme.border))
    }

    /// "Bookmarks 8"
    private var bookmarksTitle: some View {
        let count = model.bookmarks.all.count
        return HStack(spacing: 6) {
            Text("Bookmarks").foregroundStyle(Theme.headline)
            if count > 0 { Text("\(count)").foregroundStyle(Theme.muted) }
        }
        .font(Theme.body(13, .semibold))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func label(_ date: String) -> String { "\(DayFormat.weekday(date)) \(DayFormat.dayMonth(date))" }

    private func link(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(Theme.body(12))
            .foregroundStyle(Theme.muted)
            .help(help)
    }

    private func segment(_ mode: ViewMode, _ label: String) -> some View {
        let on = model.viewMode == mode
        return Button { model.switchView(to: mode) } label: {
            Text(label)
                .font(Theme.body(12))
                .foregroundStyle(on ? Theme.headline : Theme.muted)
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background {
                    if on {
                        // With Reduce Motion each segment has its own highlight,
                        // so they cross-fade in place instead.
                        Capsule()
                            .fill(Theme.segmentOn)
                            .matchedGeometryEffect(id: reduceMotion ? "\(mode)" : "on", in: segmentHighlight)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The right end of the day's top row while the app can update: the links to
/// newer days, "Update" and the bookmarks. Its own view, since only this much
/// has to be drawn again when a version comes on offer.
private struct DayNavEnd<Links: View>: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var updates: Updates
    /// There are links to newer days, and they need the room: "Update" is its
    /// icon alone.
    let isOlderDay: Bool
    @ViewBuilder let links: Links

    var body: some View {
        // With the icon too, "16 Dec ›" and "Today" would run into the switch
        // at the usual spacing.
        HStack(spacing: isOlderDay && updates.showsButton ? 8 : 14) {
            if !model.isShowingBookmarks { links }
            UpdateButton(model: model, updates: updates, isCompact: isOlderDay)
            BookmarksButton(model: model)
        }
    }
}

/// The bookmark at the end of the day's top row: shows the bookmarks, and
/// filled while they show, goes back to the day.
private struct BookmarksButton: View {
    @ObservedObject var model: NotchModel
    @State private var isHovered = false

    var body: some View {
        let on = model.isShowingBookmarks
        Button { on ? model.closeSearch() : model.showBookmarks() } label: {
            Image(systemName: on ? "bookmark.fill" : "bookmark")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(on || isHovered ? Theme.headline : Theme.muted)
                .frame(width: 26, height: 26)
                .background(Circle().fill(on || isHovered ? Theme.segmentOn : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        // The icon, not the edge of its circle, in line with the text under it
        .padding(.trailing, -7)
        .help(on ? "Back to the day (Esc)" : "Bookmarks (B)")
        .accessibilityLabel("Bookmarks")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// List: the day as bulleted paragraphs under section labels.
///
/// The stack is eager, not lazy: a day is about 20 paragraphs, laid out once
/// when it opens. A `LazyVStack` laid each paragraph out again as it scrolled
/// into view, 10 to 18 ms a time, which dropped frames on a 60 Hz screen. The
/// labels scroll with the text, since only a lazy stack can pin them.
struct DailyList: View {
    @ObservedObject var model: NotchModel
    let day: Feed.Day
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.snapshotListEnd) private var snapshotListEnd

    var body: some View {
        VStack(spacing: 0) {
            if model.isSearching {
                // A field of its own for the news and for Bookmarks, each empty to start with
                SearchBar(model: model).id(model.searchScope)
            }
            scrolled
                // Over the scroller, not in it: what scrolls is only as tall as its rows
                .overlay { if model.hasNothingBookmarked { NoBookmarks(textSize: model.textSize) } }
        }
    }

    @ViewBuilder private var scrolled: some View {
        if isSnapshot {
            if snapshotListEnd {
                // The panel's height, with the List's end at the bottom of it
                GeometryReader { space in
                    content.fixedSize(horizontal: false, vertical: true)
                        .frame(width: space.size.width, height: space.size.height, alignment: .bottom)
                }
                .clipped()
            } else {
                content.frame(maxHeight: .infinity, alignment: .top).clipped()
            }
        } else {
            ResponsiveScrollView(contentKey: contentKey,
                                 rows: laterResults,
                                 onRowFrames: { [weak model] frames in model?.placeLaterResults(frames) },
                                 onPointer: { [weak model] point in model?.pointerMovedInList(point) },
                                 onMake: { [weak model] scroll in model?.listScrollView = scroll }) { content }
        }
    }

    private var text: TextSize { model.textSize }

    /// What `content` is built from here: the rows observe the rest (hover,
    /// copied, opened, dragged, bookmarked) themselves, in their `ItemMarks`. They don't
    /// watch the model, so anything else they come to show goes in here.
    struct ContentKey: Equatable {
        var day: Feed.Day
        var waiting: WaitingStatus?
        var textSize: TextSize
        var search: [WeekSearch.Result]?
        var query: String
        var section: String?
        var scope: WeekSearch.Scope
        var limit: Int
        /// For the counts over the results, the dates and the bookmarks' labels
        var bookmarks: Bookmarks?
        var hasNothingBookmarked: Bool
        var latest: String?
        var oldest: String?
    }

    private var contentKey: ContentKey {
        let results = model.searchResults
        return ContentKey(day: day, waiting: model.dayIndex == 0 ? model.waitingStatus : nil, textSize: model.textSize,
                          search: results, query: results == nil ? "" : model.searchQuery, section: model.searchSection,
                          scope: model.searchScope, limit: model.resultLimit, bookmarks: results == nil ? nil : model.bookmarks,
                          hasNothingBookmarked: model.hasNothingBookmarked,
                          latest: results == nil ? nil : model.feed?.latest.date,
                          oldest: results == nil ? nil : model.feed?.days.last?.date)
    }

    private var content: some View {
        Group {
            if let results = model.searchResults {
                WeekSearchList(model: model, results: results, query: model.searchQuery, builtTogether: builtTogether, key: contentKey)
            } else {
                list
            }
        }
            .coordinateSpace(name: ListItemFramesKey.space)
            .backgroundPreferenceValue(ListItemFramesKey.self) { frames in
                ValueReporter(value: frames) { model.listItemFrames = $0 }.frame(width: 0, height: 0)
            }
            .backgroundPreferenceValue(ListLabelTopsKey.self) { tops in
                ValueReporter(value: tops) { model.listLabelTops = $0 }.frame(width: 0, height: 0)
            }
    }

    /// How many results are built with the content, not as the List nears them.
    private var builtTogether: Int { isSnapshot || model.searchScope == .bookmarks ? .max : ListGrowth.first }

    /// The results past those.
    private var laterResults: ListDocument.Rows {
        guard let results = model.searchResults, results.count > builtTogether else { return .init() }
        let model = model, first = builtTogether, shown = min(results.count, model.resultLimit)
        let keys = results[first..<shown].enumerated().map { index, result in
            LaterSearchRow.Key(result: result, today: model.feed?.latest.date ?? result.date, textSize: model.textSize,
                               isLast: first + index == shown - 1, hasMore: first + index == shown - 1 && results.count > shown)
        }
        return .init(keys: keys) { AnyView(LaterSearchRow(model: model, key: keys[$0], index: first + $0)) }
    }

    private var list: some View {
            VStack(alignment: .leading, spacing: 0) {
                // The blog's 14.5px from the label's baseline to the top of the day's
                // capitals: 4pt of spacing plus the fonts' own 10pt (the label's
                // descent and the room above the day's capitals).
                VStack(alignment: .leading, spacing: 4) {
                    if model.dayIndex == 0, let waiting = model.waitingStatus {
                        HStack {
                            Text("Showing")
                                .font(Theme.body(12, .medium))
                                .foregroundStyle(Theme.muted)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle().fill(Theme.unreadDot.opacity(0.8)).frame(width: 6, height: 6)
                                Text(waiting.label)
                            }
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.muted)
                        }
                    } else {
                        Text("DAILY · AI NEWS").kerning(0.6)
                            .font(Theme.body(12, .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    // 30px semibold, tracked -0.03em, and an 18px date, a step
                    // smaller with the text
                    let weekday = text.points(30)
                    Text(DayFormat.weekday(day.date)).font(Theme.body(weekday, .semibold)).kerning(-0.03 * weekday).foregroundColor(Theme.headline)
                        + Text("  \(DayFormat.dayMonth(day.date))").font(Theme.body(text.points(18))).foregroundColor(Theme.muted)
                }
                .padding(.bottom, 16)

                ForEach(Array(day.sections.enumerated()), id: \.element.id) { sectionIndex, section in
                    Text(section.heading.uppercased()).kerning(0.6)
                        .font(Theme.body(12, .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 13)
                        .padding(.bottom, 14)
                        // Where ↑ and ↓ bring the section's first item to, label and all
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: ListLabelTopsKey.self, value: [section.heading: proxy.frame(in: .named(ListItemFramesKey.space)).minY])
                            }
                        }
                    let itemsAbove = day.sections.prefix(sectionIndex).reduce(0) { $0 + $1.items.count }
                    // IDs must be unique across the whole stack, not just the section,
                    // or SwiftUI draws only one of two rows that share one.
                    ForEach(section.items.indices.map { ("\(section.heading)-\($0)", $0, section.items[$0]) }, id: \.0) { _, index, item in
                        // 32pt between posts, and 45pt from a post to the
                        // next section's label, as on the blog
                        ItemRow(model: model, item: item, colour: section.mark, panel: section.shades.first, sizes: .list.scaled(model.textSize),
                                shortcut: ListShortcut.number(forItemAt: itemsAbove + index))
                            .padding(.bottom, text.spacing(32))
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
    }
}

/// A vertical scroller for SwiftUI content that scrolls the way other Mac apps
/// do. SwiftUI's own `ScrollView` opts out of AppKit's responsive scrolling
/// (`isCompatibleWithResponsiveScrolling` is false for it), so it moves with
/// each scroll event as it arrives instead of in step with the display, and
/// the List judders a little next to Messages. This is a plain `NSScrollView`,
/// which keeps responsive scrolling, with the content hosted inside it.
///
/// `onPointer` hears where the pointer is over the content, from AppKit rather
/// than SwiftUI's hover, which a rebuild ends under a resting pointer: as it
/// moves, and as the content scrolls under it. Nil once it's off the List.
///
/// `contentKey` holds every value the content is built from that its views
/// don't observe themselves. The content is handed to the hosting view again
/// only when it changes: each time, the whole List is laid out again, 10 ms
/// or more, and SwiftUI calls `updateNSView` for every change to the views
/// around it, the List | Cards switch and the pointer moving onto a row among them.
///
/// `rows` go under the content, built as the List nears them (`ListDocument`).
struct ResponsiveScrollView<Content: View, Key: Equatable>: NSViewRepresentable {
    let contentKey: Key
    let rows: ListDocument.Rows
    /// Hears where the `rows` built so far are.
    let onRowFrames: ([(key: LaterSearchRow.Key, frame: CGRect)]) -> Void
    let onPointer: (CGPoint?) -> Void
    /// Hears the scroll view once it's made, for scrolling it from the keyboard.
    let onMake: (NSScrollView) -> Void
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.contentView = FlippedClipView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false

        let document = ListDocument(onPointer: onPointer)
        document.onRowFrames = onRowFrames
        scroll.documentView = document
        // The content is laid out at the scroller's width, so its height is
        // right for that width. Follow the width when the panel resizes.
        scroll.contentView.postsFrameChangedNotifications = true
        // Scrolling moves the content under a resting pointer, and nears more rows
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observe(scroll)
        onMake(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // The environment is handed down whole; Reduce Motion is the part that
        // can change what's drawn while the List is up.
        let key = ContentKey(content: contentKey, reduceMotion: context.environment.accessibilityReduceMotion)
        guard key != context.coordinator.contentKey else { return }
        context.coordinator.contentKey = key
        context.coordinator.content = AnyView(content.environment(\.self, context.environment))
        context.coordinator.rows = rows
        context.coordinator.environment = context.environment
        context.coordinator.update(scroll)
    }

    /// All the room it's offered. Left to ask, SwiftUI measures every view in
    /// the scroller for this, on each frame of a scroll.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    struct ContentKey: Equatable {
        var content: Key
        var reduceMotion: Bool
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var content = AnyView(EmptyView())
        var rows = ListDocument.Rows()
        var environment = EnvironmentValues()
        var contentKey: ContentKey?
        private var observer: NSObjectProtocol?
        private var scrollObserver: NSObjectProtocol?
        /// How it was last laid out, apart from what's in it.
        private var laidOut: (width: CGFloat, reduceMotion: Bool?)?

        func observe(_ scroll: NSScrollView) {
            observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main
            ) { [weak self, weak scroll] _ in
                MainActor.assumeIsolated {
                    // Only a new width changes how the text wraps.
                    guard let self, let scroll, scroll.contentView.bounds.width != self.laidOut?.width else { return }
                    self.update(scroll)
                }
            }
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
            ) { [weak scroll] _ in
                MainActor.assumeIsolated {
                    guard let scroll, let document = scroll.documentView as? ListDocument else { return }
                    document.scrolled(to: scroll.contentView.bounds)
                }
            }
        }

        func update(_ scroll: NSScrollView) {
            guard let document = scroll.documentView as? ListDocument else { return }
            let width = scroll.contentView.bounds.width
            // Not placed yet: laid out at no width, every word would wrap onto a
            // line of its own, a whole day's worth of text work thrown away as
            // soon as the real width comes.
            guard width > 0 else { return }
            let layout = (width: width, reduceMotion: contentKey?.reduceMotion)
            let refresh = laidOut.map { $0 != layout } ?? true
            laidOut = layout
            let view = rows.view, environment = environment
            document.show(AnyView(content.frame(width: width)),
                          rows: .init(keys: rows.keys) { AnyView(view($0).environment(\.self, environment).frame(width: width)) },
                          visible: scroll.contentView.bounds, refresh: refresh)
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }
    }
}

/// Lays the scrolled content out from the top, as SwiftUI's `ScrollView` does.
final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// One item in List: stories are bulleted paragraphs; a prompt is its summary
/// and @handle as the bullet, then the prompt, without quotes, on a panel of
/// the section's dark colour under a "Prompt" header with a Copy icon.
/// In List (not the peek), a bookmark and a Copy icon follow the item's last
/// link while the pointer is on the item: Copy takes the whole post, a prompt's included.
///
/// A row doesn't watch the model, which would lay its text out again on every
/// change to it. What it shows comes from its parent or from the item's
/// `ItemMarks`; the model is only for what a click or a drag does.
struct ItemRow: View {
    let model: NotchModel
    let item: Feed.Item
    let colour: String
    /// The section's base shade, darkened as the blog does in dark mode, behind a
    /// prompt: the colour of the section's first poster in Cards.
    var panel: String? = nil
    var sizes: ItemSizes = .list
    /// Its ⌘1–⌘9 shortcut in List, shown over its dot while ⌘ is held.
    var shortcut: Int? = nil
    /// A search result's day, "Sat 28 Nov", small over its text.
    var date: String? = nil
    /// What the search matched in it, tinted.
    var highlight: SearchHighlight? = nil
    /// In a search of everything, a bookmarked result keeps its filled bookmark
    /// without the pointer on it, to tell it from the rest.
    var marksBookmarked = false
    /// Whether it says where it is, for the pointer.
    var reportsFrame = true

    private var marks: ItemMarks { model.marks(for: item) }

    var body: some View {
        let isRemoved = date != nil && marks.isRemoved
        VStack(alignment: .leading, spacing: 5) {
            if let date {
                HStack(spacing: 0) {
                    Text(isRemoved ? "\(date) · Removed · " : date)
                    if isRemoved {
                        Button { model.toggleBookmark(item) } label: {
                            Text("Undo").underline().foregroundStyle(Theme.headline).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Put the bookmark back")
                    }
                }
                .font(Theme.body(sizes.source - 2, .medium))
                .foregroundStyle(Theme.muted)
                // Over the text, past the dot
                .padding(.leading, 16)
            }
            Group {
                if item.isPrompt {
                    promptBlock
                } else {
                    leadRow
                }
            }
            .opacity(isRemoved ? 0.42 : 1)
        }
        .background {
            if sizes.copiesOnHover, reportsFrame {
                // Where the item is, so the pointer can be matched to it
                GeometryReader { proxy in
                    Color.clear.preference(key: ListItemFramesKey.self, value: [item.title: proxy.frame(in: .named(ListItemFramesKey.space))])
                }
            }
        }
        .contextMenu {
            if sizes.copiesOnHover {
                ItemMenu(model: model, item: item)
                Divider()
            }
            NotchMenu(model: model)
        }
        // Dragged out, it stays where it is, faded, as Finder leaves an icon.
        .opacity(marks.isDragged ? DragOutLook.sourceOpacity : 1)
        .animation(.easeOut(duration: 0.15), value: marks.isDragged)
        .simultaneousGesture(dragOut)
    }

    /// Past a few points of movement, in any direction, the row leaves the
    /// notch as a drag (List doesn't page with the mouse). A click still opens
    /// the story: the drag never starts without movement. Once the drag starts,
    /// the mouse-up goes to it, not to the row, so it doesn't open anything.
    private var dragOut: some Gesture {
        DragGesture(minimumDistance: DragIntent.slop)
            .onChanged { _ in
                guard model.draggedItem == nil, let card = model.card(for: item) else { return }
                model.beginDragOut(card, from: "list")
            }
    }

    /// The dot and the paragraph: a story, or a prompt's lead-in line.
    private var leadRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(Theme.dark(colour))
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + sizes.bulletLift }
                .overlay(alignment: .trailing) { shortcutBadge }
            withPostCopy(lineSpacing: item.isPrompt ? sizes.promptLineSpacing : sizes.lineSpacing)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.open(item.url) }
        .dimsWhilePressed(isDragged: marks.isDragged)
    }

    private var promptBlock: some View {
        VStack(alignment: .leading, spacing: sizes.promptGap) {
            leadRow
            promptPanel
                .padding(.leading, 16)
        }
    }

    /// The item's paragraph, ending in the post's bookmark and Copy icons in
    /// List. Room for them is kept at the end of the last line whether they show
    /// or not (two clear "M"s tied to the last word by a no-break space), so
    /// nothing moves when they come and go. SwiftUI can't draw a button inside a
    /// `Text`, so the icons are laid over that room, which Core Text finds.
    @ViewBuilder
    private func withPostCopy(lineSpacing: CGFloat) -> some View {
        if sizes.copiesOnHover, let width = sizes.column {
            let slotted = SlottedRuns.cached(item: item, sizes: sizes, width: width) { runs }
            Text(slotted.text.tinted(highlight, upTo: slotted.ownScalars))
                .tint(Theme.muted)
                .lineSpacing(lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: width, alignment: .leading)
                .accessibilityLabel(Text(slotted.label))
                .accessibilityAction(named: marks.isBookmarked ? "Remove Bookmark" : "Bookmark") { model.toggleBookmark(item) }
                .accessibilityAction(named: "Copy") { model.copyPost(item) }
                .overlay(alignment: Alignment(horizontal: .leading, vertical: .lastTextBaseline)) {
                    if let slotMidX = slotted.slotMidX {
                        PostIcons(model: model, marks: marks, item: item, sizes: sizes, marksBookmarked: marksBookmarked)
                            // Level with the last line's lowercase letters, centred on the room kept for it
                            .alignmentGuide(.lastTextBaseline) { d in d[VerticalAlignment.center] + sizes.source * 0.3 }
                            .offset(x: slotMidX - PostIcons.width / 2)
                    }
                }
        } else {
            Text(runs.text)
                .tint(Theme.muted)
                .lineSpacing(lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The item's own paragraph: a prompt's lead-in line, or a story.
    private var runs: Runs { item.isPrompt ? promptHeaderRuns : storyRuns }

    /// The prompt on a borderless panel in the section's dark colour, as the
    /// prompt card sits on it. A header strip runs across its top: "Prompt",
    /// and the Copy icon, which copies just the prompt, as code blocks in
    /// ChatGPT and Claude do. A long prompt folds at 7 lines.
    private var promptPanel: some View {
        // No quotes: the panel marks where the prompt starts and ends, as a
        // code block does. (The card, with no box, keeps them.)
        let prompt = item.title
        let size = sizes.prompt, spacing = sizes.promptLineSpacing
        // The panel's column, less its padding
        let width = sizes.column.map { $0 - 2 * Self.panelInset }
        let isLong = width.map { WrapWidths.lineCount(prompt, size: size, width: $0) > PromptType.maxLines } ?? false
        let isOpen = marks.isOpen
        let text = Text(styled(prompt, font: Theme.body(size), code: .system(size: sizes.promptCode, design: .monospaced)).tinted(highlight))
            .foregroundStyle(Theme.gist)
            .lineSpacing(spacing)
            .fixedSize(horizontal: false, vertical: true)
        return VStack(alignment: .leading, spacing: 0) {
            promptHeader
            VStack(alignment: .leading, spacing: 0) {
                if isLong, let width {
                    Group {
                        if isOpen {
                            text
                        } else {
                            text.folded(lines: WrapWidths.linesShown(prompt, size: size, width: width, limit: PromptType.maxLines),
                                        lineHeight: WrapWidths.naturalLineHeight(size: size), spacing: spacing, fade: 40)
                        }
                    }
                    .frame(width: width, alignment: .leading)
                    ShowFullButton(title: isOpen ? "Show less" : "Show full prompt", help: isOpen ? "Fold the prompt" : "Show the whole prompt",
                                   colour: Color(RGB(hex: colour).highlight)) { model.toggleListPrompt(item.title) }
                    .padding(.top, 4)
                    .padding(.bottom, -6)
                } else {
                    text
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, Self.panelInset)
            .padding(.top, 9)
            .padding(.bottom, 10)
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.dark(panel ?? colour)))
    }

    /// "Prompt" and the Copy icon, on a 32pt strip with a hairline under it.
    private var promptHeader: some View {
        HStack(spacing: 0) {
            Text("Prompt")
                .font(Theme.body(12))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            promptCopyIcon
        }
        .padding(.leading, Self.panelInset)
        .padding(.trailing, 1)
        .frame(height: 32)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
        }
    }

    /// Copy prompt: a small icon, muted like the @handle, that turns into a
    /// green tick for 2 seconds.
    private var promptCopyIcon: some View {
        let copied = marks.isPromptCopied
        return Button { model.copyPrompt(item) } label: {
            CopyIcon(copied: copied, size: sizes.copyIcon, colour: copied ? Theme.copiedGreen : Theme.muted)
        }
        .buttonStyle(.plain)
        .dragsOut(item, text: item.promptText, model: model, from: "list prompt copy icon")
        .help(copied ? "Copied" : "Copy prompt, or drag it out")
        .accessibilityLabel(copied ? "Copied" : "Copy prompt")
    }

    @ViewBuilder private var shortcutBadge: some View {
        if let shortcut {
            ShortcutBadge(hints: model.shortcutHints, number: shortcut)
        }
    }

    private static let panelInset: CGFloat = 14

    /// The prompt's summary, semibold and tracked like a story's headline, then
    /// "@handle ↗" and the links.
    private var promptHeaderRuns: Runs {
        var runs = Runs()
        runs.add(item.gist ?? "", size: sizes.promptGist, weight: .semibold, codeSize: sizes.promptCode, kerning: -0.008 * sizes.promptGist, colour: Theme.headline)
        runs.add(runs.isEmpty ? "@\(item.handle)\u{00A0}↗" : "  @\(item.handle)\u{00A0}↗", size: sizes.source, colour: Theme.muted)
        addLinks(to: &runs)
        return runs
    }

    /// The headline (the gist's own font at semibold, tracked -0.008em as on the
    /// blog), the gist, then "@handle" and the links.
    private var storyRuns: Runs {
        var runs = Runs()
        runs.add(item.title, size: sizes.text, weight: .semibold, codeSize: sizes.code, kerning: -0.008 * sizes.text, colour: Theme.headline)
        if let gist = item.gist {
            runs.add(" " + gist, size: sizes.text, codeSize: sizes.code, colour: Theme.gist)
        }
        runs.add("  @\(item.handle)", size: sizes.source, colour: Theme.muted)
        addLinks(to: &runs)
        return runs
    }

    /// The links after the handle, an em space apart, with no dots. A link
    /// doesn't break at its spaces or hyphens ("hand-off"), so it moves to the
    /// next line whole.
    private func addLinks(to runs: inout Runs) {
        runs.endOwnText()
        for extra in item.extras {
            runs.add("\u{2003}", size: sizes.source)
            let label = "\(extra.label) ↗"
                .replacingOccurrences(of: " ", with: "\u{00A0}")
                .replacingOccurrences(of: "-", with: "-\u{2060}")
            runs.add(label, size: sizes.source, link: extra.url)
        }
    }
}

/// "⌘1" over a List item's dot while ⌘ is held: the key that opens it. Drawn
/// in the margin, so the text doesn't move. A view of its own, and the only one
/// watching `ListShortcutHints`, so ⌘ redraws nine badges and no row.
private struct ShortcutBadge: View {
    @ObservedObject var hints: ListShortcutHints
    let number: Int

    var body: some View {
        if hints.shown {
            Text("⌘\(number)")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.gist)
                .padding(.horizontal, 4)
                .frame(minWidth: 24, minHeight: 17)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.segmentOn))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Theme.border))
                .fixedSize()
                // Its right edge just past the dot's, short of the text
                .offset(x: 3)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }
}

/// The post's bookmark and Copy icons: shown while the pointer is on the item
/// (Copy also while it has just copied), muted like the @handle. The bookmark
/// is filled on a bookmarked post, and stays on one in a search of everything. Copy turns into a green tick for 2 seconds.
/// A click on either does its work rather than opening the post.
/// A view of its own, and the only one reading the hover (`ItemMarks`), so
/// the pointer crossing rows redraws two rows' icons and no row. They aren't built
/// until one first shows, as buttons on every row were a good part of building
/// the List. Then they stay, hidden, so nothing about them is cut short: a tick on
/// a row the pointer has left (Copy in the right-click menu) still swaps in.
private struct PostIcons: View {
    /// From the middle of one icon to the middle of the other, and so how wide
    /// each one's target is on the other's side: they never overlap.
    static let gap: CGFloat = 22
    /// Both targets: on the outside each reaches as far as a lone icon's does.
    static let width = gap + CopyIcon.target

    let model: NotchModel
    let marks: ItemMarks
    let item: Feed.Item
    let sizes: ItemSizes
    let marksBookmarked: Bool
    @State private var isBuilt: Bool

    init(model: NotchModel, marks: ItemMarks, item: Feed.Item, sizes: ItemSizes, marksBookmarked: Bool) {
        self.model = model
        self.marks = marks
        self.item = item
        self.sizes = sizes
        self.marksBookmarked = marksBookmarked
        // Rebuilt with its tick up, it starts with the tick. From the model,
        // as reading the mark here would have the whole row redrawn for it.
        _isBuilt = State(initialValue: model.isCopied(item, .post))
    }

    var body: some View {
        let copied = marks.isPostCopied
        let bookmarked = marks.isBookmarked
        let hovered = marks.isHovered
        let showsBookmark = hovered || (marksBookmarked && bookmarked)
        let outside = (CopyIcon.target - Self.gap) / 2
        if copied || showsBookmark || isBuilt {
            // First built by a copy, it starts as the Copy icon, to swap from
            let ticked = copied && isBuilt
            HStack(spacing: 0) {
                Button { model.toggleBookmark(item) } label: {
                    Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: sizes.copyIcon, weight: .medium))
                        .foregroundStyle(bookmarked ? Theme.headline : Theme.muted)
                        .frame(width: Self.gap, height: CopyIcon.target)
                        .padding(.leading, outside)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(showsBookmark ? 1 : 0)
                .allowsHitTesting(showsBookmark)
                .help(bookmarked ? "Remove bookmark (⌘D)" : "Bookmark (⌘D)")
                Button { model.copyPost(item) } label: {
                    Image(systemName: ticked ? "checkmark" : "doc.on.doc")
                        .copySwap(ticked)
                        .font(.system(size: sizes.copyIcon, weight: ticked ? .bold : .medium))
                        .foregroundStyle(ticked ? Theme.copiedGreen : Theme.muted)
                        .frame(width: Self.gap, height: CopyIcon.target)
                        .padding(.trailing, outside)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dragsOut(item, text: item.copyText, model: model, from: "list copy icon")
                .opacity(copied || hovered ? 1 : 0)
                .allowsHitTesting(copied || hovered)
                .help(copied ? "Copied" : "Copy, or drag it out")
            }
            .accessibilityHidden(true)
            .onAppear { isBuilt = true }
        } else {
            // Their place, kept: without it VoiceOver's order through the results
            // can change, as a long prompt's text is sorted among the rows after it
            Color.clear
                .frame(width: Self.width, height: CopyIcon.target)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A List item's paragraph with room for its icons, and where that room
/// is, worked out once per item, sizes and width: a row's body runs on every
/// change to the model, and building the runs and laying them out with Core
/// Text each time cost more than the rest of the row.
struct SlottedRuns {
    /// The paragraph a `Text` draws, ending in the clear "M"s.
    let text: AttributedString
    /// The paragraph without the room, as VoiceOver reads it.
    let label: AttributedString
    /// The middle of the room for the icons, from the text's left edge. Nil if
    /// Core Text can't find it.
    let slotMidX: CGFloat?
    /// How much of `text` is the item's own words, before its links, in Unicode
    /// scalars: what a search looks in.
    let ownScalars: Int

    private struct Key: Hashable {
        let item: Feed.Item
        let sizes: ItemSizes
        let width: CGFloat
    }

    @MainActor private static var cache: [Key: SlottedRuns] = [:]

    @MainActor
    static func cached(item: Feed.Item, sizes: ItemSizes, width: CGFloat, runs: () -> Runs) -> SlottedRuns {
        let key = Key(item: item, sizes: sizes, width: width)
        if let hit = cache[key] { return hit }
        // 30 days' items at a text size or two; start over rather than grow, as `WrapWidths` does.
        if cache.count > 600 { cache.removeAll() }
        let runs = runs()
        let slotted = runs.withIconSlots(size: sizes.source, gap: PostIcons.gap)
        let first = slotted.measure.place(ofCharacterAt: slotted.slot, width: width)
        let last = slotted.measure.place(ofCharacterAt: slotted.slot + 1, width: width)
        let middle = first.flatMap { first in last.map { CGFloat((first.minX + $0.maxX) / 2) } }
        let value = SlottedRuns(text: slotted.text, label: runs.text, slotMidX: middle, ownScalars: runs.ownScalars)
        cache[key] = value
        return value
    }
}

/// An item's paragraph as runs of text, kept twice over: as the attributed
/// string a `Text` draws, and as the same runs in Core Text fonts, to find
/// where a character lands (`TextRuns`).
struct Runs {
    private(set) var text = AttributedString()
    private var measured: [(text: String, font: CTFont, kerning: Double)] = []

    var isEmpty: Bool { text.characters.isEmpty }

    /// How much of the text comes before the links, in Unicode scalars.
    private(set) var ownScalars = 0
    /// Only links follow.
    mutating func endOwnText() { ownScalars = text.unicodeScalars.count }

    /// `text` in the system font at `size` and `weight`, with `backticks` in
    /// the monospaced font at `codeSize` (bold if `weight` is).
    mutating func add(_ string: String, size: CGFloat, weight: Font.Weight = .regular, codeSize: CGFloat? = nil,
                      kerning: CGFloat = 0, colour: Color? = nil, link: URL? = nil) {
        let codeWeight: Font.Weight = weight == .regular ? .regular : .bold
        let spans = codeSize == nil ? [(text: string, isCode: false)] : CodeSpans.split(string)
        for span in spans where !span.text.isEmpty {
            var run = AttributedString(span.text)
            if span.isCode, let codeSize {
                run.font = .system(size: codeSize, weight: codeWeight, design: .monospaced)
                measured.append((span.text, NSFont.monospacedSystemFont(ofSize: codeSize, weight: Self.nsWeight(codeWeight)), kerning))
            } else {
                run.font = Theme.body(size, weight)
                measured.append((span.text, NSFont.systemFont(ofSize: size, weight: Self.nsWeight(weight)), kerning))
            }
            if kerning != 0 { run.kern = kerning }
            if let colour { run.foregroundColor = colour }
            if let link { run.link = link }
            text += run
        }
    }

    /// These runs with room for two icons at the end, their middles about `gap`
    /// apart: a no-break space and two clear "M"s in the @handle's size, and
    /// where the first "M" is, in UTF-16.
    func withIconSlots(size: CGFloat, gap: CGFloat) -> (text: AttributedString, measure: TextRuns, slot: Int) {
        var copy = self
        let slot = measured.reduce(0) { $0 + ($1.text as NSString).length } + 1
        copy.add("\u{00A0}", size: size, kerning: 6)
        // An "M" is about 0.87 of its size wide
        copy.add("M", size: size, kerning: gap - 0.87 * size, colour: .clear)
        copy.add("M", size: size, kerning: 2, colour: .clear)
        return (copy.text, TextRuns(copy.measured), slot)
    }

    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        default: .regular
        }
    }
}

/// Hands on every value it's given. Nothing to see. `onPreferenceChange` can
/// miss the last of two changes in a frame, and now that a search key takes less
/// than one, that left the model with the frames of rows no longer there.
private struct ValueReporter<Value: Equatable>: NSViewRepresentable {
    let value: Value
    let report: (Value) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard value != context.coordinator.last else { return }
        context.coordinator.last = value
        report(value)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator { var last: Value? }
}

/// Where each List item is, by its title, in the List's own coordinates
/// (`space`), so the pointer can be matched to the item under it.
struct ListItemFramesKey: PreferenceKey {
    static let space = "list"
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Where each section's label starts, by its heading, in the List's own
/// coordinates (`ListItemFramesKey.space`): where ↑ and ↓ stop for a section's
/// first item, so its label comes with it.
struct ListLabelTopsKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Right-click on an item: open it, bookmark it, copy it whole, (a prompt) copy just the
/// prompt, copy its link, or share it. The app's own menu follows.
struct ItemMenu: View {
    let model: NotchModel
    let item: Feed.Item

    var body: some View {
        Button("Open post") { model.open(item.url) }
        Button(model.marks(for: item).isBookmarked ? "Remove Bookmark" : "Bookmark") { model.toggleBookmark(item) }
            .keyboardShortcut("d")
        Button("Copy") { model.copyPost(item) }
        if item.isPrompt {
            Button("Copy prompt") { model.copyPrompt(item) }
        }
        Button("Copy link") { model.copyLink(item) }
        Divider()
        ShareMenu(text: item.copyText)
    }
}

/// The Mac's own Share submenu (Messages, Mail, AirDrop, Notes…), as in
/// Safari's and Finder's right-click menus. It shares what Copy copies, as one
/// text with the link at its end, like the blog's Share on a phone. SwiftUI's
/// ShareLink shows as a plain item in a menu, with no submenu, so the services
/// are listed here.
struct ShareMenu: View {
    let text: String

    /// Looked up once per launch: asking the system blocks the main thread for
    /// tens of milliseconds, and SwiftUI builds this submenu with the
    /// right-click menu around it, so the first right-click on each story or
    /// card opened late. They're the same for any text. A share extension
    /// installed later shows after a relaunch.
    private static let services: [NSSharingService] = {
        let services = (SharingServicesLookupImpl.self as SharingServicesLookup.Type).services(for: "Any text")
        DebugHooks.log("share menu: \(services.map(\.title).joined(separator: " | "))")
        return services
    }()

    var body: some View {
        Menu("Share") {
            ForEach(Array(Self.services.enumerated()), id: \.offset) { _, service in
                Button {
                    service.perform(withItems: [text])
                } label: {
                    Label { Text(service.title) } icon: { Image(nsImage: service.image) }
                }
            }
        }
    }
}

/// `NSSharingService.sharingServices(forItems:)` is deprecated in macOS 13 in
/// favour of `NSSharingServicePicker.standardShareMenuItem`, which opens a
/// popover rather than a submenu and can't be placed in SwiftUI `.contextMenu`.
/// There is no non-deprecated API that enumerates sharing services for a
/// submenu, so the call is isolated behind a protocol witness to keep builds
/// warning-free while preserving the Share submenu.
private protocol SharingServicesLookup {
    @MainActor static func services(for text: String) -> [NSSharingService]
}

private enum SharingServicesLookupImpl: SharingServicesLookup {
    @available(macOS, deprecated: 13.0)
    @MainActor static func services(for text: String) -> [NSSharingService] {
        NSSharingService.sharingServices(forItems: [text])
    }
}

/// The sizes an item is set at.
struct ItemSizes: Hashable {
    /// Headline and gist, and the extra space between their lines
    let text: CGFloat
    let lineSpacing: CGFloat
    /// The @handle and links
    let source: CGFloat
    /// `code` in a headline or gist
    let code: CGFloat
    /// How far the bullet's bottom edge sits above the first line's baseline
    let bulletLift: CGFloat
    /// A prompt's lead-in line, the prompt on its panel, and `code` in either
    let promptGist: CGFloat
    let prompt: CGFloat
    let promptCode: CGFloat
    let promptLineSpacing: CGFloat
    /// From the bottom of a prompt's lead-in line to the top of its panel.
    let promptGap: CGFloat
    /// The text column's width (the prompt panel's too), to fold a long prompt
    /// at 7 lines and place the Copy icons. Nil where neither happens (the
    /// peek stops at 4 lines anyway).
    let column: CGFloat?
    /// The Copy icons
    let copyIcon: CGFloat
    /// List: a Copy icon follows the item while the pointer is on it, and
    /// right-click offers Copy. Not in the peek, a glance.
    var copiesOnHover: Bool { column != nil }

    /// List: the blog's List, point for pixel. 16px text on 25.6px lines in the
    /// same 616-wide column, so a line holds about 75 characters as it does there;
    /// 14px sources; prompts at 16 and 15px, on a panel as wide as the text
    /// column.
    static let list = ItemSizes(text: 16, lineSpacing: 6.5, source: 14, code: 14.5, bulletLift: 4,
                                promptGist: 16, prompt: 15, promptCode: 14, promptLineSpacing: 5.5,
                                // The blog has 8px under the lead-in, plus the room its 1.55 line height
                                // leaves under the last line: about 14.8px from the baseline to the panel
                                promptGap: 11, column: 616, copyIcon: 13)

    /// The peek: a glance of at most 4 lines in a narrower panel, so it stays a
    /// step smaller.
    static let peek = ItemSizes(text: 14, lineSpacing: 5, source: 12, code: 13, bulletLift: 3,
                                promptGist: 13.5, prompt: 13.5, promptCode: 12.5, promptLineSpacing: 4.5,
                                promptGap: 8, column: nil, copyIcon: 11.5)

    /// These sizes at a text size: the type and its spacing step down together,
    /// in the same column.
    func scaled(_ size: TextSize) -> ItemSizes {
        ItemSizes(text: size.points(text), lineSpacing: size.spacing(lineSpacing), source: size.points(source), code: size.points(code),
                  bulletLift: size.spacing(bulletLift), promptGist: size.points(promptGist), prompt: size.points(prompt),
                  promptCode: size.points(promptCode), promptLineSpacing: size.spacing(promptLineSpacing),
                  promptGap: size.spacing(promptGap), column: column, copyIcon: size.points(copyIcon))
    }
}

/// Text with `backticks` shown as code, the one formatting Daily allows.
/// An unmatched trailing backtick is kept literally in the base font.
func styled(_ text: String, font: Font, code: Font) -> AttributedString {
    var out = AttributedString()
    for span in CodeSpans.split(text) {
        var run = AttributedString(span.text)
        run.font = span.isCode ? code : font
        out += run
    }
    return out
}

extension AttributedString {
    /// With what a search matched tinted, in its first `scalars` Unicode scalars.
    func tinted(_ highlight: SearchHighlight?, upTo scalars: Int = .max) -> AttributedString {
        guard let highlight else { return self }
        var out = self
        for range in highlight.ranges(in: String(String.UnicodeScalarView(unicodeScalars.prefix(scalars)))) {
            let start = out.unicodeScalars.index(out.startIndex, offsetBy: range.lowerBound)
            let end = out.unicodeScalars.index(start, offsetBy: range.count)
            out[start..<end].backgroundColor = Theme.searchTint
        }
        return out
    }
}

/// The widths a poster sets its headline and gist at, worked out once per text
/// and size: a poster's body runs on every frame of a drag.
@MainActor
enum WrapWidths {
    private static var cache: [String: CGFloat] = [:]

    /// A headline in the semibold system font at `size`, balanced.
    static func headline(_ text: String, size: CGFloat, codeSize: CGFloat, kerning: CGFloat, maxWidth: CGFloat) -> CGFloat {
        cached("h|\(size)|\(codeSize)|\(kerning)|\(maxWidth)|\(text)") {
            TextWrap(text,
                     font: NSFont.systemFont(ofSize: size, weight: .semibold),
                     code: NSFont.monospacedSystemFont(ofSize: codeSize, weight: .semibold),
                     kerning: kerning)
                .balancedWidth(maxWidth: maxWidth)
        }
    }

    /// A gist in the regular system font at `size`, kept from ending on one word.
    static func gist(_ text: String, size: CGFloat, maxWidth: CGFloat) -> CGFloat {
        cached("g|\(size)|\(maxWidth)|\(text)") {
            body(text, size: size).prettyWidth(maxWidth: maxWidth)
        }
    }

    /// How many lines text in the regular system font at `size` takes at `width`.
    static func lineCount(_ text: String, size: CGFloat, width: CGFloat) -> Int {
        Int(cached("n|\(size)|\(width)|\(text)") { Double(body(text, size: size).layout(width: width).lines) })
    }

    /// How many lines to show of text cut at `limit` lines (`TextWrap.linesShown`).
    static func linesShown(_ text: String, size: CGFloat, width: CGFloat, limit: Int) -> Int {
        Int(cached("s|\(size)|\(width)|\(limit)|\(text)") { Double(body(text, size: size).linesShown(limit: limit, width: width)) })
    }

    private static func body(_ text: String, size: CGFloat) -> TextWrap {
        TextWrap(text, font: NSFont.systemFont(ofSize: size), code: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular))
    }

    /// The `.lineSpacing` that sets system text at `size` on lines `lineHeight`
    /// times its size, as CSS `line-height` does. SwiftUI adds it to its own
    /// line height, which it rounds to whole points (19pt for 15pt text, where
    /// the font's metrics say 17.7), so that's measured rather than worked out.
    static func lineSpacing(size: CGFloat, lineHeight: CGFloat) -> CGFloat {
        max(0, size * lineHeight - naturalLineHeight(size: size))
    }

    /// SwiftUI's line height for the system font at `size`, with no extra
    /// spacing. Measured once per size: there are only a handful.
    static func naturalLineHeight(size: CGFloat) -> CGFloat {
        if let hit = naturalLineHeights[size] { return hit }
        func height(_ text: String) -> CGFloat {
            NSHostingView(rootView: Text(text).font(Theme.body(size)).fixedSize()).fittingSize.height
        }
        let value = height("A\nA") - height("A")
        naturalLineHeights[size] = value
        return value
    }

    private static var naturalLineHeights: [CGFloat: CGFloat] = [:]

    /// How far below the top of system text at `size` its capitals start:
    /// SwiftUI's first baseline less the font's cap height. Bigger text starts
    /// lower in its box, but not in proportion (SwiftUI rounds the baseline to
    /// whole points), so it's measured once per size, like the line height.
    static func capTop(size: CGFloat) -> CGFloat {
        if let hit = capTops[size] { return hit }
        let view = NSHostingView(rootView: Text("H").font(Theme.body(size)).fixedSize())
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let value = view.firstBaselineOffsetFromTop - NSFont.systemFont(ofSize: size).capHeight
        capTops[size] = value
        return value
    }

    private static var capTops: [CGFloat: CGFloat] = [:]

    private static func cached(_ key: String, _ width: () -> Double) -> CGFloat {
        if let hit = cache[key] { return hit }
        // Room for about two weeks of cards: a card asks for up to 20 widths and line counts
        // (a headline and a gist at each size it may step down to), and at 200
        // a second day wiped the first, so paging back worked them all out
        // again. Under 1 MB full; past that, start over rather than grow.
        if cache.count > 3000 { cache.removeAll() }
        let value = CGFloat(width())
        cache[key] = value
        return value
    }
}

/// Cards: one poster at a time in its section's colour.
struct DailyCards: View {
    @ObservedObject var model: NotchModel
    let day: Feed.Day
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cards = day.cards
        VStack(spacing: NotchLayout.Cards.spacing) {
            if model.showsWaitingLine, let waiting = model.waitingStatus {
                HStack {
                    HStack(spacing: 4) {
                        Text("Showing").foregroundStyle(Theme.muted)
                        Text(DayFormat.weekday(day.date)).fontWeight(.semibold).foregroundStyle(Theme.headline)
                    }
                    .font(Theme.body(12))
                    Spacer()
                    HStack(spacing: 6) {
                        Circle().fill(Theme.unreadDot.opacity(0.8)).frame(width: 6, height: 6)
                        Text(waiting.label)
                    }
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.muted)
                }
                .frame(width: Poster.size.width, height: NotchLayout.Cards.waitingLineHeight)
            }
            ZStack {
                if cards.indices.contains(model.cardIndex) {
                    // Like a phone feed: the next card comes up from below, the previous
                    // one back down from above. With Reduce Motion they cross-fade.
                    Poster(model: model, card: cards[model.cardIndex])
                        .id(model.cardIndex)
                        .transition(.asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 24 * CGFloat(model.cardStep))), removal: .opacity))
                }
            }
            .frame(width: Poster.size.width, height: Poster.size.height)
            .animation(.easeOut(duration: 0.22), value: model.cardIndex)
            KeyHint(model: model)
        }
    }
}

/// What the arrow keys do, under the poster, as on the blog: "↑ ↓ cards  ← → days".
/// A key with nowhere to go (↓ on the first card, → on the newest day) is dimmed,
/// as macOS dims a menu item it can't use, so the row never moves. Which of ↑ and ↓
/// is the next card follows `CardArrowKeys`, so the dimming swaps with the keys.
struct KeyHint: View {
    @ObservedObject var model: NotchModel

    private static let dimmed = 0.3

    var body: some View {
        let state = model.state
        let keys = model.cardArrowKeys
        let up = state.canMoveCard(by: keys.move(for: .up) == .next ? 1 : -1)
        let down = state.canMoveCard(by: keys.move(for: .down) == .next ? 1 : -1)
        let older = state.hasOlderDay, newer = state.hasNewerDay
        HStack(spacing: 6) {
            key("↑", up)
            key("↓", down)
            Text("cards").opacity(up || down ? 1 : Self.dimmed)
            key("←", older).padding(.leading, 8)
            key("→", newer)
            Text("days").opacity(older || newer ? 1 : Self.dimmed)
        }
        .font(Theme.heading(12, .regular))
        .foregroundStyle(Theme.muted)
        .frame(height: NotchLayout.Cards.keyHintHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Up and down arrows change cards, left and right arrows change days")
    }

    private func key(_ symbol: String, _ enabled: Bool) -> some View {
        KeyCap(symbol: symbol)
            .opacity(enabled ? 1 : Self.dimmed)
    }
}

struct Poster: View {
    static let size = CGSize(width: 420, height: 490)
    /// The poster's text inset, left and right.
    static let padding: CGFloat = 20
    /// The bookmark's target beside Copy's, close enough to read as a pair.
    private static let bookmarkWidth: CGFloat = 26
    /// The two icons' width in their row: the bookmark's target and Copy's 30pt
    /// one, less the 7pt it reaches past the row's end.
    private static let iconsWidth: CGFloat = bookmarkWidth + 23

    @ObservedObject var model: NotchModel
    let card: Card
    @Environment(\.isSnapshot) private var isSnapshot
    private enum DragState: Equatable {
        case idle
        /// Pressed down, still within the 6pt click slop.
        case pressing
        /// Actively dragging; value is the vertical offset in points (down is positive).
        case dragging(CGFloat)
        /// Released past the move threshold; holds its offset while this poster fades out.
        case moved(CGFloat)

        var offset: CGFloat {
            switch self {
            case .idle, .pressing: 0
            case .dragging(let y), .moved(let y): y
            }
        }
    }

    @State private var drag: DragState = .idle
    /// What this press has turned out to be: a click, paging, or a drag out.
    @State private var intent: DragIntent = .press
    @State private var dragToken = 0
    @State private var promptFrame: CGRect = .zero
    /// `model.dragOutCount` when the press began: if it has moved by the time
    /// the press ends, the press was a drag out from the Copy icon, not a click.
    @State private var dragOutsAtPress = 0
    @GestureState private var isGestureActive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A card's sheet slides up like the mock's `cubic-bezier(.2, .8, .2, 1)`.
    private static let sheetMotion = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.32)

    var body: some View {
        let ink = Color(hex: card.section.ink)
        let layout = CardLayout.of(card.item)
        let number = Text(card.number)
            .font(Theme.heading(96, .heavy))
            .kerning(-5)
            .foregroundStyle(ink.opacity(layout == .prompt || layout == .denseHeadline ? 0.08 : 0.12))
            .padding(.trailing, 16)
            .offset(y: 12)
            .accessibilityHidden(true)
        ZStack(alignment: .bottomTrailing) {
            Group {
                switch layout {
                case .prompt:
                    promptBody(ink: ink)
                case .standard, .compactHeadline, .denseHeadline:
                    standardBody(ink: ink, layout: layout)
                }
            }
            .padding(.horizontal, Self.padding)
            .padding(.vertical, 18)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)

            if model.isSheetOpen {
                Group {
                    if layout == .prompt { promptSheet(ink: ink) } else { storySheet(ink: ink) }
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .background(Color(card.poster))
                .transition(.move(edge: .bottom))
                .zIndex(1)
            }
        }
        // The big number, behind the card, unless the story had to give way
        // (set smaller, cut, or a hook over 5 lines): then the links and Copy
        // icon would sit on it.
        .backgroundPreferenceValue(CrowdedKey.self, alignment: .bottomTrailing) { crowded in
            if !crowded { number }
        }
        // However it opens or closes (its buttons, Esc), the sheet slides; with
        // Reduce motion it just appears and goes.
        .animation(reduceMotion ? nil : Self.sheetMotion, value: model.isSheetOpen)
        .foregroundStyle(ink)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(card.poster)))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            ItemMenu(model: model, item: card.item)
            Divider()
            NotchMenu(model: model)
        }
        .coordinateSpace(name: "poster")
        .onPreferenceChange(PromptFrameKey.self) { promptFrame = $0 }
        // Pressed, the card gives a little, so a click that opens the post is
        // felt before the post opens. It's back to full size once it drags.
        .scaleEffect(drag == .pressing ? 0.98 : 1)
        .animation(.press, value: drag == .pressing)
        .offset(y: drag.offset)
        .opacity(model.draggedItem == card.item ? DragOutLook.sourceOpacity : 1)
        .animation(.easeOut(duration: 0.15), value: model.draggedItem == card.item)
        // With the sheet up, only its own buttons and scrolling take input: no
        // click through to the post, no dragging the card from under it.
        .gesture(pressOrDrag, including: model.isSheetOpen ? .subviews : .all)
        .onChange(of: isGestureActive) { _, active in
            guard !active else { return }
            let token = dragToken
            // Defer one turn so a normal `.onEnded` finishes first; if the gesture
            // was cancelled without `.onEnded`, spring back to idle.
            DispatchQueue.main.async {
                guard dragToken == token else { return }
                switch drag {
                case .dragging:
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { drag = .idle }
                case .pressing:
                    drag = .idle
                case .idle, .moved:
                    break
                }
            }
        }
    }

    private var quotedPrompt: String { "“\(card.item.title)”" }

    private var headerRow: some View {
        HStack {
            Text(card.section.heading.uppercased())
            Spacer()
            Text(card.position)
        }
        .font(Theme.heading(10, .semibold))
        .kerning(0.8)
    }

    /// Story card: a 21pt Semibold headline over a 16pt Regular hook in system
    /// sans, a little smaller for a headline over 180 characters and smaller
    /// still over 300 (`StoryType.of`). Semibold, not Bold: next to the blog's
    /// Cards, which set headlines in Inter at 650, a Bold system-font headline
    /// read heavier. As on the blog's Cards, the headline's lines are balanced
    /// and the hook never ends on a word of its own.
    ///
    /// The card never scrolls and never clips the story: it keeps 28pt clear
    /// above and below it. A story that doesn't fit that way at its own size
    /// (or whose hook runs past 5 lines there) steps down through
    /// `StoryType.smaller` while the hook can stay at 14pt or more. Only past
    /// that is the hook cut, the most of it that fits under a fade, with "Show
    /// full story" opening the whole story in a sheet.
    private func standardBody(ink: Color, layout: CardLayout) -> some View {
        let steps = StoryType.steps(for: layout) { hookLines(type: $0) }
        let floor = StoryType.floor
        let cuts = StoryType.cuts(hookLines: hookLines(type: floor))
        // Measured here, not in the candidates: measuring lays out a hosting
        // view, which SwiftUI doesn't allow while it builds `ViewThatFits`'s.
        let cutLineHeight = cuts.isEmpty ? 0 : WrapWidths.naturalLineHeight(size: floor.gistSize)
        return ViewThatFits(in: .vertical) {
            ForEach(steps.indices, id: \.self) { index in
                storyStack(ink: ink, type: steps[index], cut: nil, cutLineHeight: 0,
                           crowded: index > 0 || hookLines(type: steps[index]) > StoryType.roomyHookLines)
            }
            // Negative ids, apart from the steps' indices.
            ForEach(cuts.map { -$0 }, id: \.self) { id in
                storyStack(ink: ink, type: floor, cut: -id, cutLineHeight: cutLineHeight, crowded: true)
            }
        }
    }

    /// How many lines the hook takes at `type`'s size.
    private func hookLines(type: StoryType) -> Int {
        guard let gist = card.item.gist else { return 0 }
        return WrapWidths.lineCount(gist, size: type.gistSize, width: Self.size.width - 2 * Self.padding)
    }

    /// The header row, then the story in `type` with 28pt clear above and
    /// below it, its hook cut at `cut` lines if given (`cutLineHeight` being
    /// SwiftUI's line height at its size). `crowded` hides the card's big number.
    private func storyStack(ink: Color, type: StoryType, cut: Int?, cutLineHeight: CGFloat, crowded: Bool) -> some View {
        let textWidth = Self.size.width - 2 * Self.padding
        return VStack(alignment: .leading, spacing: 0) {
            headerRow
                .layoutPriority(2)
            Spacer(minLength: StoryType.gap)
            VStack(alignment: .leading, spacing: type.spacing) {
                Text(styled(card.item.title,
                            font: Theme.body(type.titleSize, .semibold),
                            code: .system(size: type.codeSize, weight: .semibold, design: .monospaced)))
                    .kerning(type.tracking)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: WrapWidths.headline(card.item.title, size: type.titleSize, codeSize: type.codeSize,
                                                      kerning: type.tracking, maxWidth: textWidth),
                           alignment: .leading)
                if let gist = card.item.gist {
                    gistText(gist, ink: ink, size: type.gistSize, width: textWidth, cut: cut, lineHeight: cutLineHeight, opacity: type.gistOpacity)
                }
                sourceRow(ink: ink)
                    .padding(.top, 6)
            }
            Spacer(minLength: StoryType.gap)
        }
        .preference(key: CrowdedKey.self, value: crowded)
    }

    /// The hook, whole, or cut at `cut` lines under a fade with "Show full
    /// story" under it: the section's bright colour on a dark poster, its ink
    /// on a light one.
    @ViewBuilder
    private func gistText(_ gist: String, ink: Color, size: CGFloat, width: CGFloat, cut: Int?, lineHeight: CGFloat, opacity: Double) -> some View {
        let text = Text(styled(gist, font: Theme.body(size, .regular), code: .system(size: size - 1, design: .monospaced)))
            .foregroundStyle(ink.opacity(card.section.hasDarkInk ? 1 : opacity))
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
        if let cut {
            VStack(alignment: .leading, spacing: 0) {
                text
                    .frame(width: width, alignment: .leading)
                    .folded(lines: cut, lineHeight: lineHeight, spacing: 5, fade: 30)
                ShowFullButton(title: "Show full story", help: "Show the whole story",
                               colour: card.section.hasDarkInk ? ink : Color(card.section.highlight)) { model.openSheet() }
                    .padding(.top, 2)
                    .padding(.bottom, -6)
            }
        } else {
            text.frame(width: WrapWidths.gist(gist, size: size, maxWidth: width), alignment: .leading)
        }
    }

    /// "Show full story": the whole story over the card in its colour, laid
    /// out as the prompt's sheet: the section and × where the card's header
    /// row was, then the headline, hook, @handle and every link, scrolling.
    /// No Copy button: the card's Copy icon already copies the story.
    private func storySheet(ink: Color) -> some View {
        let type = StorySheetType.of(CardLayout.of(card.item))
        let titleSize = CGFloat(type.titleSize), gistSize = CGFloat(type.gistSize)
        let story = VStack(alignment: .leading, spacing: type.gap) {
            Text(styled(card.item.title, font: Theme.body(titleSize, .semibold), code: .system(size: titleSize - 1, weight: .semibold, design: .monospaced)))
                .kerning(-0.25)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            if let gist = card.item.gist {
                Text(styled(gist, font: Theme.body(gistSize), code: .system(size: gistSize - 1, design: .monospaced)))
                    .foregroundStyle(ink.opacity(card.section.hasDarkInk ? 1 : type.gistOpacity))
                    .lineSpacing(WrapWidths.lineSpacing(size: gistSize, lineHeight: 1.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Who posted it and every link, right after the hook, as a story
            // ends in List.
            WrappingRow(spacing: 12, lineSpacing: 7) {
                Text("@\(card.item.handle)")
                ForEach(Array(card.item.extras.enumerated()), id: \.offset) { _, extra in
                    Button { model.open(extra.url) } label: { Text("\(extra.label) ↗").underline() }
                        .buttonStyle(.plain)
                }
            }
            .font(Theme.body(12.5, .medium))
            .foregroundStyle(ink.opacity(card.section.hasDarkInk ? 1 : 0.8))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        return VStack(alignment: .leading, spacing: 12) {
            SheetHeader(title: card.section.heading, titleColour: ink.opacity(0.66), closeColour: ink, close: model.closeSheet)
            sheetScroller(story)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, Self.padding)
        .padding(.vertical, 18)
    }

    /// A sheet's text, scrolling. Scrolling it doesn't page cards: the pager
    /// leaves a scroll alone while the sheet is up.
    @ViewBuilder
    private func sheetScroller(_ content: some View) -> some View {
        if isSnapshot {
            // ImageRenderer draws nothing inside a ScrollView: show the top of it.
            GeometryReader { space in
                content.frame(width: space.size.width, height: space.size.height, alignment: .top).clipped()
            }
        } else {
            ScrollView(.vertical) {
                // Room on the right for the scroller, which overlays the text.
                content.padding(.trailing, 8)
            }
            .padding(.trailing, -8)
        }
    }

    /// Prompt card, laid out like a story card: the gist is the headline (18.5pt
    /// Semibold, balanced) and the prompt the body under it, in quotes, with no
    /// box. The prompt's size steps down with its length (`PromptType`). Then
    /// "@handle  link ↗" with the Copy icon at the end of that row. Like a story,
    /// the group sits in the middle of the card.
    /// A prompt longer than 7 lines stops there under a fade, with "Show full
    /// prompt" opening the whole of it in a sheet over the card. The card itself
    /// never scrolls, so a swipe anywhere on it pages to the next card.
    /// A headline too long to leave room for that steps down in size
    /// (`PromptType.headlineSizes`), then the prompt is cut shorter, down to
    /// 2 lines, so "Show full prompt", the @handle and Copy stay on the card.
    private func promptBody(ink: Color) -> some View {
        let sizes = PromptType.headlineSizes
        let width = Self.size.width - 2 * Self.padding
        let type = PromptType.of(card.item.title)
        let lines = WrapWidths.lineCount(quotedPrompt, size: CGFloat(type.size), width: width)
        // Measured here, not in the candidates: measuring lays out a hosting
        // view, which SwiftUI doesn't allow while it builds `ViewThatFits`'s.
        let metrics = PromptMetrics(type: type, headlineSizes: sizes.map { CGFloat($0) })
        return ViewThatFits(in: .vertical) {
            ForEach(sizes.indices, id: \.self) { index in
                promptStack(ink: ink, size: index, metrics: metrics, limit: PromptType.maxLines, crowded: index > 0)
            }
            // Negative ids, apart from the sizes' indices.
            ForEach(PromptType.cuts(lines: lines).map { -$0 }, id: \.self) { id in
                promptStack(ink: ink, size: sizes.count - 1, metrics: metrics, limit: -id, crowded: true)
            }
        }
    }

    /// What a prompt card's candidates need measured.
    private struct PromptMetrics {
        let headlineSizes: [CGFloat]
        /// The headline's `.lineSpacing` at each size: 1.24 lines.
        let headlineSpacings: [CGFloat]
        /// The headline's last line to the prompt's first capitals is the same
        /// whatever the prompt's size: 12pt to a 15pt prompt's box, less for
        /// bigger type, which starts lower in its box.
        let headlineGap: CGFloat
        let promptLineHeight: CGFloat
        let promptSpacing: CGFloat

        @MainActor init(type: PromptType, headlineSizes: [CGFloat]) {
            let size = CGFloat(type.size)
            self.headlineSizes = headlineSizes
            headlineSpacings = headlineSizes.map { WrapWidths.lineSpacing(size: $0, lineHeight: 1.24) }
            headlineGap = 12 + WrapWidths.capTop(size: 15) - WrapWidths.capTop(size: size)
            promptLineHeight = WrapWidths.naturalLineHeight(size: size)
            promptSpacing = WrapWidths.lineSpacing(size: size, lineHeight: type.lineHeight)
        }
    }

    /// The header row, the headline at `metrics.headlineSizes[size]`, and the
    /// prompt cut at `limit` lines. `crowded` hides the card's big number.
    private func promptStack(ink: Color, size index: Int, metrics: PromptMetrics, limit: Int, crowded: Bool) -> some View {
        let textWidth = Self.size.width - 2 * Self.padding
        let size = metrics.headlineSizes[index]
        return VStack(alignment: .leading, spacing: 0) {
            headerRow
                .layoutPriority(2)
            Spacer(minLength: 12)

            if let gist = card.item.gist {
                let kerning = -0.025 * size
                Text(styled(gist, font: Theme.body(size, .semibold), code: .system(size: size - 1, weight: .semibold, design: .monospaced)))
                    .kerning(kerning)
                    .lineSpacing(metrics.headlineSpacings[index])
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: WrapWidths.headline(gist, size: size, codeSize: size - 1,
                                                      kerning: kerning, maxWidth: textWidth),
                           alignment: .leading)
                    .padding(.bottom, metrics.headlineGap)
            }

            promptText(ink: ink, width: textWidth, limit: limit, metrics: metrics)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PromptFrameKey.self, value: proxy.frame(in: .named("poster")))
                    }
                )

            sourceRow(ink: ink)
                .padding(.top, 12)

            Spacer(minLength: 12)
        }
        .preference(key: CrowdedKey.self, value: crowded)
    }

    /// The prompt as the card's body: regular weight, 88% ink. Up to `limit`
    /// (7) lines it shows whole; past that, the first lines under a 40pt fade, and "Show full
    /// prompt" in the section's bright colour under them.
    private func promptText(ink: Color, width: CGFloat, limit: Int, metrics: PromptMetrics) -> some View {
        let size = CGFloat(PromptType.of(card.item.title).size)
        let spacing = metrics.promptSpacing
        let lines = WrapWidths.lineCount(quotedPrompt, size: size, width: width)
        let isCut = lines > limit
        // Never wrap a 7-line prompt to 8 for the sake of its last line.
        let textWidth = lines >= limit ? width : WrapWidths.gist(quotedPrompt, size: size, maxWidth: width)
        let text = Text(styled(quotedPrompt, font: Theme.body(size), code: .system(size: size - 1, design: .monospaced)))
            .lineSpacing(spacing)
            .foregroundStyle(ink.opacity(card.section.hasDarkInk ? 1 : 0.88))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: textWidth, alignment: .leading)
        return VStack(alignment: .leading, spacing: 0) {
            if isCut {
                // The last line shown is the 7th, unless the cut falls on a blank
                // line between paragraphs: then the one with words above it.
                text.folded(lines: WrapWidths.linesShown(quotedPrompt, size: size, width: width, limit: limit),
                            lineHeight: metrics.promptLineHeight, spacing: spacing, fade: 40)
                ShowFullButton(title: "Show full prompt", help: "Show the whole prompt", colour: Color(card.section.highlight)) { model.openSheet() }
                    .padding(.top, 6)
                    .padding(.bottom, -4)
            } else {
                text
            }
        }
    }

    /// The whole prompt, over the card in its colour: "PROMPT" and × where the
    /// card's header row was, the prompt at 15pt scrolling in the room between,
    /// and a full-width Copy prompt button at the foot.
    private func promptSheet(ink: Color) -> some View {
        let size: CGFloat = 15
        let copied = model.isCopied(card.item, .prompt)
        let text = Text(styled(card.item.title, font: Theme.body(size), code: .system(size: size - 1, design: .monospaced)))
            .lineSpacing(WrapWidths.lineSpacing(size: size, lineHeight: 1.55))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        return VStack(alignment: .leading, spacing: 12) {
            SheetHeader(title: "Prompt", titleColour: ink.opacity(0.66), closeColour: ink, close: model.closeSheet)
            sheetScroller(text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Button { model.copyPrompt(card.item) } label: {
                HStack(spacing: 7) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .copySwap(copied)
                        .font(.system(size: 12, weight: .semibold))
                    Text(copied ? "Copied" : "Copy prompt")
                        .font(Theme.body(13, .semibold))
                }
                .foregroundStyle(Color(card.poster))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(card.section.highlight)))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? "Copied" : "Copy prompt")
        }
        .padding(.horizontal, Self.padding)
        .padding(.vertical, 18)
    }

    /// "@handle  link ↗  link ↗", the items set apart by space rather than dots.
    /// When it's too long for one line, a link that doesn't fit moves to the
    /// next line whole, as on the blog's Cards. In an `HStack` each link wrapped
    /// inside its own narrow column instead. It keeps to 2 lines: past that,
    /// the links that fit, then "+3 more", a menu of the rest, the way Mail
    /// and GitHub fold a long list of people or labels.
    private func attributionLinks(ink: Color) -> some View {
        let extras = card.item.extras
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        // The row's room: the text column less the icons and the gap before them.
        let rowWidth = Self.size.width - 2 * Self.padding - 12 - Self.iconsWidth
        let fold = LinkFold.fold(handle: card.item.handle, labels: extras.map(\.label),
                                 font: font, moreFont: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                                 spacing: 12, width: rowWidth)
        return WrappingRow(spacing: 12, lineSpacing: 5) {
            Text("@\(card.item.handle)")
            ForEach(Array(extras.prefix(fold.shown).enumerated()), id: \.offset) { index, extra in
                let room = index == 0 ? fold.firstLinkWidth ?? rowWidth : rowWidth
                Button { model.open(extra.url) } label: {
                    if LinkFold.width(of: LinkFold.label(extra.label), font) <= room {
                        Text(LinkFold.label(extra.label)).underline()
                    } else {
                        // Too long for its room: one line, cut short, keeping its ↗.
                        HStack(spacing: 0) {
                            Text(extra.label).underline().lineLimit(1).truncationMode(.tail)
                            Text(" ↗").underline().fixedSize().layoutPriority(1)
                        }
                        .frame(maxWidth: room, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
                .help(extra.label)
            }
            if fold.shown < extras.count {
                let rest = Array(extras.dropFirst(fold.shown))
                Button { LinksMenu.show(rest, model: model) } label: {
                    Text(LinkFold.more(rest.count)).fontWeight(.semibold)
                }
                .buttonStyle(.plain)
                .help("The other links")
            }
        }
        .font(Theme.body(11.5, .medium))
        .foregroundStyle(ink.opacity(card.section.hasDarkInk ? 1 : 0.76))
    }

    /// A card's "@handle  link ↗" row, with its icons at the end.
    private func sourceRow(ink: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            attributionLinks(ink: ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                bookmarkButton(ink: ink)
                copyButton(ink: ink)
            }
        }
    }

    /// Beside Copy, always shown too: filled on a bookmarked post.
    private func bookmarkButton(ink: Color) -> some View {
        let bookmarked = model.isBookmarked(card.item)
        return Button { model.toggleBookmark(card.item) } label: {
            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ink.opacity(0.85))
                .frame(width: Self.bookmarkWidth, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -7)
        .help(bookmarked ? "Remove bookmark (⌘D)" : "Bookmark (⌘D)")
        .accessibilityLabel(bookmarked ? "Remove Bookmark" : "Bookmark")
    }

    /// Icon only, at the end of the handle's row, always shown. It copies the
    /// whole post (Copy) on every card, a prompt's included, as the List's
    /// icon after the links does. On a prompt card, right-clicking it offers
    /// Copy prompt first, then Copy: a click already copies the post. A tick
    /// for 2 seconds once either is copied, as on the blog's Cards. Its 30pt
    /// target reaches past the row, so it doesn't push the row apart.
    private func copyButton(ink: Color) -> some View {
        let isPrompt = card.item.isPrompt
        let copied = model.isCopied(card.item, .post) || (isPrompt && model.isCopied(card.item, .prompt))
        return Button { model.copyPost(card.item) } label: {
            CopyIcon(copied: copied, size: 13, colour: ink.opacity(0.85))
        }
        .buttonStyle(.plain)
        .dragsOut(card.item, text: card.item.copyText, model: model, from: "cards copy icon")
        .contextMenu {
            if isPrompt {
                Button("Copy prompt") { model.copyPrompt(card.item) }
                Button("Copy") { model.copyPost(card.item) }
            } else {
                ItemMenu(model: model, item: card.item)
                Divider()
                NotchMenu(model: model)
            }
        }
        .padding(.vertical, -7)
        .padding(.trailing, -7)
        .help(copied ? "Copied" : isPrompt ? "Copy, or drag it out. Right-click for Copy prompt." : "Copy, or drag it out")
        .accessibilityLabel(copied ? "Copied" : "Copy")
        .accessibilityActions {
            if isPrompt { Button("Copy prompt") { model.copyPrompt(card.item) } }
        }
    }

    /// A click opens the post. A drag moves the poster with the mouse, as on the
    /// blog: up for the next card, down for the one before. Let go past a sixth
    /// of the poster, or flick it, and it moves one card; short of that it
    /// springs back. Trackpad swipes are scroll events, handled by NotchController.
    /// A drag sideways, or one that carries the poster past the panel's edge,
    /// takes the card out of the notch instead (`DragIntent`): into Notes, Mail,
    /// Slack or Finder. The poster's own links and Copy button are buttons,
    /// which take their clicks first.
    private var pressOrDrag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                // Out of the notch already: the drag session has the mouse now,
                // and the poster stays at rest whatever SwiftUI still reports.
                guard !model.isDraggingOut else { return }
                let dy = value.translation.height
                if case .idle = drag {
                    dragToken += 1
                    intent = .press
                    dragOutsAtPress = model.dragOutCount
                }
                guard intent != .dragOut else { return }
                intent = DragIntent.of(dx: value.translation.width, dy: dy,
                                       isOutsidePanel: !model.isPointerOverPanel(),
                                       pages: true, current: intent)
                switch intent {
                case .press:
                    drag = .pressing
                    return
                case .dragOut:
                    // Sideways, or carried down past the panel's edge: the card
                    // leaves as a drag, and the poster settles back where it was.
                    if model.beginDragOut(card, from: "cards") {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 1)) { drag = .idle }
                    } else {
                        intent = .page
                    }
                    return
                case .page:
                    break
                }
                // Past the first or last card there's nowhere to go: it gives,
                // stiffening as it's pulled further, as scroll views do.
                let canMove = dy < 0 ? model.cardIndex < model.cards.count - 1 : model.cardIndex > 0
                drag = .dragging(canMove ? dy : PanelMotion.rubberBand(dy))
            }
            .onEnded { value in
                // Taken out of the notch, by the poster or its Copy icon: the
                // drop or cancel is the drag session's, and it isn't a click.
                if intent == .dragOut || model.isDraggingOut || model.dragOutCount != dragOutsAtPress {
                    intent = .press
                    drag = .idle
                    return
                }
                guard case .dragging(let offset) = drag else {
                    drag = .idle
                    // A click on the prompt reads it rather than leaving for X.
                    if !promptFrame.contains(value.startLocation) {
                        model.open(card.item.url)
                    }
                    return
                }
                let dy = value.translation.height
                // A flick: over 0.4 points per millisecond, the way the drag went.
                let flick = abs(value.velocity.height) > 400 && (value.velocity.height < 0) == (dy < 0)
                let moved = (abs(dy) > Self.size.height / 6 || flick) && (dy < 0 ? model.nextCard() : model.previousCard())
                if moved {
                    // Moved: this poster fades out where it was let go.
                    drag = .moved(offset)
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { drag = .idle }
                }
            }
    }
}

/// A List row dims while the mouse is down on it, as macOS's plain buttons
/// do, so a click that opens a story is felt before the story opens. The
/// rows aren't buttons: their links and Copy icon take their own clicks.
private struct DimsWhilePressed: ViewModifier {
    let isDragged: Bool
    @State private var isPressed = false

    func body(content: Content) -> some View {
        content
            .opacity(isPressed && !isDragged ? Self.pressedOpacity : 1)
            .animation(.press, value: isPressed && !isDragged)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !isPressed { isPressed = true } }
                    .onEnded { _ in isPressed = false }
            )
            // Dragged out of the notch, the drag session has the mouse and the
            // gesture may never end here: the row's drag-out fade takes over.
            // Cleared as the drag ends too, as the press can still be reported
            // after the drag has started, and would leave the row dim.
            .onChange(of: isDragged) { isPressed = false }
    }

    /// The dim of a pressed plain button on macOS.
    static let pressedOpacity = 0.75
}

private extension View {
    func dimsWhilePressed(isDragged: Bool) -> some View {
        modifier(DimsWhilePressed(isDragged: isDragged))
    }
}

/// A Copy icon turning into a tick and back: the symbols blur into each
/// other with the system's replace effect, rather than one popping in for
/// the other. With Reduce Motion they cross-fade.
private struct CopySwap: ViewModifier {
    let copied: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .animation(.easeOut(duration: 0.2), value: copied)
    }
}

private extension View {
    func copySwap(_ copied: Bool) -> some View {
        modifier(CopySwap(copied: copied))
    }
}

/// How a story or prompt looks while it's being dragged out of the notch.
enum DragOutLook {
    /// The item left behind, faded, so it's clear which one is on its way out.
    static let sourceOpacity = 0.45
}

private struct PromptFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// Lays its children out left to right and starts a new line when the next one
/// won't fit, like the blog's `flex-wrap`, so a link never breaks in two.
struct WrappingRow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews)
        let width = lines.map { $0.width }.max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Line] {
        var lines = [Line()]
        for (index, subview) in subviews.enumerated() {
            let ideal = subview.sizeThatFits(.unspecified)
            // One item wider than the row (a very long label) wraps inside itself.
            let size = ideal.width > width ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if let last = lines.last, !last.items.isEmpty, last.width + spacing + size.width > width {
                lines.append(Line())
            }
            var line = lines.removeLast()
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
            lines.append(line)
        }
        return lines
    }
}

extension View {
    /// A Copy icon that is also a handle: dragged past a few points, in any
    /// direction, it takes `item` out of the notch carrying `text`, what a
    /// click on it copies. A click still copies. It takes priority over the
    /// card's own drag, so a drag from the icon never pages.
    func dragsOut(_ item: Feed.Item, text: String, model: NotchModel, from view: String) -> some View {
        highPriorityGesture(
            DragGesture(minimumDistance: DragIntent.slop)
                .onChanged { _ in
                    guard model.draggedItem == nil || model.draggedItem == item,
                          let card = model.card(for: item) else { return }
                    model.beginDragOut(card, text: text, from: view)
                }
        )
    }
}

/// "+3 more": the links that didn't fit on a card's row, as a menu at the
/// pointer. A menu pops up over the non-activating panel without taking focus
/// from the app in front.
@MainActor
enum LinksMenu {
    static func show(_ links: [Feed.Link], model: NotchModel) {
        let menu = NSMenu()
        Target.shared.model = model
        for link in links {
            let item = NSMenuItem(title: link.label, action: #selector(Target.open(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = link.url
            item.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
            menu.addItem(item)
        }
        DebugHooks.log("linksMenu open count=\(links.count)")
        // Under the click that opened it (the pointer, unless the click was posted).
        if let event = NSApp.currentEvent, let view = event.window?.contentView {
            menu.popUp(positioning: nil, at: view.convert(event.locationInWindow, from: nil), in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    @MainActor final class Target: NSObject {
        static let shared = Target()
        weak var model: NotchModel?
        @objc func open(_ sender: NSMenuItem) {
            if let url = sender.representedObject as? URL { model?.open(url) }
        }
    }
}

/// Whether the story on a card had to give way to fit (set smaller, cut, or a
/// hook over 5 lines): then the card hides its big number.
private struct CrowdedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// Text cut at `lines` lines under a fade: down to the last one's
    /// descenders, short of the next line's tops.
    func folded(lines: Int, lineHeight: CGFloat, spacing: CGFloat, fade: CGFloat) -> some View {
        let lines = CGFloat(lines)
        return frame(height: ceil(lines * lineHeight + (lines - 0.5) * spacing), alignment: .top)
            .clipped()
            .mask(
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade)
                }
            )
    }
}

/// "Show full prompt" or "Show full story", under folded text.
struct ShowFullButton: View {
    let title: String
    let help: String
    let colour: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body(13, .semibold))
                .foregroundStyle(colour)
                .frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The label of a Copy icon's button: the icon, or a tick once it's copied.
struct CopyIcon: View {
    static let target: CGFloat = 30
    let copied: Bool
    let size: CGFloat
    let colour: Color

    var body: some View {
        Image(systemName: copied ? "checkmark" : "doc.on.doc")
            .copySwap(copied)
            .font(.system(size: size, weight: copied ? .bold : .medium))
            .foregroundStyle(colour)
            .frame(width: Self.target, height: Self.target)
            .contentShape(Rectangle())
    }
}

/// A sheet's title and the × at its end, on a card's sheet or What's New.
struct SheetHeader: View {
    let title: String
    let titleColour: Color
    let closeColour: Color
    let close: () -> Void

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(Theme.heading(10, .semibold))
                .kerning(0.8)
                .foregroundStyle(titleColour)
            Spacer()
            SheetCloseButton(colour: closeColour, action: close)
                .padding(.vertical, -9)
        }
        .frame(height: 12)
    }
}

struct SheetCloseButton: View {
    let colour: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(colour)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -8)
        .help("Close (Esc)")
        .accessibilityLabel("Close")
    }
}
