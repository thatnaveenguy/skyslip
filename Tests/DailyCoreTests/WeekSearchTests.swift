import Foundation
import XCTest
@testable import DailyCore

final class WeekSearchTests: XCTestCase {
    private func feed() throws -> Feed {
        try Feed.decode(fixture())
    }

    func testNoWordsMeansNoSearch() throws {
        let feed = try feed()
        XCTAssertNil(WeekSearch.results(in: feed, for: ""))
        XCTAssertNil(WeekSearch.results(in: feed, for: "   \n"))
    }

    func testFindsItemsFromEveryDayWithUniqueIDs() throws {
        let results = try XCTUnwrap(WeekSearch.results(in: try feed(), for: "opus"))
        XCTAssertGreaterThan(Set(results.map(\.date)).count, 1, "more than one day has Opus in it")
        XCTAssertEqual(Set(results.map(\.id)).count, results.count, "ids are unique across the feed")
    }

    // MARK: The closest first

    private func item(_ title: String, _ gist: String? = nil, handle: String = "someone") -> Feed.Item {
        Feed.Item(kind: "story", title: title, gist: gist, handle: handle,
                  url: URL(string: "https://x.com/i/\(abs(title.hashValue))")!, extras: [])
    }

    /// One item a day, the first the newest.
    private func week(_ items: [Feed.Item]) -> Feed {
        Feed(version: 1, days: items.enumerated().map { index, item in
            Feed.Day(date: "2026-12-\(25 - index)", sections: [Feed.Section(heading: "News", shades: ["#112233"], ink: "#ffffff", items: [item])])
        })
    }

    private func titles(_ items: [Feed.Item], _ query: String) -> [String]? {
        WeekSearch.results(in: week(items), for: query)?.map(\.card.item.title)
    }

    func testWordsTogetherThenSideBySideThenApart() {
        let apart = item("An agent that learns every new skill")
        let nearer = item("The agent has a skill")
        let run = item("A new coding agent, and its creator")
        let phrase = item("A coding agent creator")
        XCTAssertEqual(titles([apart, nearer, phrase], "agent skill"), [nearer, apart].map(\.title))
        XCTAssertEqual(titles([run, phrase], "coding agent creator"), [phrase, run].map(\.title))
        XCTAssertEqual(titles([item("creator of an agent for coding"), run, phrase], "coding agent creator"),
                       [phrase.title, run.title, "creator of an agent for coding"])
    }

    func testWholeWordsAndPluralsBeforePartsOfWords() {
        XCTAssertEqual(titles([item("They start now"), item("An artist"), item("New arts"), item("The art")], "art"),
                       ["New arts", "The art", "An artist", "They start now"])
    }

    func testHeadlineOrHandleBeforeGistThenNewest() {
        XCTAssertEqual(titles([item("A", "about codex"), item("Codex one"), item("B", handle: "codex"), item("Codex two")], "codex"),
                       ["Codex one", "B", "Codex two", "A"])
    }

    func testSmallWordsCanBeMissingButOthersCant() {
        XCTAssertEqual(titles([item("Codex Mac app"), item("Codex for Windows"), item("Codex for the Mac")], "codex for mac"),
                       ["Codex for the Mac", "Codex Mac app"])
        XCTAssertEqual(titles([item("For you"), item("You")], "for"), ["For you"], "unless they're all there is")
    }

    func testHyphensAndCurlyApostrophesAreOptional() {
        XCTAssertEqual(titles([item("An open-source model"), item("It’s open")], "open source"), ["An open-source model"])
        XCTAssertEqual(titles([item("It’s open")], "it's"), ["It’s open"])
    }

    func testNoPhraseRunsFromTheHeadlineIntoTheGist() throws {
        let split = item("A new agent", "skill of the day"), whole = item("One agent skill")
        XCTAssertEqual(titles([split, whole], "agent skill"), [whole, split].map(\.title))
    }

    // MARK: What's tinted

