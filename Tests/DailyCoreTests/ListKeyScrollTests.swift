import DailyCore
import XCTest

final class ListKeyScrollTests: XCTestCase {
    // A day heading, then two sections: a label at 100 over items at 140 and
    // 260, and a label at 400 over an item at 440.
    private let stops = ListKeyScroll.stops(labelTops: [100, 400], itemTops: [140, 260, 440])

    func testStopsAreTheTopEachLabelAndEachItemNotOpeningASection() {
        XCTAssertEqual(stops, [0, 100, 260 - ListKeyScroll.margin, 400])
    }

    func testForwardStepsThroughTheStops() {
        var offset = 0.0
        var visited: [Double] = []
        while let next = ListKeyScroll.target(from: offset, forward: true, stops: stops, viewport: 600, maxOffset: 1000) {
            visited.append(next)
            offset = next
        }
        // Past the last stop, it pages on to the List's end: 400 to 1000 is
        // more than a page (552)
        XCTAssertEqual(visited, [100, 248, 400, 952, 1000])
    }

    func testBackStepsThroughTheStops() {
        var offset = 1000.0
        var visited: [Double] = []
        while let next = ListKeyScroll.target(from: offset, forward: false, stops: stops, viewport: 600, maxOffset: 1000) {
            visited.append(next)
            offset = next
        }
        // 1000 back to 400 is more than a page (552): it pages first
        XCTAssertEqual(visited, [448, 400, 248, 100, 0])
    }

    func testMidItemGoesBackToItsOwnTopFirst() {
        XCTAssertEqual(ListKeyScroll.target(from: 300, forward: false, stops: stops, viewport: 600, maxOffset: 1000), 248)
    }

    func testATallItemPagesBeforeTheNextStop() {
        // An item from 100 to 2000, then the next at 2000, in a 600pt List
        let stops = ListKeyScroll.stops(labelTops: [], itemTops: [100, 2000])
        XCTAssertEqual(ListKeyScroll.target(from: 88, forward: true, stops: stops, viewport: 600, maxOffset: 3000), 88 + 552)
    }

    func testAtEitherEndNothingMoves() {
        XCTAssertNil(ListKeyScroll.target(from: 0, forward: false, stops: stops, viewport: 600, maxOffset: 1000))
        XCTAssertNil(ListKeyScroll.target(from: 1000, forward: true, stops: stops, viewport: 600, maxOffset: 1000))
        // A List shorter than its panel doesn't scroll at all
        XCTAssertNil(ListKeyScroll.target(from: 0, forward: true, stops: stops, viewport: 600, maxOffset: 0))
    }
}
