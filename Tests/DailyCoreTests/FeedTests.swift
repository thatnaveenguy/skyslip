import Foundation
import XCTest
@testable import DailyCore

/// The fixture is a real `latest.json` from 23 to 29 November 2026, when the blog
/// built it: its days still have a `url` and an `earlier` day, which are ignored.
final class FeedTests: XCTestCase {
    private func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "latest", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDecodesTheLastWeek() throws {
        let feed = try Feed.decode(fixture())
        XCTAssertEqual(feed.version, 1)
        XCTAssertEqual(feed.days.map(\.date), ["2026-11-29", "2026-11-28", "2026-11-27", "2026-11-26", "2026-11-25", "2026-11-24", "2026-11-23"])
        XCTAssertEqual(feed.latest.date, "2026-11-29")
        XCTAssertEqual(feed.latest.sections.map(\.heading), ["Top story", "Builders", "Model launches", "Product launches", "Business", "Prompts of the day"])
        XCTAssertEqual(feed.latest.count, 15)
    }

    func testTopStoryIsTheFirstStoryNotAPrompt() throws {
        let top = try XCTUnwrap(Feed.decode(fixture()).latest.topStory)
        XCTAssertEqual(top.section.heading, "Top story")
        XCTAssertEqual(top.item.handle, "poteto")
        XCTAssertFalse(top.item.isPrompt)
    }

    func testCardsCountThroughTheDayAndCycleShadesWithinTheirSection() throws {
        let cards = try Feed.decode(fixture()).latest.cards
        let builders = cards.filter { $0.section.heading == "Builders" }
        XCTAssertEqual(builders.count, 9)
        XCTAssertEqual(cards[0].position, "1 / \(cards.count)")
        XCTAssertEqual(cards[0].number, "01")
        let firstBuilder = try XCTUnwrap(cards.firstIndex { $0.section.heading == "Builders" })
        XCTAssertEqual(builders[0].position, "\(firstBuilder + 1) / \(cards.count)", "counts on from the sections before it")
        XCTAssertEqual(builders[0].number, String(format: "%02d", firstBuilder + 1))
        // Like the blog's nth-child(4n + …): base, lighter, deeper, palest, then base again.
        XCTAssertEqual(builders.map(\.shade), [
            "#F06A24", "#F59A5C", "#D9611F", "#FBBF8A",
            "#F06A24", "#F59A5C", "#D9611F", "#FBBF8A",
            "#F06A24",
        ])
        XCTAssertEqual(cards.filter(\.item.isPrompt).map(\.position), ["\(cards.count - 1) / \(cards.count)", "\(cards.count) / \(cards.count)"])
    }

    func testOnlyPostersWithDarkTextKeepTheirFullColour() throws {
        let cards = try Feed.decode(fixture()).latest.cards
        let builder = try XCTUnwrap(cards.first { $0.section.heading == "Builders" })
        let top = try XCTUnwrap(cards.first { $0.section.heading == "Top story" })
        XCTAssertTrue(builder.section.hasDarkInk)
        XCTAssertFalse(top.section.hasDarkInk)
        XCTAssertEqual(builder.poster, RGB(hex: builder.shade), "dark text: not darkened")
        XCTAssertEqual(top.poster, RGB(hex: top.shade).mixedWithBlack(keeping: RGB.darkModeMix))
    }

    func testPagesThroughTheWeek() throws {
        let feed = try Feed.decode(fixture())
        XCTAssertEqual(feed.older(than: 0), 1)
        XCTAssertEqual(feed.older(than: 5), 6)
        XCTAssertNil(feed.older(than: 6), "the oldest one here")
        XCTAssertNil(feed.newer(than: 0), "today is the newest")
        XCTAssertEqual(feed.newer(than: 1), 0)
        XCTAssertEqual(feed.newer(than: 6), 5)
    }

    func testASingleDayHasNothingBeforeIt() throws {
        let json = """
        {"version":1,"days":[{"date":"2026-11-19","sections":[
          {"heading":"Top story","shades":["#2C47D8"],"ink":"#FFFFFF",
           "items":[{"kind":"story","title":"T","handle":"h","url":"https://x.com/h/status/1","extras":[]}]}]}]}
        """
        let feed = try Feed.decode(Data(json.utf8))
        XCTAssertNil(feed.older(than: 0))
    }