    private func tinted(_ item: Feed.Item, _ query: String) throws -> [String] {
        let result = try XCTUnwrap(WeekSearch.results(in: week([item]), for: query)?.first)
        let scalars = Array(item.title.unicodeScalars)
        return try XCTUnwrap(result.highlight).ranges(in: item.title).map { range in
            String(String.UnicodeScalarView(scalars[range]))
        }
    }

    func testTintsThePhraseOrElseTheWords() throws {
        XCTAssertEqual(try tinted(item("An agent for agent skills"), "agent skill"), ["agent skills"])
        XCTAssertEqual(try tinted(item("Skills for an Agent"), "agent skill"), ["Skills", "Agent"])
        XCTAssertEqual(try tinted(item("Art to start with"), "art"), ["Art"], "inside a word only with nothing better")
        XCTAssertEqual(try tinted(item("Restarts"), "art"), ["art"])
        XCTAssertEqual(try tinted(item("🎉 Le café `ouvert`"), "cafe ouvert"), ["café `ouvert"])
    }

    // MARK: Typos

    private func mended(_ items: [Feed.Item], _ query: String) -> [String]? {
        WeekSearch.results(in: week(items), for: query)?.map { "\($0.card.item.title): \($0.mended ?? "exact")" }
    }

    func testForgivesOneWrongMissingExtraOrSwappedLetter() {
        let items = [item("Claude one"), item("Two", handle: "poteto")]
        for typo in ["cluade", "clauda", "clade", "claaude", "xlaude", "CLUADE"] {
            XCTAssertEqual(mended(items, typo), ["Claude one: claude"], typo)
        }
        XCTAssertEqual(mended(items, "poteta"), ["Two: poteto"])
        XCTAssertEqual(mended(items, "@poteta"), ["Two: @poteto"])
        XCTAssertEqual(mended(items, "cluaed"), [], "two typos")
    }

    func testAnExactMatchIsNeverGuessedAt() {
        XCTAssertEqual(mended([item("Codex"), item("The code")], "code"), ["The code: exact", "Codex: exact"])
        XCTAssertEqual(mended([item("Codex"), item("Codec")], "codec"), ["Codec: exact"])
        XCTAssertEqual(mended([item("Codex one"), item("Claude two")], "codex claude"), [], "both are spelled right")
    }

    func testTheLikeliestSpellingComesFirst() {
        XCTAssertEqual(mended([item("The code"), item("Codex")], "codx"), ["Codex: codex", "The code: code"])
        XCTAssertEqual(mended([item("A cat's tail"), item("A mail"), item("More mail")], "xail"),
                       ["A mail: mail", "More mail: mail", "A cat's tail: tail"], "then the one the news has most")
    }

    func testShortWordsAndNumbersArentGuessedAt() {
        XCTAssertEqual(mended([item("The art of code")], "arx"), [])
        XCTAssertEqual(mended([item("An art")], "artt"), [])
        XCTAssertEqual(mended([item("Llama4 in 2026")], "llama3"), [])
        XCTAssertEqual(mended([item("Llama4 in 2026")], "2025"), [])
    }

    func testMendsOnlyTheWrongWordOfSeveral() throws {
        let items = [item("Codex pricing"), item("Codex for Mac"), item("An open-source model")]
        XCTAssertEqual(mended(items, "codex pricng"), ["Codex pricing: codex pricing"])
        XCTAssertEqual(mended(items, "open-suorce"), ["An open-source model: open source"])
        XCTAssertEqual(mended(items, "codex zzzzqx"), [])
        XCTAssertEqual(try tinted(item("Codex pricing"), "pricng"), ["pricing"])
    }

