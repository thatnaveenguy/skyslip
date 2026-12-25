import DailyCore
import XCTest

final class TextSizeTests: XCTestCase {
    private func preferences() -> Preferences { Preferences(defaults: freshDefaults()) }

    func testMediumIsTheDefault() {
        XCTAssertEqual(preferences().textSize, .medium)
    }

    func testAChoiceIsRemembered() {
        let first = preferences()
        first.textSize = .small
        XCTAssertEqual(first.textSize, .small)
    }

    func testEachStepIsSmallerToTheHalfPoint() {
        // List's text, its day heading and the date beside it
        XCTAssertEqual([TextSize.large, .medium, .small].map { $0.points(16) }, [16, 14.5, 13])
        XCTAssertEqual([TextSize.large, .medium, .small].map { $0.points(30) }, [30, 27, 24])
        XCTAssertEqual([TextSize.large, .medium, .small].map { $0.points(18) }, [18, 16, 14.5])
        XCTAssertEqual(TextSize.medium.spacing(32), 29)
        XCTAssertEqual(TextSize.small.spacing(6.5), 5)
    }

    func testTextNeverGoesBelowTheLabelsAroundIt() {
        // List's 14pt @handles and links, at Small
        XCTAssertEqual(TextSize.small.points(14), 12)
        XCTAssertEqual(TextSize.small.points(12), 12)
        // Already under the floor at Large: kept as it is, never made bigger
        XCTAssertEqual(TextSize.small.points(11.5), 11.5)
        // Gaps have no floor
        XCTAssertEqual(TextSize.small.spacing(3), 2.5)
    }

    func testStepsStopAtEachEnd() {
        XCTAssertEqual(TextSize.large.smaller, .medium)
        XCTAssertEqual(TextSize.medium.smaller, .small)
        XCTAssertNil(TextSize.small.smaller)
        XCTAssertEqual(TextSize.small.bigger, .medium)
        XCTAssertEqual(TextSize.medium.bigger, .large)
        XCTAssertNil(TextSize.large.bigger)
    }

    func testShortcutsFollowTheTypedCharacter() {
        // US keyboard: ⌘= (⌘+ without shift), ⌘⇧= and ⌘−
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 24, characters: "="), 1)
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 24, characters: "+"), 1)
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 27, characters: "-"), -1)
        // Keypad
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 69, characters: "+"), 1)
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 78, characters: "-"), -1)
        // German: + has its own key; the US = key types ´, and US − types ß
        XCTAssertEqual(TextSize.shortcutStep(keyCode: 30, characters: "+"), 1)
        XCTAssertNil(TextSize.shortcutStep(keyCode: 24, characters: "´"))
        XCTAssertNil(TextSize.shortcutStep(keyCode: 27, characters: "ß"))
        // Other ⌘ shortcuts pass through
        XCTAssertNil(TextSize.shortcutStep(keyCode: 8, characters: "c"))
        XCTAssertNil(TextSize.shortcutStep(keyCode: 12, characters: "q"))
    }

    func testMenuListsBiggestFirst() {
        XCTAssertEqual(TextSize.menuOrder.map(\.title), ["Large", "Medium", "Small"])
        XCTAssertEqual(Set(TextSize.menuOrder), Set(TextSize.allCases))
    }

    func testStepsPastEitherEndRunIntoALimit() {
        XCTAssertEqual(TextSize.small.limit(stepping: -1), .smallest)
        XCTAssertEqual(TextSize.large.limit(stepping: 1), .largest)
        XCTAssertNil(TextSize.small.limit(stepping: 1))
        XCTAssertNil(TextSize.large.limit(stepping: -1))
        XCTAssertNil(TextSize.medium.limit(stepping: 1))
        XCTAssertNil(TextSize.medium.limit(stepping: -1))
        // Each tip names the key that goes back the other way
        XCTAssertTrue(TextSize.Limit.smallest.hint.hasPrefix("⌘+"))
        XCTAssertTrue(TextSize.Limit.largest.hint.hasPrefix("⌘−"))
    }
}
