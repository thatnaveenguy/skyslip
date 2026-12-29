import DailyCore
import XCTest

final class CardArrowKeysTests: XCTestCase {
    func testUpBringsTheNextCardByDefault() {
        let preferences = Preferences(defaults: freshDefaults())
        XCTAssertEqual(preferences.cardArrowKeys, .upForNext)
        XCTAssertEqual(preferences.cardArrowKeys.move(for: .up), .next)
        XCTAssertEqual(preferences.cardArrowKeys.move(for: .down), .previous)
    }

    func testSwappingIsRemembered() {
        let defaults = freshDefaults()
        Preferences(defaults: defaults).cardArrowKeys = .downForNext
        let reopened = Preferences(defaults: defaults)
        XCTAssertEqual(reopened.cardArrowKeys, .downForNext)
        XCTAssertEqual(reopened.cardArrowKeys.move(for: .down), .next)
        XCTAssertEqual(reopened.cardArrowKeys.move(for: .up), .previous)
        XCTAssertEqual(reopened.cardArrowKeys.swapped, .upForNext)
    }
}
