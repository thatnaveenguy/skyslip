import DailyCore
import XCTest

final class ScrollPagerTests: XCTestCase {
    /// A hard trackpad swipe up: long finger travel, then a second of momentum.
    /// It used to move a card every 0.45 seconds of it.
    func testOneHardSwipeMovesOneCard() {
        var pager = ScrollPager()
        var moves: [ScrollPager.Move] = []
        var time = 0.0
        func send(_ phase: ScrollPager.Phase, _ delta: Double) {
            if let move = pager.handle(phase: phase, deltaY: delta, time: time) { moves.append(move) }
            time += 0.016
        }
        send(.began, -4)
        for _ in 0..<40 { send(.changed, -12) }
        send(.ended, 0)
        for step in 0..<90 { send(.momentum, -Double(40 - step / 3)) }
        XCTAssertEqual(moves, [.next])
    }

    func testEachSwipeMovesOneCardEitherWay() {
        var pager = ScrollPager()
        XCTAssertNil(pager.handle(phase: .began, deltaY: -10, time: 0))
        XCTAssertNil(pager.handle(phase: .changed, deltaY: -10, time: 0.01))
        XCTAssertEqual(pager.handle(phase: .changed, deltaY: -10, time: 0.02), .next)
        XCTAssertNil(pager.handle(phase: .momentum, deltaY: -60, time: 0.5))
        // The next swipe, straight away and the other way.
        XCTAssertNil(pager.handle(phase: .began, deltaY: 10, time: 0.6))
        XCTAssertEqual(pager.handle(phase: .changed, deltaY: 25, time: 0.61), .previous)
    }

    func testAShortSwipeMovesNothing() {
        var pager = ScrollPager()
        XCTAssertNil(pager.handle(phase: .began, deltaY: -5, time: 0))
        XCTAssertNil(pager.handle(phase: .changed, deltaY: -10, time: 0.01))
        XCTAssertNil(pager.handle(phase: .ended, deltaY: 0, time: 0.02))
        XCTAssertNil(pager.handle(phase: .began, deltaY: -20, time: 1), "a new swipe starts from zero")
    }

    func testAQuickFlickMovesOnItsMomentum() {
        var pager = ScrollPager()
        XCTAssertNil(pager.handle(phase: .began, deltaY: -8, time: 0))
        XCTAssertNil(pager.handle(phase: .ended, deltaY: -8, time: 0.02))
        XCTAssertEqual(pager.handle(phase: .momentum, deltaY: -20, time: 0.04), .next)
        XCTAssertNil(pager.handle(phase: .momentum, deltaY: -20, time: 0.06))
    }

    func testTheWheelMovesOneCardPerTurnWithAPause() {
        var pager = ScrollPager()
        XCTAssertEqual(pager.handle(phase: .wheel, deltaY: -1, time: 0), .next)
        XCTAssertNil(pager.handle(phase: .wheel, deltaY: -1, time: 0.1), "a fast spin waits")
        XCTAssertEqual(pager.handle(phase: .wheel, deltaY: 1, time: 0.35), .previous)
        XCTAssertNil(pager.handle(phase: .wheel, deltaY: 0, time: 1))
    }

    func testResetClearsInProgressSwipeAndIgnoresStrayMomentum() {
        var pager = ScrollPager()
        XCTAssertNil(pager.handle(phase: .began, deltaY: -20, time: 0))
        pager.reset()
        // Residual momentum after leaving Cards or switching days must not flip a card.
        XCTAssertNil(pager.handle(phase: .changed, deltaY: -40, time: 0.01))
        XCTAssertNil(pager.handle(phase: .momentum, deltaY: -60, time: 0.02))
        // Wheel cooldown is also cleared by reset.
        XCTAssertEqual(pager.handle(phase: .wheel, deltaY: -1, time: 0.03), .next)
        pager.reset()
        XCTAssertEqual(pager.handle(phase: .wheel, deltaY: -1, time: 0.04), .next)
    }

    func testSidewaysSwipeChangesTheDayOnce() {
        var pager = ScrollPager()
        XCTAssertNil(pager.handle(phase: .began, deltaX: 0, deltaY: 0, time: 0))
        XCTAssertNil(pager.handle(phase: .changed, deltaX: 20, deltaY: 3, time: 0.01))
        XCTAssertEqual(pager.handle(phase: .changed, deltaX: 25, deltaY: -4, time: 0.02), .day(.older), "fingers moving right bring the older day")
        XCTAssertNil(pager.handle(phase: .momentum, deltaX: 60, deltaY: 0, time: 0.5))
        XCTAssertNil(pager.handle(phase: .began, deltaX: -5, deltaY: 0, time: 1))
        XCTAssertEqual(pager.handle(phase: .changed, deltaX: -40, deltaY: 0, time: 1.01), .day(.newer))
    }

    func testSwipeKeepsToTheDirectionItFirstMovedIn() {
        var pager = ScrollPager()
        // Starts up, then drifts sideways: still a card, never a day.
        XCTAssertNil(pager.handle(phase: .began, deltaX: 1, deltaY: -10, time: 0))
        XCTAssertNil(pager.handle(phase: .changed, deltaX: 60, deltaY: -5, time: 0.01))
        XCTAssertEqual(pager.handle(phase: .changed, deltaX: 60, deltaY: -20, time: 0.02), .card(.next))
        // Starts sideways, then drifts up: a day, never a card.
        XCTAssertNil(pager.handle(phase: .began, deltaX: 10, deltaY: 0, time: 1))
        XCTAssertNil(pager.handle(phase: .changed, deltaX: 5, deltaY: -60, time: 1.01))
        XCTAssertEqual(pager.handle(phase: .changed, deltaX: 30, deltaY: -60, time: 1.02), .day(.older))
    }

    func testSidewaysWheelChangesTheDay() {
        var pager = ScrollPager()
        XCTAssertEqual(pager.handle(phase: .wheel, deltaX: -1, deltaY: 0, time: 0), .day(.newer))
        XCTAssertNil(pager.handle(phase: .wheel, deltaX: 1, deltaY: 0, time: 0.1), "a fast spin waits")
        XCTAssertEqual(pager.handle(phase: .wheel, deltaX: 1, deltaY: 0, time: 0.4), .day(.older))
    }
}

private extension ScrollPager {
    /// Up and down only, for a card move.
    mutating func handle(phase: Phase, deltaY: Double, time: TimeInterval) -> Move? {
        guard case .card(let move) = handle(phase: phase, deltaX: 0, deltaY: deltaY, time: time) else { return nil }
        return move
    }
}
