import Foundation

/// A story or prompt someone kept, whole: the feed only holds recent days, so a
/// link back into it would lose the headline and gist once its day drops out.
public struct Bookmark: Codable, Equatable, Sendable, Identifiable {
    /// The day it's from, `YYYY-MM-DD`.
    public let date: String
    /// When it was bookmarked.
    public let added: Date
    /// Its section, for its name and colours, with only this item in it.
    public let section: Feed.Section
    /// Where it was in its day and section, so its poster keeps its number and shade.
    private let place: Place

    private struct Place: Codable, Equatable {
        let id, indexInSection, dayCount: Int
    }

    public var item: Feed.Item { section.items[0] }
    /// The post's address: it stays the same if the headline is corrected.
    public var id: URL { item.url }
    /// The item as its own day had it, for its row and for dragging it out.
    public var card: Card {
        Card(id: place.id, section: section, item: item, indexInSection: place.indexInSection, dayCount: place.dayCount)
    }

    public init(_ card: Card, date: String, added: Date) {
        var section = card.section
        section.items = [card.item]
        self.date = date
        self.added = added
        self.section = section
        place = Place(id: card.id, indexInSection: card.indexInSection, dayCount: card.dayCount)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        date = try values.decode(String.self, forKey: .date)
        added = try values.decode(Date.self, forKey: .added)
        section = try values.decode(Feed.Section.self, forKey: .section)
        place = try values.decode(Place.self, forKey: .place)
        // Links are opened, so the same rule as for the feed's
        guard place.indexInSection >= 0, section.items.count == 1, section.items[0].url.isSafeHTTPS, section.items[0].extras.allSatisfy(\.url.isSafeHTTPS) else {
            throw DecodingError.dataCorruptedError(forKey: .section, in: values, debugDescription: "not one item with https links in a real place")
        }
    }
}

/// What someone has bookmarked.
public struct Bookmarks: Equatable, Sendable {
    /// Newest day first, and within a day the latest bookmarked first.
    public private(set) var all: [Bookmark] = []
    private var ids: Set<URL> = []

    public init(_ bookmarks: [Bookmark] = []) {
        for bookmark in bookmarks where ids.insert(bookmark.id).inserted { all.append(bookmark) }
        all.sort(by: Self.isBefore)
    }

    public func contains(_ item: Feed.Item) -> Bool { ids.contains(item.url) }

    public mutating func add(_ bookmark: Bookmark) {
        guard ids.insert(bookmark.id).inserted else { return }
        all.insert(bookmark, at: all.firstIndex { Self.isBefore(bookmark, $0) } ?? all.count)
    }

    /// Takes the item's bookmark out and returns it, to put back with `add`.
    @discardableResult public mutating func remove(_ item: Feed.Item) -> Bookmark? {
        guard ids.remove(item.url) != nil, let index = all.firstIndex(where: { $0.id == item.url }) else { return nil }
        return all.remove(at: index)
    }

    private static func isBefore(_ a: Bookmark, _ b: Bookmark) -> Bool {
        a.date == b.date ? a.added > b.added : a.date > b.date
    }

    private static let months = ["January", "February", "March", "April", "May", "June",
                                 "July", "August", "September", "October", "November", "December"]

    /// The label a day's bookmarks go under: "This week" for the feed's newest day
    /// and the six before it, however many days the feed holds, then "Earlier in
    /// December", "November", and last year's "December 2025".
    public static func group(of date: String, in feed: Feed) -> String {
        let latest = feed.latest.date
        if DayFormat.isInWeek(date, upTo: latest) { return "This week" }
        let parts = date.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), months.indices.contains(month - 1) else { return date }
        let name = months[month - 1]
        if latest.hasPrefix(date.prefix(7)) { return "Earlier in \(name)" }
        return latest.hasPrefix(date.prefix(4)) ? name : "\(name) \(parts[0])"
    }
}

/// Keeps the bookmarks in one file on this Mac. Read once, when the day is
/// first opened, and written when one is added or removed.
public final class BookmarkStore {
    private struct File: Codable {
        var version = 1
        var bookmarks: [Lenient]
    }

    /// A bookmark that can't be read is left out rather than losing them all.
    private struct Lenient: Codable {
        var bookmark: Bookmark?
        init(_ bookmark: Bookmark) { self.bookmark = bookmark }
        init(from decoder: Decoder) throws { bookmark = try? Bookmark(from: decoder) }
        func encode(to encoder: Encoder) throws { try bookmark?.encode(to: encoder) }
    }

    private let file: URL
    /// False if there's a file here that couldn't be read or put aside: it's
    /// never written over.
    private var canSave = true

    public init(directory: URL) {
        file = directory.appendingPathComponent("bookmarks.json")
    }

    /// What's saved, or nothing. A file that isn't one of ours any more is
    /// renamed, not deleted, so the next bookmark can't write over it.
    public func load() -> Bookmarks {
        guard FileManager.default.fileExists(atPath: file.path) else { return Bookmarks() }
        do {
            let saved = try JSONDecoder().decode(File.self, from: Data(contentsOf: file))
            guard saved.version == 1 else { throw CocoaError(.fileReadUnknown) }
            if saved.bookmarks.contains(where: { $0.bookmark == nil }) { try? FileManager.default.copyItem(at: file, to: aside()) }
            return Bookmarks(saved.bookmarks.compactMap(\.bookmark))
        } catch {
            do { try FileManager.default.moveItem(at: file, to: aside()) } catch { canSave = false }
            return Bookmarks()
        }
    }

    /// False if they couldn't be written, and what was saved before still is.
    public func save(_ bookmarks: Bookmarks) -> Bool {
        guard canSave else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(File(bookmarks: bookmarks.all.map(Lenient.init))).write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func aside() -> URL {
        file.deletingLastPathComponent().appendingPathComponent("bookmarks-unreadable-\(Int(Date().timeIntervalSince1970)).json")
    }
}
