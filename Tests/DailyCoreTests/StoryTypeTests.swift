import CoreText
import DailyCore
import XCTest

final class StoryTypeTests: XCTestCase {
    func testStepsGoDownToTheFloorWithTheHookAtLeast14pt() {
        let steps = StoryType.steps(for: .standard) { _ in 3 }
        XCTAssertEqual(steps.map(\.titleSize), [21, 17.5, 16.5, 15.5])
        XCTAssertEqual(steps.map(\.gistSize), [16, 15, 14.5, 14])
        XCTAssertEqual(steps.last, StoryType.floor)
        XCTAssertEqual(StoryType.steps(for: .compactHeadline) { _ in 3 }.map(\.titleSize), [18, 17.5, 16.5, 15.5])
        XCTAssertEqual(StoryType.compact.gistSize, 15.5)
        XCTAssertEqual(steps.map(\.gistOpacity), [0.88, 0.78, 0.76, 0.74])
    }

    func testAHookPastFiveLinesSkipsTheCardsOwnSize() {
        let lines: (Int) -> (StoryType) -> Int = { n in { $0 == .standard ? n : 4 } }
        XCTAssertEqual(StoryType.steps(for: .standard, hookLines: lines(5)).first, .standard)
        XCTAssertEqual(StoryType.steps(for: .standard, hookLines: lines(6)).first?.titleSize, 17.5)
    }

    func testADenseHeadlineHasOnlyTheFloor() {
        XCTAssertEqual(StoryType.steps(for: .denseHeadline) { _ in 3 }, [.floor])
        XCTAssertEqual(StoryType.steps(for: .denseHeadline) { _ in 12 }, [.floor], "however long its hook")
    }

    func testCutsGoFromTheLongestDownToTwoLines() {
        XCTAssertEqual(StoryType.cuts(hookLines: 7), [6, 5, 4, 3, 2])
        XCTAssertEqual(StoryType.cuts(hookLines: 3), [2])
        XCTAssertEqual(StoryType.cuts(hookLines: 2), [])
        XCTAssertEqual(StoryType.cuts(hookLines: 0), [])
    }

    func testStorySheetSizesFollowTheHeadlineTiers() {
        XCTAssertEqual(StorySheetType.of(.standard), StorySheetType(titleSize: 17, gistSize: 15, gistOpacity: 0.88, gap: 10))
        XCTAssertEqual(StorySheetType.of(.compactHeadline), StorySheetType(titleSize: 16.5, gistSize: 14.5, gistOpacity: 0.78, gap: 15))
        XCTAssertEqual(StorySheetType.of(.denseHeadline), StorySheetType(titleSize: 15.5, gistSize: 14, gistOpacity: 0.74, gap: 18))
    }

    // MARK: Links

    private let font = CTFontCreateUIFontForLanguage(.system, 11.5, nil)!
    /// The row on a card: 380pt of text less the Copy icon and its gap.
    private let width = 345.0

    private func shown(_ labels: [String], handle: String = "simonw") -> Int {
        LinkFold.fold(handle: handle, labels: labels, font: font, moreFont: font, spacing: 12, width: width).shown
    }

    func testThreeLinksAllShow() {
        XCTAssertEqual(shown(["Blog post", "GitHub", "Docs"]), 3)
    }

    func testFoldedLinksTakeTwoLinesWithRoomForMore() {
        // A 60pt handle, links 100pt wide, "+N more" 50pt: 3 items on a line of 345.
        let fit = LinkFold.fold(handleWidth: 60, linkWidths: Array(repeating: 100, count: 8),
                                moreWidth: { _ in 50 }, spacing: 12, width: width).shown
        // Line 1: handle + 2 links (284); line 2: 2 links + "+4 more" (274).
        XCTAssertEqual(fit, 4)
        XCTAssertEqual(LinkFold.fold(handleWidth: 60, linkWidths: Array(repeating: 100, count: 5),
                                     moreWidth: { _ in 50 }, spacing: 12, width: width).shown, 5,
                       "5 links fit on 2 lines without \"+N more\"")
    }

    func testALinkWiderThanALineStillShowsCutShort() throws {
        // A long handle, then a first link wider than the whole row, then 4 more.
        let labels = ["Introducing persistent reasoning sessions for agents that run for a whole working day",
                      "Docs", "Pricing", "Changelog", "Migration guide"]
        let fold = LinkFold.fold(handle: "AnthropicDeveloperRelationsTeam", labels: labels,
                                 font: font, moreFont: font, spacing: 12, width: width)
        XCTAssertEqual(fold.shown, 1, "never no links at all")
        let room = try XCTUnwrap(fold.firstLinkWidth)
        let more = LinkFold.width(of: LinkFold.more(4), font)
        XCTAssertEqual(room + 12 + more, width, accuracy: 0.001, "the cut-short link and \"+4 more\" share a line")

        // On its own it shows on a line of its own, cut short to the row.
        let alone = LinkFold.fold(handle: "AnthropicDeveloperRelationsTeam", labels: [labels[0]],
                                  font: font, moreFont: font, spacing: 12, width: width)
        XCTAssertEqual(alone, LinkFold.Fold(shown: 1))
    }

    func testNoLinksShowsNone() {
        XCTAssertEqual(LinkFold.fold(handleWidth: 60, linkWidths: [], moreWidth: { _ in 50 }, spacing: 12, width: width),
                       LinkFold.Fold(shown: 0))
    }

    func testLinesWrapWholeItems() {
        XCTAssertEqual(LinkFold.lines([100, 100, 100], spacing: 12, width: 345), 1)
        XCTAssertEqual(LinkFold.lines([100, 100, 100, 100], spacing: 12, width: 345), 2)
        XCTAssertEqual(LinkFold.lines([400], spacing: 12, width: 345), 1, "one item wider than the row stays on its line")
    }
}
