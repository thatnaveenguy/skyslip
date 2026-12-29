import DailyCore
import XCTest

final class MotionWatchTests: XCTestCase {
    func testAFinishedAnimationIsSettledAtTheFirstLook() {
        var watch = MotionWatch()
        XCTAssertEqual(watch.look(at: 4, target: 4), .arrived)
        // A spring's last fraction of a point
        XCTAssertEqual(watch.look(at: 4.0005, target: 4), .arrived)
    }

    func testAClockThatNeverRanStalls() {
        var watch = MotionWatch()
        XCTAssertEqual(watch.look(at: 3, target: 4), .unsure)
        XCTAssertEqual(watch.look(at: 3, target: 4), .stalled)
    }

    func testAnAnimationStoppedPartWayStalls() {
        var watch = MotionWatch()
        XCTAssertEqual(watch.look(at: 3.4, target: 4), .unsure)
        XCTAssertEqual(watch.look(at: 3.98, target: 4), .unsure)
        XCTAssertEqual(watch.look(at: 3.98, target: 4), .stalled)
    }

    func testALateStartIsWaitedFor() {
        var watch = MotionWatch()
        XCTAssertEqual(watch.look(at: 3, target: 4), .unsure)
        XCTAssertEqual(watch.look(at: 3.5, target: 4), .unsure)
        XCTAssertEqual(watch.look(at: 4, target: 4), .arrived)
    }

    func testAnEarlierStalledAnimationNeverLooksFinished() {
        // Closed on a stopped clock, then opened: the count moved on
        var watch = MotionWatch()
        XCTAssertEqual(watch.look(at: 5, target: 7), .unsure)
        XCTAssertEqual(watch.look(at: 5, target: 7), .stalled)
    }
}

final class PanelMotionTests: XCTestCase {
    func testRubberBandFollowsMoreAtFirstThenStiffens() {
        XCTAssertEqual(PanelMotion.rubberBand(0), 0)
        // A short pull follows a little over half of it…
        XCTAssertEqual(PanelMotion.rubberBand(10), 5.26, accuracy: 0.01)
        // …a longer one much less
        XCTAssertEqual(PanelMotion.rubberBand(120), 42.6, accuracy: 0.1)
        XCTAssertEqual(PanelMotion.rubberBand(260), 65.25, accuracy: 0.05)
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

final class HoverProofTests: XCTestCase {
    /// The pointer comes in from outside and leaves, with the trigger's report
    /// before the move that comes in, after it, after leaving, or never.
    private enum Report { case first, after, late, never }

    private func visit(_ proof: inout HoverProof, _ report: Report) {
        proof.pointerMoved(inside: false)
        if report == .first { proof.triggerReported() }
        proof.pointerMoved(inside: true)
        if report == .after { proof.triggerReported() }
        proof.pointerMoved(inside: true)
        proof.pointerMoved(inside: false)
        if report == .late { proof.triggerReported() }
        proof.pointerMoved(inside: false)
    }

    func testAReportedVisitProvesItInEitherOrder() {
        for report in [Report.first, .after, .late] {
            var proof = HoverProof()
            XCTAssertFalse(proof.isProven)
            visit(&proof, report)
            XCTAssertTrue(proof.isProven, "\(report)")
        }
    }

    func testATriggerThatNeverReportsIsNeverProven() {
        var proof = HoverProof()
        for _ in 0..<100 { visit(&proof, .never) }
        XCTAssertFalse(proof.isProven)
    }

    /// macOS can say the pointer came into a window that has just appeared
    /// under it. That doesn't show it notices one moving in.
    func testAReportForAPointerAlreadyThereProvesNothing() {
        var proof = HoverProof()
        proof.triggerReported()
        proof.pointerMoved(inside: true)
        proof.triggerReported()
        proof.pointerMoved(inside: true)
        XCTAssertFalse(proof.isProven)
        proof.pointerMoved(inside: false)
        XCTAssertFalse(proof.isProven)
        visit(&proof, .never)
        XCTAssertFalse(proof.isProven)
    }

    func testAReportAloneProvesNothing() {
        var proof = HoverProof()
        proof.pointerMoved(inside: false)
        proof.triggerReported()
        XCTAssertFalse(proof.isProven)
        proof.pointerMoved(inside: false)
        visit(&proof, .never)
        XCTAssertFalse(proof.isProven)
    }

    func testAMissedVisitTakesTheProofAwayAndAReportedOneBringsItBack() {
        for report in [Report.first, .after, .late] {
            var proof = HoverProof()
            visit(&proof, report)
            visit(&proof, .never)
            XCTAssertFalse(proof.isProven)
            for _ in 0..<3 {
                visit(&proof, report)
                XCTAssertTrue(proof.isProven, "\(report)")
            }
        }
    }

    /// Leaving one visit unfinished (the monitors stopped, say) isn't a miss.
    func testAVisitStillGoingOnIsNotAMiss() {
        var proof = HoverProof()
        visit(&proof, .first)
        proof.pointerMoved(inside: true)
        XCTAssertTrue(proof.isProven)
    }

    /// Moves outside, however many, say nothing about the trigger.
    func testMovingElsewhereChangesNothing() {
        var proof = HoverProof()
        visit(&proof, .after)
        for _ in 0..<1000 { proof.pointerMoved(inside: false) }
        XCTAssertTrue(proof.isProven)
    }
}
