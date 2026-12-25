import DailyCore
import XCTest

final class PanelMotionTests: XCTestCase {
    func testRubberBandFollowsMoreAtFirstThenStiffens() {
        XCTAssertEqual(PanelMotion.rubberBand(0), 0)
        // A short pull follows a little over half of it…
        XCTAssertEqual(PanelMotion.rubberBand(10), 5.26, accuracy: 0.01)
        // …a longer one much less
        XCTAssertEqual(PanelMotion.rubberBand(120), 42.6, accuracy: 0.1)
        XCTAssertEqual(PanelMotion.rubberBand(260), 65.25, accuracy: 0.05)
    }

    func testRubberBandNeverPassesItsLimit() {
        XCTAssertLessThan(PanelMotion.rubberBand(10_000), 120)
        XCTAssertGreaterThan(PanelMotion.rubberBand(10_000), 115)
    }

    func testRubberBandKeepsTheDragsDirection() {
        XCTAssertEqual(PanelMotion.rubberBand(-120), -PanelMotion.rubberBand(120))
    }

    func testShrinkingIsClosing() {
        XCTAssertTrue(PanelMotion.isClosing(from: .expanded, to: .hidden))
        XCTAssertTrue(PanelMotion.isClosing(from: .expanded, to: .pill))
        XCTAssertTrue(PanelMotion.isClosing(from: .peek, to: .pill))
        XCTAssertTrue(PanelMotion.isClosing(from: .pill, to: .hidden))
    }

    func testGrowingOrStayingIsNotClosing() {
        XCTAssertFalse(PanelMotion.isClosing(from: .hidden, to: .pill))
        XCTAssertFalse(PanelMotion.isClosing(from: .pill, to: .expanded))
        XCTAssertFalse(PanelMotion.isClosing(from: .peek, to: .expanded))
        XCTAssertFalse(PanelMotion.isClosing(from: .expanded, to: .expanded))
        XCTAssertFalse(PanelMotion.isClosing(from: nil, to: .hidden))
    }
}

final class HoverDwellTests: XCTestCase {
    func testThePillWaitsAMomentAtFirst() {
        XCTAssertEqual(HoverDwell().wait(at: 100), HoverDwell.delay)
    }

    func testComingBackSoonShowsItAtOnce() {
        var dwell = HoverDwell()
        dwell.pointerLeft(at: 100)
        XCTAssertEqual(dwell.wait(at: 100.5), 0)
    }

    func testComingBackLaterWaitsAgain() {
        var dwell = HoverDwell()
        dwell.pointerLeft(at: 100)
        XCTAssertEqual(dwell.wait(at: 101.5), HoverDwell.delay)
    }
}

final class HoverWatchTests: XCTestCase {
    func testItStopsOnceThePointerHasBeenAwayAWhile() {
        var watch = HoverWatch()
        for _ in 1..<HoverWatch.limit { XCTAssertTrue(watch.staysOn(atNotch: false)) }
        XCTAssertFalse(watch.staysOn(atNotch: false))
    }

    func testComingBackStartsTheCountAgain() {
        var watch = HoverWatch()
        for _ in 1..<HoverWatch.limit { _ = watch.staysOn(atNotch: false) }
        XCTAssertTrue(watch.staysOn(atNotch: true))
        for _ in 1..<HoverWatch.limit { XCTAssertTrue(watch.staysOn(atNotch: false)) }
        XCTAssertFalse(watch.staysOn(atNotch: false))
    }

    func testRestingOnTheNotchNeverStopsIt() {
        var watch = HoverWatch()
        for _ in 0..<1000 { XCTAssertTrue(watch.staysOn(atNotch: true)) }
    }
}