    func testMendsWithinTheSectionAndTheBookmarks() throws {
        let feed = try feed()
        let found = try XCTUnwrap(WeekSearch.results(in: feed, for: "poteta"))
        XCTAssertEqual(Set(found.map(\.mended)), ["poteto"])
        XCTAssertEqual(found.map(\.id), WeekSearch.results(in: feed, for: "poteto")?.map(\.id))
        let section = found[0].card.section.heading
        let inSection = try XCTUnwrap(WeekSearch.results(in: feed, for: "poteta", section: section))
        XCTAssertEqual(inSection, found.filter { $0.card.section.heading == section })

        let kept = [Bookmark(found[0].card, date: found[0].date, added: Date())]
        XCTAssertEqual(WeekSearch.Index(feed: feed, bookmarks: kept, scope: .bookmarks).results(for: "poteta")?.map(\.mended), ["poteto"])
    }

    // MARK: With bookmarks

    func testOlderBookmarksAreRankedWithTheWeekAndTheWeeksOwnShowOnce() throws {
        let feed = week([item("An agent that learns a skill"), item("Another story")])
        let old = item("Agent skill")
        let section = Feed.Section(heading: "News", shades: ["#112233"], ink: "#ffffff", items: [old])
        let bookmarks = Bookmarks([
            Bookmark(feed.days[0].cards[0], date: feed.days[0].date, added: Date()),
            Bookmark(Card(id: 3, section: section, item: old, indexInSection: 0, dayCount: 9), date: "2026-11-24", added: Date()),
        ]).all
        let everything = WeekSearch.Index(feed: feed, bookmarks: bookmarks)
        let found = try XCTUnwrap(everything.results(for: "agent skill"))
        XCTAssertEqual(found.map(\.date), ["2026-11-24", "2026-12-25"])
        XCTAssertEqual(found.map(\.isOlder), [true, false])
        XCTAssertNil(everything.results(for: ""))
        XCTAssertEqual(everything.results(for: "", section: "News")?.count, 2, "a section alone is the feed's")

        let kept = WeekSearch.Index(feed: feed, bookmarks: bookmarks, scope: .bookmarks)
        XCTAssertEqual(kept.results(for: "")?.map(\.date), ["2026-12-25", "2026-11-24"])
        XCTAssertEqual(kept.results(for: "story"), [])
        XCTAssertEqual(WeekSearch.sections(of: bookmarks, in: feed).map(\.count), [2])
    }

    func testMatchesHeadlineGistAndHandleIgnoringCaseAndAccents() throws {
        let feed = try feed()
        // The top story of the 29th, by @poteto
        let byHandle = try XCTUnwrap(WeekSearch.results(in: feed, for: "@POTETO"))
        XCTAssertTrue(byHandle.contains { $0.date == "2026-11-29" && $0.card.item.handle == "poteto" })
        // Only its gist names Opus
        let byGist = try XCTUnwrap(WeekSearch.results(in: feed, for: "opus"))
        XCTAssertTrue(byGist.contains { $0.date == "2026-11-28" && $0.card.item.handle == "kevin_t_ngo" })
        let byHeadline = try XCTUnwrap(WeekSearch.results(in: feed, for: "délusional"))
        XCTAssertTrue(byHeadline.contains { $0.card.item.handle == "poteto" })
    }

    func testEveryWordHasToMatch() throws {
        let feed = try feed()
        let gemini = try XCTUnwrap(WeekSearch.results(in: feed, for: "gemini"))
        let geminiCli = try XCTUnwrap(WeekSearch.results(in: feed, for: "gemini cli"))
        XCTAssertFalse(geminiCli.isEmpty)
        XCTAssertLessThan(geminiCli.count, gemini.count)
        XCTAssertEqual(WeekSearch.results(in: feed, for: "gemini zzzzqx"), [])
    }

    func testBackticksDontGetInTheWay() throws {
        // "Jarred Sumner runs `/loop 2h /go-faster`"
        let results = try XCTUnwrap(WeekSearch.results(in: try feed(), for: "runs /loop"))
        XCTAssertTrue(results.contains { $0.card.item.handle == "jarredsumner" })
    }

    func testResultsKeepTheirOwnDaysCard() throws {
        let feed = try feed()
        let results = try XCTUnwrap(WeekSearch.results(in: feed, for: "Riley Brown"))
        let result = try XCTUnwrap(results.first { $0.date == "2026-11-28" })
        XCTAssertEqual(result.card, feed.days[1].cards[result.card.id])
        XCTAssertEqual(result.card.section.heading, "Top story")
    }

