import Foundation
import XCTest
@testable import DailyCore

final class NotchStateTests: XCTestCase {
    private func makeFeed(dates: [String] = ["2026-11-29", "2026-11-28"], itemCounts: [Int]? = nil) -> Feed {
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

    func testEmptyStateIgnoresInteractionsUntilFeedArrives() {
        var state = NotchState()
        XCTAssertEqual(state.phase, .empty)
        XCTAssertEqual(state.mode, .hidden)
        XCTAssertEqual(state.hoverNotch(), [])
        XCTAssertEqual(state.expand(), [])
        XCTAssertEqual(state.collapse(), [])
        XCTAssertEqual(state.phase, .empty)
    }

    func testNewDayPopsOnceAndStaysPeekingOnRepeatedPopIfDue() {
        var state = NotchState()
        let feed = makeFeed()

        let effects = state.receive(feed, canPop: true)
        XCTAssertEqual(state.phase, .peeking(awaitingPointerLeave: false))
        XCTAssertEqual(state.mode, .peek)
        XCTAssertEqual(state.lastPeekedDate, "2026-11-29")
        XCTAssertEqual(effects, [.markPeeked("2026-11-29"), .startPeekTimer])

        // Occlusion or refresh notifications while peeking shouldn't disturb it.
        XCTAssertEqual(state.popIfDue(canPop: true), [])
        XCTAssertEqual(state.phase, .peeking(awaitingPointerLeave: false))
    }

    func testDeferredPeekWaitsInUnreadPillUntilNotchCanPop() {
        var state = NotchState()
        let feed = makeFeed()

        // Full-screen app active: hold back the pop, show unread pill instead.
        XCTAssertEqual(state.receive(feed, canPop: false), [])
        XCTAssertEqual(state.phase, .unreadPill(pendingPeek: true))
        XCTAssertEqual(state.mode, .pill)
        XCTAssertNil(state.lastPeekedDate)

        // Leaving an unread pill keeps it visible.
        XCTAssertEqual(state.leavePill(), [])
        XCTAssertEqual(state.phase, .unreadPill(pendingPeek: true))

        // Back on a normal space: the deferred pop now fires once.
        let effects = state.popIfDue(canPop: true)
        XCTAssertEqual(state.phase, .peeking(awaitingPointerLeave: false))
        XCTAssertEqual(effects, [.markPeeked("2026-11-29"), .startPeekTimer])
    }

    func testPeekTimerCollapsesOrWaitsForPointerToLeave() {
        var state = NotchState()
        _ = state.receive(makeFeed(), canPop: true)

        // Leaving the peek before the timer expires does nothing.
        XCTAssertEqual(state.leavePeek(), [])
        XCTAssertEqual(state.phase, .peeking(awaitingPointerLeave: false))

        // Timer expires while pointer is over the panel: wait for pointer leave.
        XCTAssertEqual(state.peekTimerFired(isPointerOverPanel: true), [])
        XCTAssertEqual(state.phase, .peeking(awaitingPointerLeave: true))

        // Pointer leaves: collapses immediately to the sticky unread pill.
        let effects = state.leavePeek()
        XCTAssertEqual(state.phase, .unreadPill(pendingPeek: false))
        XCTAssertEqual(state.mode, .pill)
        XCTAssertEqual(effects, [.cancelPeekTimer])
    }

    func testPeekTimerCollapsesImmediatelyWhenPointerIsAway() {
        var state = NotchState()
        _ = state.receive(makeFeed(), canPop: true)

        let effects = state.peekTimerFired(isPointerOverPanel: false)
        XCTAssertEqual(state.phase, .unreadPill(pendingPeek: false))
        XCTAssertEqual(effects, [.cancelPeekTimer])
    }

    func testHoveredReadPillSurvivesBackgroundRefreshAndHidesOnLeave() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        let feed = makeFeed()
        XCTAssertEqual(state.receive(feed, canPop: true), [])
        XCTAssertEqual(state.phase, .hidden)

        // Hover reveals the pill.
        XCTAssertEqual(state.hoverNotch(), [])
        XCTAssertEqual(state.phase, .hoveredPill)
        XCTAssertEqual(state.mode, .pill)

        // A 30-minute refresh or space switch must not hide the pill under a resting pointer.
        XCTAssertEqual(state.popIfDue(canPop: true), [])
        XCTAssertEqual(state.receive(feed, canPop: true), [])
        XCTAssertEqual(state.phase, .hoveredPill)

        // Moving off hides it.
        XCTAssertEqual(state.leavePill(), [])
        XCTAssertEqual(state.phase, .hidden)
    }

