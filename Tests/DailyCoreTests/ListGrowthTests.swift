import XCTest
@testable import DailyCore

final class ListGrowthTests: XCTestCase {
    private let viewport = 520.0

    func testRowsAlwaysReachPastWhatShows() {
        XCTAssertEqual(ListGrowth.mustReach(visibleBottom: 520, viewport: viewport, step: 0), 780)
        // Scrolling back up is never less room
        XCTAssertEqual(ListGrowth.mustReach(visibleBottom: 520, viewport: viewport, step: -900), 780)
    }

    /// Flicked, the next frame, a little faster still, ends inside the rows built.
    func testAFastScrollNeverMeetsAMissingRow() {
        for step in stride(from: 10.0, through: 3000, by: 10) {
            let reach = ListGrowth.mustReach(visibleBottom: 5000, viewport: viewport, step: step)
            XCTAssertGreaterThanOrEqual(reach, 5000 + step * 1.25)
        }
    }

    /// The rows built a frame at a time go further than those that must be there,
    /// or a slow scroll would keep building in the frame that needs them.
    func testRowsAreBuiltAheadOfASlowScroll() {
        XCTAssertGreaterThan(ListGrowth.shouldReach(visibleBottom: 520, viewport: viewport),
                             ListGrowth.mustReach(visibleBottom: 520, viewport: viewport, step: 40) + viewport)
    }

    /// ↓ goes where it would with every row built: with rows only as far as
    /// `keyReach`, each press lands in the same place, down to the last row.
    func testArrowsLandWhereTheyWouldWithEveryRowBuilt() {
        // Rows of very different heights, a screen and more among them
        let heights = (0..<75).map { [70.0, 137, 300, 1400, 95][$0 % 5] }
        let tops = heights.indices.map { heights[..<$0].reduce(28, +) }
        let bottoms = zip(tops, heights).map { $0 + $1 }

        func stops(_ rows: Int) -> [Double] { ListKeyScroll.stops(labelTops: [], itemTops: Array(tops.prefix(rows))) }
        func built(through y: Double) -> Int { min((bottoms.firstIndex { $0 >= y } ?? 74) + 1, 75) }
        func target(from offset: Double, rows: Int) -> Double? {
            ListKeyScroll.target(from: offset, forward: true, stops: stops(rows),
                                 viewport: viewport, maxOffset: bottoms[rows - 1] - viewport)
        }
        var offset = 0.0, presses = 0
        while presses < 1000 {
            let showing = built(through: offset + viewport)
            let reach = ListGrowth.keyReach(offset: offset, viewport: viewport, stops: stops(showing))
            let next = target(from: offset, rows: max(showing, built(through: reach)))
            XCTAssertEqual(next, target(from: offset, rows: 75))
            guard let next else { break }
            offset = next
            presses += 1
        }
        XCTAssertEqual(offset, bottoms[74] - viewport)
    }
}
