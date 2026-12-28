import DailyCore
import Foundation
import XCTest

final class CardLayoutTests: XCTestCase {
    private func item(kind: String, title: String) throws -> Feed.Item {
        let payload: [String: Any] = [
            "kind": kind,
            "title": title,
            "gist": "Why it matters.",
            "handle": "author",
            "url": "https://x.com/author/status/1",
            "extras": [],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(Feed.Item.self, from: data)
    }

    func testEveryPromptUsesPromptReadingCard() throws {
        XCTAssertEqual(CardLayout.of(try item(kind: "prompt", title: "be empirical")), .prompt)
        XCTAssertEqual(CardLayout.of(try item(kind: "prompt", title: String(repeating: "a", count: 666))), .prompt)
    }

    func testStoryHeadlineTiers() throws {
        XCTAssertEqual(CardLayout.of(try item(kind: "story", title: "OpenAI announced GPT-6.2 Cyber.")), .standard)
        XCTAssertEqual(CardLayout.of(try item(kind: "story", title: String(repeating: "a", count: 181))), .compactHeadline)
        XCTAssertEqual(CardLayout.of(try item(kind: "story", title: String(repeating: "a", count: 301))), .denseHeadline)
    }

    func testPromptTypeStepsDownWithLength() {
        XCTAssertEqual(PromptType.of(String(repeating: "a", count: 140)), PromptType(size: 19, lineHeight: 1.4))
        XCTAssertEqual(PromptType.of(String(repeating: "a", count: 141)), PromptType(size: 17, lineHeight: 1.45))
        XCTAssertEqual(PromptType.of(String(repeating: "a", count: 300)), PromptType(size: 17, lineHeight: 1.45))
        XCTAssertEqual(PromptType.of(String(repeating: "a", count: 301)), PromptType(size: 15, lineHeight: 1.52))
    }

    func testALongPromptHeadlineStepsDownThenCutsThePrompt() {
        XCTAssertEqual(PromptType.headlineSizes, [18.5, 17.5, 16.5, 15.5])
        // A long prompt shows 7 lines, so it's cut shorter than that.
        XCTAssertEqual(PromptType.cuts(lines: 12), [6, 5, 4, 3, 2])
        XCTAssertEqual(PromptType.cuts(lines: 7), [6, 5, 4, 3, 2])
        // A short one shows whole, so it's cut shorter than all of it.
        XCTAssertEqual(PromptType.cuts(lines: 4), [3, 2])
        XCTAssertEqual(PromptType.cuts(lines: 2), [])
    }

    func testHighlightIsTheMarkBrightened() throws {
        let data = Data(##"{"heading":"Prompts of the day","shades":["#102625"],"ink":"#FFFFFF","accent":"#0F766E","items":[]}"##.utf8)
        let section = try JSONDecoder().decode(Feed.Section.self, from: data)
        // CSS oklch(from #0F766E .82 calc(c * 1.15) h): a light teal
        XCTAssertEqual(section.highlight.hex, "#71D9CE")
    }
}