    /// Prompts' posters are a near-black teal, so the feed gives its bullet a colour of its own.
    func testASectionsMarkIsItsAccentOrElseItsBaseShade() throws {
        let json = """
        {"version":1,"days":[{"date":"2026-12-10","url":"https://example.com/d/","sections":[
          {"heading":"Top story","shades":["#2C47D8","#4C63DE"],"ink":"#FFFFFF",
           "items":[{"kind":"story","title":"T","handle":"h","url":"https://x.com/h/status/1","extras":[]}]},
          {"heading":"Prompts of the day","shades":["#102625","#102726"],"ink":"#FFFFFF","accent":"#0F766E",
           "items":[{"kind":"prompt","title":"P","handle":"h","url":"https://x.com/h/status/2","extras":[]}]}]}]}
        """
        let sections = try Feed.decode(Data(json.utf8)).latest.sections
        XCTAssertEqual(sections.map(\.mark), ["#2C47D8", "#0F766E"])
        XCTAssertEqual(sections[1].shades.first, "#102625", "the poster keeps its own shade")
        // The fixture was built before the blog sent an accent
        XCTAssertEqual(try Feed.decode(fixture()).latest.sections.map(\.mark), ["#2C47D8", "#F06A24", "#5D2E86", "#F3C53A", "#34475E", "#5A5F6B"])
    }

    func testIgnoresFieldsItDoesntKnow() throws {
        let json = """
        {"version":1,"newField":true,"days":[{"date":"2026-12-01","url":"https://example.com/d/","mood":"good",
         "sections":[{"heading":"Top story","shades":["#2C47D8"],"ink":"#FFFFFF","extra":1,
           "items":[{"kind":"story","title":"T","handle":"h","url":"https://x.com/h/status/1","extras":[],"likes":3}]}]}]}
        """
        let feed = try Feed.decode(Data(json.utf8))
        XCTAssertEqual(feed.latest.count, 1)
        XCTAssertNil(feed.latest.sections[0].items[0].gist)
    }

