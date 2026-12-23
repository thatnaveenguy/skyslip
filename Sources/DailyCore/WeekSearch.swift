import Foundation

/// ⌘F in the open day: every item of the week in the feed, filtered by what's
/// typed, in memory. A week is about a hundred items, so a plain scan per
/// keystroke is far quicker than a frame; there's no index to build or keep,
/// and nothing runs until someone types.
public enum WeekSearch {
    /// One item that matches, with the day it's from.
    public struct Result: Equatable, Sendable, Identifiable {
        /// `YYYY-MM-DD`
        public let date: String
        /// The item as its own day has it: its section, colour and place in
        /// that day, for its row and for dragging it out.
        public let card: Card
        /// Unique across the week: the day and the item's place in it.
        public var id: String { "\(date)-\(card.id)" }
    }

    /// The items of `feed` that match `query`, newest day first and in page
    /// order within a day. Each word of the query has to be found somewhere in
    /// the item's headline (a prompt's text), its gist or its @handle,
    /// ignoring case and accents, as Finder's search does
    /// (`localizedStandardContains`). With a `section` (its heading), only that
    /// section's items, all of them until something is typed. Nil for a query
    /// with no words and no section, when the day shows as it is.
    public static func results(in feed: Feed, for query: String, section: String? = nil) -> [Result]? {
        let words = terms(query)
        guard !words.isEmpty || section != nil else { return nil }
        var results: [Result] = []
        for day in feed.days {
            for card in day.cards where (section == nil || card.section.heading == section) && matches(card.item, words) {
                results.append(Result(date: day.date, card: card))
            }
        }
        return results
    }

    /// A section to narrow the search to, as its menu lists it.
    public struct SectionChoice: Equatable, Sendable, Identifiable {
        public let heading: String
        /// The section's colour, as its bullets have it.
        public let mark: String
        /// How many items it has this week.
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

    /// A section's name where it stands for the whole week: "Prompts of the
    /// day" is "Prompts".
    public static func name(ofSection heading: String) -> String {
        let daily = " of the day"
        return heading.hasSuffix(daily) ? String(heading.dropLast(daily.count)) : heading
    }

    /// The query's words. A leading "@" stays: it only matches a handle.
    public static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ item: Feed.Item, _ words: [String]) -> Bool {
        // Backticks only mark code; nobody types them.
        let haystack = [item.title, item.gist ?? "", "@\(item.handle)"]
            .joined(separator: "\n")
            .replacingOccurrences(of: "`", with: "")
        return words.allSatisfy { haystack.localizedStandardContains($0) }
    }
}
