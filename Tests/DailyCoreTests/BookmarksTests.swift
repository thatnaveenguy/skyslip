import Foundation
import XCTest
@testable import DailyCore

final class BookmarksTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("bookmarks.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("bookmarks-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func bookmark(_ name: String, date: String = "2026-12-25", added: TimeInterval = 0, url: String? = nil) -> Bookmark {
        let item = Feed.Item(kind: "story", title: name, gist: "Why", handle: "someone",
                             url: URL(string: url ?? "https://x.com/i/\(name)")!, extras: [.init(label: "Docs", url: URL(string: "https://example.com")!)])
        let section = Feed.Section(heading: "Builders", shades: ["#111111", "#222222"], ink: "#ffffff", accent: "#333333", items: [item, item])
        return Bookmark(Card(id: 4, section: section, item: item, indexInSection: 1, dayCount: 9), date: date, added: Date(timeIntervalSince1970: added))
    }

    private func asides() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("bookmarks-unreadable-") }
    }

    func testNewestDayFirstThenLatestBookmarked() {
        var bookmarks = Bookmarks([bookmark("old", date: "2026-11-24", added: 9), bookmark("a", added: 1)])
        bookmarks.add(bookmark("b", added: 2))
        bookmarks.add(bookmark("middle", date: "2026-12-01", added: 3))
        XCTAssertEqual(bookmarks.all.map(\.item.title), ["b", "a", "middle", "old"])
    }

    func testAPostIsKeptOnceAndGoesBackWhereItWas() throws {
        var bookmarks = Bookmarks([bookmark("a", added: 1), bookmark("b", added: 2), bookmark("c", added: 3)])
        let all = bookmarks
        bookmarks.add(bookmark("reworded", added: 4, url: "https://x.com/i/b"))
        XCTAssertEqual(bookmarks, all)
        let removed = try XCTUnwrap(bookmarks.remove(bookmark("b").item))
        XCTAssertFalse(bookmarks.contains(removed.item))
        XCTAssertNil(bookmarks.remove(removed.item))
        bookmarks.add(removed)
        XCTAssertEqual(bookmarks, all)
    }

    func testKeepsTheWholePostAndItsPlace() throws {
        let store = BookmarkStore(directory: directory)
        XCTAssertEqual(store.load(), Bookmarks())
        let saved = Bookmarks([bookmark("a", added: 1), bookmark("b", date: "2026-11-24", added: 2)])
        XCTAssertTrue(store.save(saved))
        let loaded = BookmarkStore(directory: directory).load()
        XCTAssertEqual(loaded, saved)
        let card = try XCTUnwrap(loaded.all.first?.card)
        XCTAssertEqual(card.position, "5 / 9")
        XCTAssertEqual(card.shade, "#222222")
        XCTAssertEqual(card.section.items.count, 1)
        XCTAssertEqual(card.item.extras.count, 1)
    }

    func testAnUnreadableFileIsPutAsideNotWrittenOver() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for text in ["not json", #"{"version":2,"bookmarks":[]}"#] {
            try Data(text.utf8).write(to: file)
            let store = BookmarkStore(directory: directory)
            XCTAssertEqual(store.load(), Bookmarks())
            let aside = try XCTUnwrap(asides().first)
            XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(aside), encoding: .utf8), text)
            XCTAssertTrue(store.save(Bookmarks([bookmark("a")])))
            try FileManager.default.removeItem(at: directory.appendingPathComponent(aside))
        }
    }

    func testOneBadBookmarkDoesntLoseTheRest() throws {
        let store = BookmarkStore(directory: directory)
        XCTAssertTrue(store.save(Bookmarks([bookmark("good"), bookmark("bad", url: "file:///etc/hosts")])))
        XCTAssertEqual(BookmarkStore(directory: directory).load().all.map(\.item.title), ["good"])
        XCTAssertEqual(try asides().count, 1, "a copy is kept")
    }

    func testAFailedSaveSaysSo() throws {
        try Data().write(to: directory)
        XCTAssertFalse(BookmarkStore(directory: directory).save(Bookmarks([bookmark("a")])))
    }

    func testGroups() {
        // The same with a week in the feed and with a month
        for oldest in ["2026-12-19", "2026-11-26"] {
            let feed = Feed(version: 1, days: ["2026-12-25", oldest].map { Feed.Day(date: $0, sections: []) })
            XCTAssertEqual(["2026-12-25", "2026-12-19", "2026-12-18", "2026-11-30", "2025-12-31"].map { Bookmarks.group(of: $0, in: feed) },
                           ["This week", "This week", "Earlier in December", "November", "December 2025"], oldest)
        }
    }

    func testABookmarkFromADayHeldAgainIsStillThisWeek() {
        // Bookmarked on the 25th, then west, where the 25th waits for 9:00 AM
        let feed = Feed(version: 1, days: [Feed.Day(date: "2026-12-24", sections: [])])
        XCTAssertEqual(["2026-12-25", "2026-12-24", "2026-12-18", "2026-12-17"].map { Bookmarks.group(of: $0, in: feed) },
                       ["This week", "This week", "This week", "Earlier in December"])
    }
}