    func testASectionAloneShowsAllOfItFromEveryDay() throws {
        let feed = try feed()
        for section in WeekSearch.sections(in: feed) {
            let results = try XCTUnwrap(WeekSearch.results(in: feed, for: "", section: section.heading))
            XCTAssertEqual(results.count, section.count)
            XCTAssertTrue(results.allSatisfy { $0.card.section.heading == section.heading })
        }
        let prompts = try XCTUnwrap(WeekSearch.results(in: feed, for: " ", section: "Prompts of the day"))
        XCTAssertFalse(prompts.isEmpty)
        XCTAssertTrue(prompts.allSatisfy(\.card.item.isPrompt))
    }

    func testWordsSearchWithinTheSection() throws {
        let feed = try feed()
        let everywhere = try XCTUnwrap(WeekSearch.results(in: feed, for: "opus"))
        for section in WeekSearch.sections(in: feed) {
            let inSection = try XCTUnwrap(WeekSearch.results(in: feed, for: "opus", section: section.heading))
            XCTAssertEqual(inSection, everywhere.filter { $0.card.section.heading == section.heading })
        }
        XCTAssertEqual(WeekSearch.results(in: feed, for: "", section: "No such section"), [])
    }

    func testSectionsAreListedOnceInPageOrderWithEveryItemCounted() throws {
        var feed = try feed()
        let sections = WeekSearch.sections(in: feed)
        XCTAssertEqual(Set(sections.map(\.heading)).count, sections.count)
        XCTAssertEqual(sections.reduce(0) { $0 + $1.count }, feed.days.reduce(0) { $0 + $1.count })

        // No single day has every section, and the newest is missing a middle one
        func day(_ headings: [String]) -> Feed.Day {
            var day = feed.days[0]
            day.sections = headings.map { var section = day.sections[0]; section.heading = $0; return section }
            return day
        }
        feed.days = [day(["Top story", "Product launches", "Prompts of the day"]),
                     day(["Top story", "Builders", "Product launches", "Business"]),
                     day(["Builders", "Model launches", "Product launches"]),
                     day(["Business", "Prompts of the day"])]
        XCTAssertEqual(WeekSearch.sections(in: feed).map(\.name),
                       ["Top story", "Builders", "Model launches", "Product launches", "Business", "Prompts"])
        // Days that disagree on the order still list each section once
        feed.days = [day(["Builders", "Business"]), day(["Business", "Builders"])]
        XCTAssertEqual(WeekSearch.sections(in: feed).map(\.heading), ["Builders", "Business"])
    }

    func testScopeFirstPageAndDoubling() {
        XCTAssertEqual(WeekSearch.Scope.week.firstPage, 20)
        XCTAssertEqual(WeekSearch.Scope.bookmarks.firstPage, 75)

        var weekLimit = WeekSearch.Scope.week.firstPage
        var weekPages: [Int] = [weekLimit]
        for _ in 0..<4 {
            weekLimit = WeekSearch.Scope.week.nextLimit(after: weekLimit)
            weekPages.append(weekLimit)
        }
        XCTAssertEqual(weekPages, [20, 40, 80, 160, 320])

        var bookmarkLimit = WeekSearch.Scope.bookmarks.firstPage
        bookmarkLimit = WeekSearch.Scope.bookmarks.nextLimit(after: bookmarkLimit)
        XCTAssertEqual(bookmarkLimit, 150)
        bookmarkLimit = WeekSearch.Scope.bookmarks.nextLimit(after: bookmarkLimit)
        XCTAssertEqual(bookmarkLimit, 300)

        XCTAssertEqual(WeekSearch.Scope.week.nextLimit(after: 0), 40)
        XCTAssertEqual(WeekSearch.Scope.bookmarks.nextLimit(after: 0), 150)
    }
}
