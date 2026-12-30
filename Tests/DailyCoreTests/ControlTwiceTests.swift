import XCTest
@testable import DailyCore

final class ControlTwiceTests: XCTestCase {
    private var taps = ControlTwice()
    private var inputs: UInt32 = 7
    private var time: TimeInterval = 100

    private func reset() {
        taps = ControlTwice()
        inputs = 7
    }

    private func change(_ held: ControlTwice.Held, isControl: Bool = true, after wait: TimeInterval = 0.08) -> UInt32? {
        time += wait
        return taps.modifierChanged(isControl: isControl, held: held, at: time) { inputs }
    }

    private func tap(after wait: TimeInterval = 0.08, hold: TimeInterval = 0.08) -> UInt32? {
        XCTAssertNil(change(.controlOnly, after: wait), "it waits for the release")
        return change(.none, after: hold)
    }

    func testTheSecondReleaseCompletesIt() {
        XCTAssertNil(tap())
        XCTAssertEqual(tap(), 7)
    }

    func testFourTapsAreTwoPairs() {
        XCTAssertEqual((0..<4).map { _ in tap() }, [nil, 7, nil, 7])
    }

    func testItHandsBackTheCountFromBeforeTheFirstTap() {
        XCTAssertNil(tap())
        inputs = 9 // two keys pressed since
        XCTAssertEqual(tap(), 7)
        XCTAssertNil(tap())
        XCTAssertEqual(tap(), 9)
    }

    func testSlowTapsDoNothing() {
        XCTAssertNil(tap())
        XCTAssertNil(tap(after: ControlTwice.longestGap + 0.05))
        XCTAssertEqual(tap(), 7, "the late one counts as a first")
        reset()
        XCTAssertNil(tap(hold: ControlTwice.longestTap + 0.05))
        XCTAssertNil(tap())
        reset()
        XCTAssertNil(tap())
        XCTAssertNil(tap(hold: ControlTwice.longestTap + 0.05))
    }

    func testOtherModifiersStartItAgain() {
        XCTAssertNil(tap())
        XCTAssertNil(change(.others, isControl: false)) // ⇧ between the taps
        XCTAssertNil(change(.none, isControl: false))
        XCTAssertNil(tap())
        reset()
        XCTAssertNil(tap())
        XCTAssertNil(change(.others)) // ⌃ with ⌘ already held
        XCTAssertNil(change(.others))
    }

    func testOtherModifiersNeverReadTheCount() {
        XCTAssertNil(taps.modifierChanged(isControl: false, held: .others, at: 1) { XCTFail("read"); return 0 })
    }
}
