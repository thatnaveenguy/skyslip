import Foundation

/// ⌘F in the open day: every item of the week in the feed, and the bookmarks
/// that have left it, filtered by what's typed, in memory, the closest match
/// first. A week is about a hundred items, so a plain scan per keystroke is far
/// quicker than a frame. The text to scan is made ready once per search
/// (`Index`), and nothing runs until someone types.
public enum WeekSearch {
    /// Where a search looks.
    public enum Scope: Equatable, Sendable {
        /// The days in the feed, and once something's typed, older bookmarks too.
        case week
        /// Only what's bookmarked, all of it until something is typed.
        case bookmarks
    }

    /// One item that matches, with the day it's from.
    public struct Result: Equatable, Sendable, Identifiable {
        /// `YYYY-MM-DD`
        public let date: String
        /// The item as its own day has it: its section, colour and place in
        /// that day, for its row and for dragging it out.
        public let card: Card
        /// Unique across the week and the bookmarks.
        public let id: String
        /// A bookmark whose day has left the feed.
        public let isOlder: Bool
        /// What to tint in it. Nil when nothing's typed.
        public var highlight: SearchHighlight?

        init(date: String, card: Card) {
            self.date = date
            self.card = card
            id = "\(date)-\(card.id)"
            isOlder = false
        }

        init(_ bookmark: Bookmark, isOlder: Bool) {
            date = bookmark.date
            card = bookmark.card
            id = "bookmark-\(bookmark.id)"
            self.isOlder = isOlder
        }
    }

    /// The items a search looks through, their text ready to compare.
    public struct Index: Sendable {
        private struct Entry: Sendable {
            let result: Result
            /// The headline (a prompt's summary) and the @handle
            let head: [Unicode.Scalar]
            /// The gist, or the prompt itself
            let rest: [Unicode.Scalar]
        }

        private let scope: Scope
        private let entries: [Entry]

        /// `bookmarks` in the order they're shown: newest day first.
        public init(feed: Feed, bookmarks: [Bookmark] = [], scope: Scope = .week) {
            self.scope = scope
            let inFeed = Set(feed.days.lazy.flatMap(\.sections).flatMap(\.items).map(\.url))
            let kept = bookmarks.map { Result($0, isOlder: !inFeed.contains($0.id)) }
            let results = switch scope {
            case .week: feed.days.flatMap { day in day.cards.map { Result(date: day.date, card: $0) } } + kept.filter(\.isOlder)
            case .bookmarks: kept
            }
            entries = results.map { result in
                let item = result.card.item
                let (headline, rest) = item.isPrompt ? (item.gist ?? "", item.title) : (item.title, item.gist ?? "")
                // Kept apart by a character nobody types, so no phrase runs from one into the other
                return Entry(result: result, head: SearchText("\(headline)\u{0}@\(item.handle)").scalars, rest: SearchText(rest).scalars)
            }
        }

        /// The items that match `query`, the closest first (`SearchMatch`) and
        /// the newest first among equals. Every word of the query but the small
        /// ones has to be somewhere in the item's headline, its gist (a prompt's
        /// text) or its @handle, ignoring case and accents. With a `section`
        /// (its heading), only that section's items. Until something is typed,
        /// all of them, newest day first and in page order within a day, or in
        /// `.week` with no section nil, when the day shows as it is.
        public func results(for query: String, section: String? = nil) -> [Result]? {
            let query = SearchQuery(query)
            let entries = section.map { section in self.entries.filter { $0.result.card.section.heading == section } } ?? self.entries
            guard !query.isEmpty else {
                if scope == .bookmarks { return entries.map(\.result) }
                return section == nil ? nil : entries.map(\.result).filter { !$0.isOlder }
            }
            let phrase = SearchHighlight(terms: [Array(query.words.joined(separator: [" "]))])
            let words = SearchHighlight(terms: query.needed)
            let matches = entries.enumerated().compactMap { index, entry in
                SearchMatch(query, head: entry.head, rest: entry.rest).map { (match: $0, index: index, result: entry.result) }
            }
            return matches.sorted { a, b in
                if a.match != b.match { return a.match < b.match }
                return a.result.date == b.result.date ? a.index < b.index : a.result.date > b.result.date
            }.map { found in
                var result = found.result
                result.highlight = found.match.isPhrase ? phrase : words
                return result
            }
        }
    }

    /// `Index.results`, for a single search of the week.
    public static func results(in feed: Feed, for query: String, section: String? = nil) -> [Result]? {
        Index(feed: feed).results(for: query, section: section)
    }

    /// A section to narrow the search to, as its menu lists it.
    public struct SectionChoice: Equatable, Sendable, Identifiable {
        public let heading: String
        /// The section's colour, as its bullets have it.
        public let mark: String
        /// How many items it has.
        public let count: Int
        public var id: String { heading }
        public var name: String { WeekSearch.name(ofSection: heading) }
    }

    /// Every section of the week, in page order. A day only has the sections it
    /// has news for, so the order is worked out from all the days together: a
    /// section comes next once no day has another one still to come before it.
    public static func sections(in feed: Feed) -> [SectionChoice] {
        var days = feed.days.map { $0.sections.map(\.heading) }.filter { !$0.isEmpty }
        var headings: [String] = []
        while let first = days.first?.first {
            let next = days.lazy.map { $0[0] }.first { heading in !days.contains { $0.dropFirst().contains(heading) } } ?? first
            headings.append(next)
            days = days.map { $0.filter { $0 != next } }.filter { !$0.isEmpty }
        }
        let all = feed.days.flatMap(\.sections)
        return headings.map { heading in
            let same = all.filter { $0.heading == heading }
            return SectionChoice(heading: heading, mark: same[0].mark, count: same.reduce(0) { $0 + $1.items.count })
        }
    }

    /// Every section of the bookmarks, in the week's order, then any the week
    /// doesn't have.
    public static func sections(of bookmarks: [Bookmark], in feed: Feed) -> [SectionChoice] {
        let all = Dictionary(grouping: bookmarks, by: \.section.heading)
        let week = sections(in: feed).map(\.heading)
        let headings = week.filter { all[$0] != nil } + all.keys.filter { !week.contains($0) }.sorted()
        return headings.compactMap { heading in
            all[heading].map { SectionChoice(heading: heading, mark: $0[0].section.mark, count: $0.count) }
        }
    }

    /// A section's name where it stands for the whole week: "Prompts of the
    /// day" is "Prompts".
    public static func name(ofSection heading: String) -> String {
        let daily = " of the day"
        return heading.hasSuffix(daily) ? String(heading.dropLast(daily.count)) : heading
    }
}
