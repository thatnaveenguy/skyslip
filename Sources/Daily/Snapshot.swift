#if DEBUG
import AppKit
import DailyCore
import SwiftUI

/// `Daily --snapshot <dir> [--feed <file or url>] [--demo]` renders each state
/// of the notch over a stand-in menu bar to PNGs, for checking a change (and for
/// PR screenshots) without screen-recording permission. `--demo` renders only
/// the README animation's frames.
@MainActor
enum Snapshot {
    static func run(arguments: [String]) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        guard let dir = arguments.first(where: { !$0.hasPrefix("--") }) else {
            print("usage: Daily --snapshot <dir> [--feed <path or url>] [--demo]")
            return 2
        }
        let source: URL
        if let index = arguments.firstIndex(of: "--feed"), arguments.indices.contains(index + 1) {
            let value = arguments[index + 1]
            source = URL(string: value).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: value)
        } else {
            source = Preferences().feedURL
        }

        let feed: Feed
        do {
            feed = try Feed.decode(Data(contentsOf: source))
        } catch {
            print("Couldn't read the feed at \(source): \(error)")
            return 1
        }

        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let today = feed.latest.cards
        let last = today.count - 1
        let builders = today.firstIndex { $0.section.heading == "Builders" } ?? 0
        let firstPrompt = today.firstIndex { $0.item.isPrompt } ?? last

        // `--demo`: only the frames the README's notch animation is built from
        // (demo/make.sh), at the text size people start with: the
        // pill, the peek, List, every card of the day and the first prompt's sheet;
        // then that prompt's card bookmarked, and Bookmarks with it.
        if arguments.contains("--demo") {
            let frames: [(String, NotchMode, ViewMode, Int, Bool, Bool)] = [
                ("pill", .pill, .cards, 0, true, false),
                ("peek", .peek, .cards, 0, true, false),
                ("list", .expanded, .list, 0, false, false),
            ] + today.indices.map { ("card\($0)", .expanded, .cards, $0, false, false) }
                + [("sheet", .expanded, .cards, firstPrompt, false, true)]
            for (name, mode, viewMode, index, unread, sheet) in frames {
                let model = NotchModel.preview(feed: feed, mode: mode, viewMode: viewMode, cardIndex: index, unread: unread, sheetOpen: sheet)
                guard write(scene(model, unread: unread, listEnd: false), name: name, to: out) else { return 1 }
            }
            let kept = [Bookmark(today[firstPrompt], date: feed.latest.date, added: Date(timeIntervalSince1970: 0))]
            let card = NotchModel.preview(feed: feed, mode: .expanded, viewMode: .cards, cardIndex: firstPrompt, unread: false, bookmarks: kept)
            let list = NotchModel.preview(feed: feed, mode: .expanded, viewMode: .list, unread: false, search: "", searchScope: .bookmarks, bookmarks: kept)
            for (name, model) in [("card\(firstPrompt)-bookmarked", card), ("bookmarks", list)] {
                guard write(scene(model, unread: false, listEnd: false), name: name, to: out) else { return 1 }
            }
            return 0
        }
        let oldest = feed.days.count - 1
        let longLinks = longestLinks(feed, prompt: false)
        let longPromptLinks = longestLinks(feed, prompt: true)
        let gregorian = Calendar(identifier: .gregorian)
        let nextDay = PopPolicy.releaseTime(for: feed.latest.date, calendar: gregorian)
            .flatMap { PopPolicy.nextMidnight(after: $0, calendar: gregorian) }
            .map { PopPolicy.localDayString(for: $0, calendar: gregorian) } ?? feed.latest.date
        let waitingSoon = WaitingStatus(waitingForDate: nextDay, isHeldForNineAM: false, isYesterday: true)
        let waitingNineAM = WaitingStatus(waitingForDate: nextDay, isHeldForNineAM: true, isYesterday: true)
        // name, mode, view, card, day, unread, a prompt just copied, the List's end, waiting status, placement
        let shots: [(String, NotchMode, ViewMode, Int, Int, Bool, Bool, Bool, WaitingStatus?, Placement)] = [
            ("1-pill-unread", .pill, .cards, 0, 0, true, false, false, nil, .notch),
            ("1b-pill-read-hover", .pill, .cards, 0, 0, false, false, false, nil, .notch),
            ("1c-pill-yesterday", .pill, .cards, 0, 0, false, false, false, waitingSoon, .notch),
            ("2-peek", .peek, .cards, 0, 0, true, false, false, nil, .notch),
            ("3a-list", .expanded, .list, 0, 0, false, false, false, nil, .notch),
            ("3a-list-waiting-soon", .expanded, .list, 0, 0, false, false, false, waitingSoon, .notch),
            ("3a-list-waiting-9am", .expanded, .list, 0, 0, false, false, false, waitingNineAM, .notch),
            ("3a2-list-prompts", .expanded, .list, 0, 0, false, false, true, nil, .notch),
            ("3a3-list-prompt-copied", .expanded, .list, 0, 0, false, true, true, nil, .notch),
            ("3b-cards-top-story", .expanded, .cards, 0, 0, false, false, false, nil, .notch),
            ("3b-cards-waiting-soon", .expanded, .cards, 0, 0, false, false, false, waitingSoon, .notch),
            ("3b-cards-waiting-9am", .expanded, .cards, 0, 0, false, false, false, waitingNineAM, .notch),
            ("3c-cards-builders", .expanded, .cards, builders, 0, false, false, false, nil, .notch),
            ("3d-cards-prompt", .expanded, .cards, last, 0, false, false, false, nil, .notch),
            ("3d2-cards-prompt-copied", .expanded, .cards, last, 0, false, true, false, nil, .notch),
            ("3d3-cards-first-prompt", .expanded, .cards, firstPrompt, 0, false, false, false, nil, .notch),
            ("3e-cards-long-links", .expanded, .cards, longLinks.card, longLinks.day, false, false, false, nil, .notch),
            ("3e2-cards-prompt-long-links", .expanded, .cards, longPromptLinks.card, longPromptLinks.day, false, false, false, nil, .notch),
            ("4a-list-yesterday", .expanded, .list, 0, 1, false, false, false, nil, .notch),
            ("4b-cards-oldest-day", .expanded, .cards, 0, oldest, false, false, false, nil, .notch),
            ("4b2-cards-middle-day", .expanded, .cards, 1, min(1, oldest), false, false, false, nil, .notch),
            ("4d-list-week-back", .expanded, .list, 0, min(6, oldest), false, false, false, nil, .notch),
            ("4c-cards-oldest-waiting", .expanded, .cards, 0, oldest, false, false, false, waitingSoon, .notch),
            ("5a-menubar-peek", .peek, .cards, 0, 0, true, false, false, nil, .menuBar),
            ("5b-menubar-cards", .expanded, .cards, 0, 0, false, false, false, nil, .menuBar),
            ("5c-menubar-list", .expanded, .list, 0, 0, false, false, false, nil, .menuBar),
        ]
        // The peek with a shorter and a longer top story than today's: the panel
        // fits the story, up to 4 lines, with the same room above the buttons.
        let peeks = [("2b-peek-short-story", 1), ("2c-peek-long-story", 4)].map { name, gists in
            (name, withTopStoryGist(feed, repeated: gists))
        }
        // A prompt card at each of its sizes, and a long one cut at 7 lines,
        // closed and with its sheet open.
        let long = withLongPrompt(feed)
        // name, feed, where, sheet open, a prompt just copied
        var prompts: [(String, Feed, (day: Int, card: Int), Bool, Bool)] = []
        if let short = prompt(in: feed, length: 1...140) { prompts.append(("3f1-cards-prompt-short", feed, short, false, false)) }
        if let medium = prompt(in: feed, length: 141...300) { prompts.append(("3f2-cards-prompt-medium", feed, medium, false, false)) }
        prompts.append(("3f3-cards-prompt-long", long.feed, long.at, false, false))
        prompts.append(("3f4-cards-prompt-sheet", long.feed, long.at, true, false))
        prompts.append(("3f5-cards-prompt-sheet-copied", long.feed, long.at, true, true))
        // "Show full story" over the top story
        prompts.append(("3g-cards-story-sheet", feed, (0, 0), true, false))

        let unsized = shots.map { ($0, feed, false) } + peeks.map { name, feed in
            ((name, NotchMode.peek, ViewMode.cards, 0, 0, true, false, false, WaitingStatus?.none, Placement.notch), feed, false)
        } + prompts.map { name, feed, at, sheet, copied in
            ((name, NotchMode.expanded, ViewMode.cards, at.card, at.day, false, copied, false, WaitingStatus?.none, Placement.notch), feed, sheet)
        }
            // List under the pointer: a story's Copy icon after its links, and a prompt's
            + [("3a6-list-story-hover", false), ("3a7-list-prompt-hover", true)].map { name, end in
                ((name, NotchMode.expanded, ViewMode.list, 0, 0, false, false, end, WaitingStatus?.none, Placement.notch), feed, false)
            }
            // List with the long prompt at the List's end, folded and opened
            + ["3a4-list-prompt-long", "3a5-list-prompt-long-open"].map {
                (($0, NotchMode.expanded, ViewMode.list, 0, long.at.day, false, false, true, WaitingStatus?.none, Placement.notch), long.feed, false)
            }
        // ⌘− at Small and ⌘+ at Large: the tip that says it's already there
        let limits = ["3a8-list-text-smallest", "3a9-list-text-largest"].map {
            (($0, NotchMode.expanded, ViewMode.list, 0, 0, false, false, false, WaitingStatus?.none, Placement.notch), feed, false)
        }
        // ⌘ held in List: each of the first nine items' ⌘1–⌘9, over its dot
        let shortcuts = [(("3a10-list-shortcuts", NotchMode.expanded, ViewMode.list, 0, 0, false, false, false, WaitingStatus?.none, Placement.notch), feed, false)]
        // The search just opened over the day ("esc" in its box, not "⌘F"), results from every day
        // (with ⌘ held, and in Menu Bar mode), a prompt among them, and nothing found;
        // then only Prompts, and nothing found in them; and a word with a typo in it
        let searches = [("3h-list-search-open", Placement.notch), ("3h2-list-search", .notch), ("3h3-list-search-shortcuts", .notch),
                        ("3h4-list-search-prompt", .notch), ("3h5-list-search-none", .notch), ("3h6-menubar-list-search", .menuBar),
                        ("3h7-list-search-section", .notch), ("3h8-list-search-section-none", .notch),
                        ("3h9-list-search-typo", .notch)].map {
            (($0.0, NotchMode.expanded, ViewMode.list, 0, 0, false, false, false, WaitingStatus?.none, $0.1), feed, false)
        }
        let all = unsized + limits + shortcuts + searches
        // List and the peek at the text sizes below Large: the same shots,
        // named "…-text-medium" and "…-text-small".
        let sized: Set<String> = ["2-peek", "2b-peek-short-story", "2c-peek-long-story",
                                  "3a-list", "3a2-list-prompts", "3a4-list-prompt-long", "3a5-list-prompt-long-open",
                                  "3a6-list-story-hover", "3a7-list-prompt-hover", "3a10-list-shortcuts", "3h2-list-search"]
        let runs = all.map { ($0, TextSize.large) } + [TextSize.medium, .small].flatMap { size in
            all.filter { sized.contains($0.0.0) }.map { ($0, size) }
        }
        for (((baseName, mode, viewMode, index, day, unread, copied, listEnd, waiting, placement), feed, sheet), textSize) in runs {
            let name = textSize == .large ? baseName : "\(baseName)-text-\(textSize.rawValue)"
            // The List item under the pointer: the top story, or the last prompt
            let hovered = baseName.hasSuffix("-hover") && viewMode == .list
                ? (listEnd ? feed.latest.cards.last { $0.item.isPrompt } : feed.latest.topStory)?.item.title : nil
            let limit: TextSize.Limit? = baseName.hasSuffix("-text-smallest") ? .smallest : baseName.hasSuffix("-text-largest") ? .largest : nil
            let search: String? = switch baseName {
            case "3h-list-search-open", "3h7-list-search-section": ""
            case "3h2-list-search", "3h3-list-search-shortcuts", "3h6-menubar-list-search": searchWord(in: feed)
            case "3h4-list-search-prompt": feed.days.lazy.flatMap(\.cards).first { $0.item.isPrompt }.map { "@\($0.item.handle)" }
            case "3h9-list-search-typo": searchTypo(in: feed)
            case "3h5-list-search-none", "3h8-list-search-section-none": "quantum toaster"
            default: nil
            }
            let model = NotchModel.preview(feed: feed, mode: mode, viewMode: viewMode, cardIndex: index, dayIndex: day, unread: unread, copied: copied, hovered: hovered, sheetOpen: sheet, waitingStatus: waiting, placement: placement,
                                           textSize: limit == .smallest ? .small : textSize, textSizeLimit: limit,
                                           shortcutHints: baseName.hasSuffix("-shortcuts"), search: search,
                                           searchSection: baseName.contains("-search-section") ? "Prompts of the day" : nil)
            if baseName.hasSuffix("-open"), feed.days.indices.contains(long.at.day), feed.days[long.at.day].cards.indices.contains(long.at.card) {
                model.toggleListPrompt(feed.days[long.at.day].cards[long.at.card].item.title)
            }
            let view = scene(model, unread: unread, listEnd: listEnd)
            guard write(view, name: name, to: out) else { return 1 }
        }

        // What's new from the right-click menu: one version (read up to
        // 0.2.16, running 0.2.17), and every version since 0.2.0 up to
        // 0.2.18, at its top and scrolled to its end.
        if let notes = WhatsNewNotes.shipped {
            let one = notes.sheet(lastSeen: "0.2.16", current: "0.2.17")
            let many = notes.sheet(lastSeen: "0.2.0", current: "0.2.18")
            // name, view, sheet, scrolled to the end, placement
            let sheets: [(String, ViewMode, WhatsNew.Sheet?, Bool, Placement)] = [
                ("7a-whats-new-cards", .cards, one, false, .notch),
                ("7b-whats-new-list", .list, one, false, .notch),
                ("7c-whats-new-since-cards", .cards, many, false, .notch),
                ("7d-whats-new-since-cards-end", .cards, many, true, .notch),
                ("7e-whats-new-since-list", .list, many, false, .notch),
                ("7f-whats-new-since-list-end", .list, many, true, .notch),
                ("7g-whats-new-menubar", .cards, one, false, .menuBar),
            ]
            for (name, viewMode, sheet, end, placement) in sheets {
                let model = NotchModel.preview(feed: feed, mode: .expanded, viewMode: viewMode, unread: false, placement: placement, whatsNew: sheet)
                guard write(scene(model, unread: false, listEnd: end), name: name, to: out) else { return 1 }
            }
        }

        // Keyboard Shortcuts, over both views, with ↓ for next, and in Menu Bar mode
        let shortcutSheets: [(String, ViewMode, CardArrowKeys, Placement)] = [
            ("9a-shortcuts-list", .list, .upForNext, .notch),
            ("9b-shortcuts-cards", .cards, .upForNext, .notch),
            ("9c-shortcuts-list-down-for-next", .list, .downForNext, .notch),
            ("9d-shortcuts-menubar", .list, .upForNext, .menuBar),
        ]
        for (name, viewMode, arrows, placement) in shortcutSheets {
            let model = NotchModel.preview(feed: feed, mode: .expanded, viewMode: viewMode, unread: false, placement: placement, shortcutsSheet: true)
            model.cardArrowKeys = arrows
            guard write(scene(model, unread: false, listEnd: false), name: name, to: out) else { return 1 }
        }
        let controlOff = NotchModel.preview(feed: feed, mode: .expanded, viewMode: .list, unread: false, shortcutsSheet: true)
        controlOff.opensWithControl = false
        guard write(scene(controlOff, unread: false, listEnd: false), name: "9e-shortcuts-control-off", to: out) else { return 1 }

        // An update: its button in both views and on an older day, then its
        // sheet, in Menu Bar mode too, without notes, installing, and with
        // skipped versions' notes.
        let ready = UpdateOffer(version: "1.0.11", notes: WhatsNewNotes.shipped?.update(from: "1.0.9", to: "1.0.11"))
        // 1.0.12 skipped on the way from 1.0.11, and more versions than fit.
        let skipped = UpdateOffer(version: "1.0.13", notes: WhatsNewNotes.shipped?.update(from: "1.0.11", to: "1.0.13"))
        let many = UpdateOffer(version: "1.0.13", notes: WhatsNewNotes.shipped?.update(from: "1.0.3", to: "1.0.13"))
        // name, view, day, offer, sheet, installing, placement
        let updates: [(String, ViewMode, Int, UpdateOffer, Bool, Updates.InstallStep?, Placement)] = [
            ("10a-update-button-cards", .cards, 0, ready, false, nil, .notch),
            ("10b-update-button-list", .list, 0, ready, false, nil, .notch),
            ("10c-update-button-older-day", .cards, min(2, oldest), ready, false, nil, .notch),
            ("10c2-update-button-oldest-day", .cards, oldest, ready, false, nil, .notch),
            ("10d-update-cards", .cards, 0, ready, true, nil, .notch),
            ("10e-update-list", .list, 0, ready, true, nil, .notch),
            ("10f-update-menubar", .cards, 0, ready, true, nil, .menuBar),
            ("10g-update-no-notes", .list, 0, UpdateOffer(version: "1.0.12", notes: nil), true, nil, .notch),
            ("10h-update-installing", .cards, 0, ready, true, .downloading(percent: 45), .notch),
            ("10i-update-skipped-cards", .cards, 0, skipped, true, nil, .notch),
            ("10j-update-skipped-list", .list, 0, skipped, true, nil, .notch),
            ("10k-update-skipped-many-list-end", .list, 0, many, true, nil, .notch),
        ]
        for (name, viewMode, day, offer, sheet, step, placement) in updates {
            let model = NotchModel.preview(feed: feed, mode: .expanded, viewMode: viewMode, dayIndex: day, unread: false, placement: placement, update: offer, updateSheet: sheet, installStep: step)
            guard write(scene(model, unread: false, listEnd: name.hasSuffix("-end")), name: name, to: out) else { return 1 }
        }

        // Dragging a story out: the one left behind in the notch, faded, and the
        // label that hangs under the pointer, drawn where the pointer might be
        // on its way to another app below the notch.
        let story = today.firstIndex { !$0.item.isPrompt } ?? 0
        let drags: [(String, ViewMode, Int)] = [
            ("6a-cards-drag-out", .cards, story),
            ("6b-list-drag-out", .list, story),
            ("6c-cards-drag-out-prompt", .cards, last),
        ]
        for (name, viewMode, index) in drags {
            let model = NotchModel.preview(feed: feed, mode: .expanded, viewMode: viewMode, cardIndex: index, unread: false, draggedCard: index)
            let size = NotchLayout.size(for: .expanded, model: model)
            let view = ZStack(alignment: .top) {
                Color(hex: "#3E5F91")
                Color(hex: "#22344F").frame(height: model.geometry.notchHeight)
                NotchRootView(model: model)
                DragChip(card: model.cards[index])
                    .offset(x: 150, y: size.height + 8)
            }
            .frame(width: 760, height: size.height + 150)
            .environment(\.colorScheme, .dark)
            .environment(\.isSnapshot, true)
            guard write(view, name: name, to: out) else { return 1 }
        }

        // Bookmarks: the icon filled under the pointer and on a card, then the
        // Bookmarks view, searched, narrowed to a section, with one just removed,
        // with nothing found and with none yet; and ⌘F, with an older bookmark
        // that matches best ahead of the feed's.
        let (short, kept) = withBookmarks(feed)
        let old = kept[kept.count - 1]
        // The start of its headline, as someone would type it
        let words = old.item.title.replacingOccurrences(of: "`", with: "").split(separator: " ").prefix(2).joined(separator: " ")
        let bookmarks: [(name: String, view: ViewMode, search: String?, scope: WeekSearch.Scope, section: String?, kept: [Bookmark], removed: [Bookmark], placement: Placement, size: TextSize)] = [
            ("8a-list-bookmarked-hover", .list, nil, .week, nil, kept, [], .notch, .large),
            ("8a2-list-bookmarked", .list, nil, .week, nil, kept, [], .notch, .large),
            ("8b-cards-bookmarked", .cards, nil, .week, nil, kept, [], .notch, .large),
            ("8c-bookmarks", .list, "", .bookmarks, nil, kept, [], .notch, .large),
            ("8c2-bookmarks-text-small", .list, "", .bookmarks, nil, kept, [], .notch, .small),
            ("8c3-menubar-bookmarks", .list, "", .bookmarks, nil, kept, [], .menuBar, .large),
            ("8d-bookmarks-search", .list, words, .bookmarks, nil, kept, [], .notch, .large),
            ("8d2-bookmarks-section", .list, "", .bookmarks, old.section.heading, kept, [], .notch, .large),
            ("8d3-bookmarks-search-none", .list, "quantum toaster", .bookmarks, nil, kept, [], .notch, .large),
            ("8e-bookmarks-removed", .list, "", .bookmarks, nil, [kept[0]] + kept.dropFirst(2), [kept[1]], .notch, .large),
            ("8f-bookmarks-none", .list, "", .bookmarks, nil, [], [], .notch, .large),
            ("8g-list-search-older-first", .list, words, .week, nil, kept, [], .notch, .large),
        ]
        for shot in bookmarks {
            let model = NotchModel.preview(feed: short, mode: .expanded, viewMode: shot.view, unread: false,
                                           hovered: shot.name.hasSuffix("-hover") ? kept[0].item.title : nil,
                                           placement: shot.placement, textSize: shot.size, search: shot.search, searchSection: shot.section,
                                           searchScope: shot.scope, bookmarks: shot.kept, removedBookmarks: shot.removed)
            guard write(scene(model, unread: false, listEnd: false), name: shot.name, to: out) else { return 1 }
        }
        // The same search as 3h2, with its second result bookmarked: its bookmark
        // stays lit with no pointer on it
        let word = searchWord(in: feed)
        if let results = WeekSearch.results(in: feed, for: word), results.count > 1 {
            let marked = NotchModel.preview(feed: feed, mode: .expanded, viewMode: .list, unread: false, search: word,
                                            bookmarks: [Bookmark(results[1].card, date: results[1].date, added: Date(timeIntervalSince1970: 0))])
            guard write(scene(marked, unread: false, listEnd: false), name: "8h-list-search-bookmarked", to: out) else { return 1 }
        }
        return 0
    }

    /// The feed's newest two days, and the top story of every day bookmarked,
    /// so most have left the feed; the oldest is put two months back.
    private static func withBookmarks(_ feed: Feed) -> (feed: Feed, bookmarks: [Bookmark]) {
        var short = feed
        short.days = Array(feed.days.prefix(2))
        var kept = feed.days.compactMap { day in day.topStory.map { Bookmark($0, date: day.date, added: Date(timeIntervalSince1970: 0)) } }
        if let last = kept.popLast() {
            let parts = last.date.split(separator: "-").compactMap { Int($0) }
            let month = parts[1] > 2 ? (parts[0], parts[1] - 2) : (parts[0] - 1, parts[1] + 10)
            kept.append(Bookmark(last.card, date: String(format: "%04d-%02d-15", month.0, month.1), added: last.added))
        }
        return (short, kept)
    }

    /// The panel in `model`'s state over a stand-in desktop and menu bar, with
    /// the menu bar icon in Menu Bar mode.
    private static func scene(_ model: NotchModel, unread: Bool, listEnd: Bool) -> some View {
        let placement = model.placement
        let size = NotchLayout.size(for: model.mode, model: model)
        let menuBarHeight: CGFloat = model.geometry.notchHeight
        let topGap: CGFloat = placement == .menuBar ? menuBarHeight + 6 : 0
        return ZStack(alignment: .top) {
            Color(hex: "#3E5F91")
            Color(hex: "#22344F").frame(height: menuBarHeight)
            if placement == .menuBar {
                HStack(spacing: 5) {
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 1.1, style: .continuous)
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 4, height: 4)
                        }
                    }
                    if unread {
                        Text("\(model.feed?.latest.count ?? 0)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
                .padding(.trailing, 18)
                .frame(height: menuBarHeight)
            }
            NotchRootView(model: model)
                .padding(.top, topGap)
                .padding(.trailing, placement == .menuBar ? 12 : 0)
        }
        .frame(width: 760, height: topGap + size.height + 40)
        .environment(\.colorScheme, .dark)
        .environment(\.isSnapshot, true)
        .environment(\.snapshotListEnd, listEnd)
    }

    private static func write(_ view: some View, name: String, to out: URL) -> Bool {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.isOpaque = true
        guard let image = renderer.cgImage else {
            print("Couldn't render \(name)")
            return false
        }
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        let file = out.appendingPathComponent("\(name).png")
        try? png?.write(to: file)
        print(file.path)
        return true
    }

    /// A word for the search shots that finds stories on more than one day:
    /// the first of a few names the Daily often has that does, else the top story's handle.
    private static func searchWord(in feed: Feed) -> String {
        for word in ["Gemini", "Claude", "OpenAI", "Opus", "agent"] {
            if let results = WeekSearch.results(in: feed, for: word), Set(results.map(\.date)).count > 1, results.count >= 4 { return word }
        }
        return feed.latest.topStory.map { "@\($0.item.handle)" } ?? "AI"
    }

    /// A word for the typo's shot: the top story's @handle, or another item's,
    /// with its last letter wrong, that finds nothing but what it's a typo of.
    private static func searchTypo(in feed: Feed) -> String {
        let index = WeekSearch.Index(feed: feed)
        let handles = feed.days.lazy.flatMap(\.cards).map(\.item.handle)
        return handles.first { handle in
            guard let results = index.results(for: handle.dropLast() + "q"), !results.isEmpty else { return false }
            return results.allSatisfy { $0.mended?.lowercased() == handle.lowercased() }
        }.map { $0.dropLast() + "q" } ?? "Gemni"
    }

    /// The story (or prompt) card whose "@handle · link ↗ · link ↗" row is
    /// longest in the whole feed, where the row has to wrap.
    private static func longestLinks(_ feed: Feed, prompt: Bool) -> (day: Int, card: Int) {
        var best = (day: 0, card: 0, length: -1)
        for (day, entry) in feed.days.enumerated() {
            for (card, item) in entry.cards.map(\.item).enumerated() where item.isPrompt == prompt {
                let length = item.handle.count + item.extras.reduce(0) { $0 + $1.label.count + 5 }
                if length > best.length { best = (day, card, length) }
            }
        }
        return (best.day, best.card)
    }

    /// The first prompt, newest day first, whose length is in `length`.
    private static func prompt(in feed: Feed, length: ClosedRange<Int>) -> (day: Int, card: Int)? {
        for (day, entry) in feed.days.enumerated() {
            if let card = entry.cards.firstIndex(where: { $0.item.isPrompt && length.contains($0.item.title.count) }) {
                return (day, card)
            }
        }
        return nil
    }

    /// The newest prompt long enough to be cut at 7 lines (over 600 characters),
    /// or failing that the longest, said over until it is.
    private static func withLongPrompt(_ feed: Feed) -> (feed: Feed, at: (day: Int, card: Int)) {
        if let long = prompt(in: feed, length: 601...Int.max) { return (feed, long) }
        var best: (day: Int, card: Int, length: Int)?
        for (day, entry) in feed.days.enumerated() {
            for (card, item) in entry.cards.map(\.item).enumerated() where item.isPrompt && item.title.count > (best?.length ?? 0) {
                best = (day, card, item.title.count)
            }
        }
        guard let best else { return (feed, (0, 0)) }
        var feed = feed
        var seen = 0
        for s in feed.days[best.day].sections.indices {
            for i in feed.days[best.day].sections[s].items.indices {
                if seen == best.card {
                    let title = feed.days[best.day].sections[s].items[i].title
                    feed.days[best.day].sections[s].items[i].title = Array(repeating: title, count: 600 / best.length + 1).joined(separator: "\n\n")
                }
                seen += 1
            }
        }
        return (feed, (best.day, best.card))
    }

    /// The feed with the latest day's top story's gist cut to a third
    /// (`repeated: 1`) or said several times over, to try other lengths.
    private static func withTopStoryGist(_ feed: Feed, repeated: Int) -> Feed {
        var feed = feed
        guard let s = feed.days[0].sections.firstIndex(where: { $0.items.contains { !$0.isPrompt } }),
              let i = feed.days[0].sections[s].items.firstIndex(where: { !$0.isPrompt }),
              let gist = feed.days[0].sections[s].items[i].gist
        else { return feed }
        let words = gist.split(separator: " ")
        let short = words.prefix(max(1, words.count / 3)).joined(separator: " ") + "."
        feed.days[0].sections[s].items[i].gist = repeated == 1 ? short : Array(repeating: gist, count: repeated).joined(separator: " ")
        return feed
    }
}
#endif
