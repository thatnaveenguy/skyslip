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
    /// (`localizedStandardContains`). Nil for a query with no words, when the
    /// day shows as it is.
    public static func results(in feed: Feed, for query: String) -> [Result]? {
        let words = terms(query)
        guard !words.isEmpty else { return nil }
        var results: [Result] = []
        for day in feed.days {
            for card in day.cards where matches(card.item, words) {
                results.append(Result(date: day.date, card: card))
            }
        }
        return results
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
