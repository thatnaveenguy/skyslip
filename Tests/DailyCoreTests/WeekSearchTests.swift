import Foundation
import XCTest
@testable import DailyCore

final class WeekSearchTests: XCTestCase {
    private func feed() throws -> Feed {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "latest", withExtension: "json", subdirectory: "Fixtures"))
        return try Feed.decode(Data(contentsOf: url))
    }

    func testNoWordsMeansNoSearch() throws {
        let feed = try feed()
        XCTAssertNil(WeekSearch.results(in: feed, for: ""))
        XCTAssertNil(WeekSearch.results(in: feed, for: "   \n"))
    }

    func testFindsItemsFromEveryDayNewestFirstInPageOrder() throws {
        let feed = try feed()
        let results = try XCTUnwrap(WeekSearch.results(in: feed, for: "opus"))
        XCTAssertGreaterThan(Set(results.map(\.date)).count, 1, "more than one day has Opus in it")
        // Newest day first, and in page order within a day
        let dayOrder = results.map { result in feed.days.firstIndex { $0.date == result.date }! }
        XCTAssertEqual(dayOrder, dayOrder.sorted())
        for (a, b) in zip(results, results.dropFirst()) where a.date == b.date {
            XCTAssertLessThan(a.card.id, b.card.id)
        }
        XCTAssertEqual(Set(results.map(\.id)).count, results.count, "ids are unique across the week")
    }

    func testMatchesHeadlineGistAndHandleIgnoringCaseAndAccents() throws {
        let feed = try feed()
        // The top story of the 29th, by @poteto
        let byHandle = try XCTUnwrap(WeekSearch.results(in: feed, for: "@POTETO"))
        XCTAssertTrue(byHandle.contains { $0.date == "2026-11-29" && $0.card.item.handle == "poteto" })
        XCTAssertTrue(byHandle.allSatisfy { $0.card.item.handle.lowercased() == "poteto" || $0.card.item.title.localizedStandardContains("@poteto") || ($0.card.item.gist ?? "").localizedStandardContains("@poteto") })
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
}