    func testExpandMarksReadCancelsPeekAndReopensOnToday() {
        var state = NotchState()
        _ = state.receive(makeFeed(), canPop: true)

        let effects = state.expand()
        XCTAssertEqual(state.phase, .expanded)
        XCTAssertEqual(state.lastSeenDate, "2026-11-29")
        XCTAssertEqual(effects, [.markRead("2026-11-29"), .cancelPeekTimer])

        // Page back to yesterday, collapse, then reopen: starts on today again.
        state.showOlderDay()
        XCTAssertEqual(state.dayIndex, 1)
        XCTAssertEqual(state.collapse(), [])
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertEqual(state.expand(), [])
        XCTAssertEqual(state.dayIndex, 0)
    }

    func testSameDayFeedUpdateWithFewerCardsClampsCardIndex() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(dates: ["2026-11-29"], itemCounts: [5]), canPop: true)
        _ = state.expand()
        XCTAssertTrue(state.moveCard(by: 1))
        XCTAssertTrue(state.moveCard(by: 1))
        XCTAssertTrue(state.moveCard(by: 1))
        XCTAssertEqual(state.cardIndex, 3)

        // Same day republished with only 2 items: cardIndex clamps to last valid card.
        _ = state.receive(makeFeed(dates: ["2026-11-29"], itemCounts: [2]), canPop: true)
        XCTAssertEqual(state.phase, .expanded)
        XCTAssertEqual(state.cardIndex, 1)
    }

    func testNewDayWhileExpandedDoesNotInterruptAndLeavesUnreadPillOnCollapse() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(dates: ["2026-11-29"]), canPop: true)
        _ = state.expand()

        let effects = state.receive(makeFeed(dates: ["2026-11-30", "2026-11-29"]), canPop: true)
        XCTAssertEqual(state.phase, .expanded)
        XCTAssertEqual(effects, [])
        XCTAssertEqual(state.dayIndex, 0)
        XCTAssertEqual(state.cardIndex, 0)

        XCTAssertEqual(state.collapse(), [])
        XCTAssertEqual(state.phase, .unreadPill(pendingPeek: true))
    }

    func testShowOlderDayStopsAtTheOldestDay() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(), canPop: true)
        _ = state.expand()

        state.showOlderDay()
        XCTAssertEqual(state.dayIndex, 1)
        state.showOlderDay()
        XCTAssertEqual(state.dayIndex, 1)
        XCTAssertEqual(state.phase, .expanded)
    }

    func testKeyHintKnowsWhichArrowsHaveSomewhereToGo() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(itemCounts: [3, 3]), canPop: true)
        _ = state.expand()

        // First card of the newest day: no ↓, no →.
        XCTAssertTrue(state.canMoveCard(by: 1))
        XCTAssertFalse(state.canMoveCard(by: -1))
        XCTAssertTrue(state.hasOlderDay)
        XCTAssertFalse(state.hasNewerDay)

        // Last card: no ↑.
        state.moveCard(by: 1)
        state.moveCard(by: 1)
        XCTAssertFalse(state.canMoveCard(by: 1))
        XCTAssertTrue(state.canMoveCard(by: -1))

        // Oldest day: no ←, but → is back.
        state.showOlderDay()
        XCTAssertFalse(state.hasOlderDay)
        XCTAssertTrue(state.hasNewerDay)
    }

    func testKeyHintIsDimmedWithOneDayOfOneCard() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(dates: ["2026-11-29"], itemCounts: [1]), canPop: true)
        _ = state.expand()

        XCTAssertFalse(state.hasOlderDay)
        XCTAssertFalse(state.hasNewerDay)
        // A day of one card: neither ↑ nor ↓.
        XCTAssertFalse(state.canMoveCard(by: 1))
        XCTAssertFalse(state.canMoveCard(by: -1))
    }

    func testOpenRefusesNonHTTPSURLs() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(), canPop: true)
        _ = state.expand()

        for raw in ["http://example.com/", "file:///System/Applications/Calculator.app", "smb://host/share", "shortcuts://run-shortcut"] {
            let effects = state.open(URL(string: raw)!)
            XCTAssertEqual(effects, [], "must not open \(raw)")
            XCTAssertEqual(state.phase, .expanded)
        }
    }

    func testOpeningAPostPutsThePanelAway() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makeFeed(), canPop: true)
        _ = state.expand()
        let url = URL(string: "https://example.com/post")!

        XCTAssertEqual(state.open(url), [.openURL(url, inBackground: false)])
        XCTAssertEqual(state.phase, .hidden)
    }

    func testOpeningAPostKeepingThePanelLeavesTheDayAsItWas() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makePromptFeed(), canPop: true)
        _ = state.expand()
        state.showOlderDay()
        state.moveCard(by: 1)
        state.openSheet()
        let before = state
        let url = URL(string: "https://example.com/post")!

        // One after another, on the same day and card, with its sheet still open
        for _ in 1...2 {
            XCTAssertEqual(state.open(url, keepingPanel: true), [.openURL(url, inBackground: true)])
            XCTAssertEqual(state, before)
        }
        XCTAssertEqual(state.open(URL(string: "http://example.com/")!, keepingPanel: true), [])
    }

    func testOnlyThePulledDownDayIsKeptOpen() {
        var state = NotchState()
        _ = state.receive(makeFeed(), canPop: true)
        XCTAssertEqual(state.mode, .peek)
        let url = URL(string: "https://example.com/post")!

        XCTAssertTrue(state.open(url, keepingPanel: true).contains(.openURL(url, inBackground: false)))
        XCTAssertEqual(state.phase, .hidden)
    }

    /// Two days of three prompts each.
    private func makePromptFeed() -> Feed {
        var feed = makeFeed()
        for d in feed.days.indices {
            for i in feed.days[d].sections[0].items.indices { feed.days[d].sections[0].items[i].kind = "prompt" }
        }
        return feed
    }

    func testSheetOpensOnlyOnTheExpandedDay() {
        for feed in [makeFeed(), makePromptFeed()] {
            var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
            _ = state.receive(feed, canPop: true)
            state.openSheet()
            XCTAssertFalse(state.isSheetOpen, "not while the day is put away")
            _ = state.expand()
            state.openSheet()
            XCTAssertTrue(state.isSheetOpen, "over a story (Show full story) or a prompt (Show full prompt)")
            state.closeSheet()
            XCTAssertFalse(state.isSheetOpen)
        }
    }

    func testSheetClosesWhenTheCardOrDayChanges() {
        var state = NotchState(lastSeenDate: "2026-11-29", lastPeekedDate: "2026-11-29")
        _ = state.receive(makePromptFeed(), canPop: true)
        _ = state.expand()

        state.openSheet()
        XCTAssertFalse(state.moveCard(by: -1), "nowhere to go")
        XCTAssertTrue(state.isSheetOpen, "a move that goes nowhere keeps it open")
        state.moveCard(by: 1)
        XCTAssertFalse(state.isSheetOpen)

        state.openSheet()
        state.showOlderDay()
        XCTAssertFalse(state.isSheetOpen)

        state.openSheet()
        state.showToday()
        XCTAssertFalse(state.isSheetOpen)

        state.openSheet()
        _ = state.collapse()
        XCTAssertFalse(state.isSheetOpen)
        _ = state.expand()
        XCTAssertFalse(state.isSheetOpen, "reopening the day starts with the sheet shut")
    }
}
