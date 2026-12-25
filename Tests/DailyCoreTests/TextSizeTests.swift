import DailyCore
import XCTest

final class TextSizeTests: XCTestCase {
    private func preferences() -> Preferences {
        let name = "daily-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return Preferences(defaults: defaults)
    }

    func testMediumIsTheDefault() {
        XCTAssertEqual(TextSize.default, .medium)
        XCTAssertEqual(preferences().textSize, .medium)
    }

    func testLargeChangesNothing() {
        for size: Double in [10, 11.5, 12, 14, 16, 18.5, 21, 30] {
            XCTAssertEqual(TextSize.large.points(size), size)
            XCTAssertEqual(TextSize.large.spacing(size), size)
        }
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
        XCTAssertEqual(TextSize.shortcutStep(characters: "="), 1)
        XCTAssertEqual(TextSize.shortcutStep(characters: "+"), 1)
        XCTAssertEqual(TextSize.shortcutStep(characters: "-"), -1)
        // German: the US = key types ´, and US − types ß
        XCTAssertNil(TextSize.shortcutStep(characters: "´"))
        XCTAssertNil(TextSize.shortcutStep(characters: "ß"))
        // Other ⌘ shortcuts pass through
        XCTAssertNil(TextSize.shortcutStep(characters: "c"))
        XCTAssertNil(TextSize.shortcutStep(characters: "q"))
    }

    func testMenuListsBiggestFirst() {
        XCTAssertEqual(TextSize.menuOrder.map(\.title), ["Large", "Medium", "Small"])
        XCTAssertEqual(TextSize.menuTitle, "List Text Size")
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