    func testRefusesANewerFormat() {
        let json = #"{"version":2,"days":[]}"#
        XCTAssertThrowsError(try Feed.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? Feed.DecodeError, .unsupportedVersion(2))
        }
    }

    func testRefusesAnEmptyDay() {
        let json = #"{"version":1,"days":[]}"#
        XCTAssertThrowsError(try Feed.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? Feed.DecodeError, .empty)
        }
    }

    func testFormatsDaysLikeTheBlog() {
        XCTAssertEqual(DayFormat.weekday("2026-11-29"), "Sunday")
        XCTAssertEqual(DayFormat.weekdayShort("2026-11-28"), "Sat")
        XCTAssertEqual(DayFormat.dayMonth("2026-11-29"), "29 November")
        XCTAssertEqual(DayFormat.short("2026-11-28"), "Sat 28 Nov")
        XCTAssertEqual(DayFormat.weekday("not-a-date"), "not-a-date")
    }

    /// Days are read by hand for speed, so check them against the formatter that
    /// reads everything else: every month and day number, real or not.
    func testReadsDaysAsAFormatterDoes() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        for year in [1600, 1900, 1969, 2000, 2024, 2025, 2026, 2027, 2028, 2100, 9999] {
            for month in 0...13 {
                for dayOfMonth in 0...32 {
                    let day = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
                    XCTAssertEqual(DayFormat.noon(day), formatter.date(from: "\(day) 12:00"), day)
                }
            }
        }
    }

    func testLeavesOtherShapesToTheFormatter() {
        for day in ["", "2026-11", "2026-1-5", "2026-11-29 ", " 2026-11-29", "2026/11/29", "2026-11-291", "20261-11-29", "２０２６-11-29", "1582-10-10"] {
            XCTAssertNil(DayFormat.noon(day), day)
        }
        XCTAssertEqual(DayFormat.short("2026-1-5"), "Mon 5 Jan")
        XCTAssertEqual(DayFormat.short("2026-02-30"), "2026-02-30 2026-02-30")
    }

    func testIsSafeHTTPSOnlyAcceptsHTTPSWithHost() {
        XCTAssertTrue(URL(string: "https://thecuriousengineer.dev/daily/")!.isSafeHTTPS)
        XCTAssertTrue(URL(string: "HTTPS://X.COM/handle/status/1")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "http://example.com/")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "file:///System/Applications/Calculator.app")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "smb://attacker.invalid/share")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "javascript:alert(1)")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "shortcuts://run-shortcut?name=Evil")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "https://")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "https://%20/path")!.isSafeHTTPS)
        XCTAssertFalse(URL(string: "https://thecuriousengineer.dev@evil.example/path")!.isSafeHTTPS)
    }

    func testSanitizesNonHTTPSURLsFromFeed() throws {
        let json = """
        {
          "version": 1,
          "days": [
            {
              "date": "2026-11-20",
              "sections": [
                {
                  "heading": "Bad day",
                  "shades": ["#2C47D8"],
                  "ink": "#FFFFFF",
                  "items": [
                    {"kind": "story", "title": "Only item", "handle": "h", "url": "file:///etc/passwd", "extras": []}
                  ]
                }
              ]
            },
            {
              "date": "2026-11-19",
              "sections": [
                {
                  "heading": "Dropped section",
                  "shades": ["#2C47D8"],
                  "ink": "#FFFFFF",
                  "items": [
                    {"kind": "story", "title": "Bad scheme", "handle": "h", "url": "smb://evil.invalid/share", "extras": []}
                  ]
                },
                {
                  "heading": "Top story",
                  "shades": ["#2C47D8"],
                  "ink": "#FFFFFF",
                  "items": [
                    {"kind": "story", "title": "Plain HTTP", "handle": "h", "url": "http://x.com/h/1", "extras": []},
                    {
                      "kind": "story",
                      "title": "Valid story",
                      "handle": "h",
                      "url": "https://x.com/h/2",
                      "extras": [
                        {"label": "Safe", "url": "https://github.com/org/repo"},
                        {"label": "HTTP", "url": "http://example.com/a"},
                        {"label": "File", "url": "file:///tmp/a"},
                        {"label": "Deep link", "url": "shortcuts://run-shortcut?name=x"}
                      ]
                    }
                  ]
                }
              ]
            }
          ]
        }
        """
        let feed = try Feed.decode(Data(json.utf8))
        XCTAssertEqual(feed.days.map(\.date), ["2026-11-19"], "a day left empty is dropped")
        XCTAssertEqual(feed.latest.sections.map(\.heading), ["Top story"], "sections left empty are dropped")
        XCTAssertEqual(feed.latest.sections[0].items.map(\.title), ["Valid story"])
        XCTAssertEqual(feed.latest.sections[0].items[0].extras.map(\.label), ["Safe"])
    }

    func testRefusesFeedWhenAllItemsHaveNonHTTPSURLs() {
        let json = """
        {"version":1,"days":[{"date":"2026-11-19","url":"https://example.com/d/","sections":[
          {"heading":"Top story","shades":["#2C47D8"],"ink":"#FFFFFF",
           "items":[{"kind":"story","title":"T","handle":"h","url":"file:///bin/sh","extras":[]}]}]}]}
        """
        XCTAssertThrowsError(try Feed.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? Feed.DecodeError, .empty)
        }
    }

    func testCopyingAStoryGivesItsWordsWhoPostedItAndTheLink() throws {
        let item = Feed.Item(kind: "story", title: "Agents run `git bisect`.", gist: "They find the change that broke it.",
                             handle: "someone", url: URL(string: "https://x.com/someone/status/1")!, extras: [])
        XCTAssertEqual(item.copyText, "Agents run git bisect. They find the change that broke it. (@someone)\nhttps://x.com/someone/status/1")
    }

    func testCopyingAPromptPostGivesItsSummaryThePromptAndTheLinkButCopyPromptJustThePrompt() throws {
        var item = Feed.Item(kind: "prompt", title: "Run `ls` and say what's here.", gist: "A one-liner for a new repo.",
                             handle: "someone", url: URL(string: "https://x.com/someone/status/2")!, extras: [])
        XCTAssertEqual(item.promptText, "Run ls and say what's here.")
        XCTAssertEqual(item.copyText, "A one-liner for a new repo. (@someone)\n\nRun ls and say what's here.\n\nhttps://x.com/someone/status/2")
        item.gist = nil
        XCTAssertEqual(item.copyText, "@someone\n\nRun ls and say what's here.\n\nhttps://x.com/someone/status/2")
    }
}
