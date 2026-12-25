import Foundation
import XCTest
@testable import DailyCore

/// A feed of stories, three a day unless `itemCounts` says otherwise.
func makeFeed(dates: [String] = ["2026-11-29", "2026-11-28"], itemCounts: [Int]? = nil) -> Feed {
    let counts = itemCounts ?? Array(repeating: 3, count: dates.count)
    let days = zip(dates, counts).map { date, count in
        let items = (0..<count).map { index in
            Feed.Item(
                kind: "story",
                title: "Story \(index + 1) on \(date)",
                gist: "Gist",
                handle: "author",
                url: URL(string: "https://example.com/\(date)/\(index)")!,
                extras: []
            )
        }
        return Feed.Day(
            date: date,
            sections: [Feed.Section(heading: "Top story", shades: ["#2C47D8"], ink: "#FFFFFF", items: items)]
        )
    }
    return Feed(version: 1, days: days)
}

/// A real `latest.json` from 23 to 29 November 2026, when the blog built it: its
/// days still have a `url` and an `earlier` day, which are ignored.
func fixture() throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "latest", withExtension: "json", subdirectory: "Fixtures")))
}

extension XCTestCase {
    /// Preferences of the test's own, removed after it.
    func freshDefaults() -> UserDefaults {
        let name = "daily-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }
}
