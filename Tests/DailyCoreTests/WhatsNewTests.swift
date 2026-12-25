import AppKit
import XCTest
@testable import DailyCore

final class WhatsNewTests: XCTestCase {
    private let sample = """
    # What's new

    Words for people reading the file.

    ## Next

    - **Coming soon.** Something new. <!-- icon: star -->

    ## 0.2.17

    - **Drag a story out.** Drag any row into Mail. <!-- icon: hand.draw -->
    - **List text size.** ⌘+ and ⌘−.

    ## 0.2.15

    - **Swipe to change the day.** Swipe sideways. <!-- icon: arrow.left.and.right -->

    ## 0.2.12

    - **Natural arrow keys.** ↑ or ↓. <!-- icon: arrow.up.arrow.down -->
    """

    private func notes() throws -> WhatsNew { try WhatsNew.parse(sample) }
    private func versions(_ sheet: WhatsNew.Sheet?) -> [String] { sheet?.releases.map(\.version) ?? [] }

    // MARK: Reading the file

    func testReadsVersionsTitlesTextAndIcons() throws {
        let notes = try notes()
        XCTAssertEqual(notes.releases.map(\.version), ["Next", "0.2.17", "0.2.15", "0.2.12"])
        XCTAssertEqual(notes.releases[1].items[0], .init(title: "Drag a story out", text: "Drag any row into Mail.", icon: "hand.draw"))
    }

    func testALineWithoutAnIconGetsTheDefault() throws {
        XCTAssertEqual(try notes().releases[1].items[1], .init(title: "List text size", text: "⌘+ and ⌘−.", icon: WhatsNew.defaultIcon))
    }

    func testAVersionWithNoLinesIsLeftOut() throws {
        let notes = try WhatsNew.parse("## Next\n\n## 0.2.17\n\n- **A.** b.\n")
        XCTAssertEqual(notes.releases.map(\.version), ["0.2.17"])
    }

    func testRejectsALineThatIsNotABulletWithABoldTitle() {
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n\nSome prose.\n")) { error in
            XCTAssertEqual((error as? WhatsNew.ParseError)?.line, 3)
        }
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n- No title here.\n"))
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n- **Title only.**\n"))
    }

    func testRejectsANoteAboveEveryHeading() {
        // It would never show: nothing says which version it belongs to.
        XCTAssertThrowsError(try WhatsNew.parse("# What's new\n\n- **A.** b.\n\n## 0.2.17\n- **C.** d.\n")) { error in
            XCTAssertEqual((error as? WhatsNew.ParseError)?.line, 3)
        }
    }

    func testTheShippedNotesHaveNext() throws {
        // What the next release ships sits under ## Next until it's stamped.
        let text = try String(contentsOf: Self.file, encoding: .utf8)
        XCTAssertTrue(text.components(separatedBy: .newlines).contains("## Next"))
    }

    func testRejectsAHeadingThatIsNotAVersion() {
        XCTAssertThrowsError(try WhatsNew.parse("## Soon\n- **A.** b.\n"))
    }

    func testRejectsAnyOtherComment() {
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n- **A.** b. <!-- note to self -->\n"))
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n- **A.** b. <!-- icon: star\n"))
    }

    func testRejectsVersionsOutOfOrderAndNextBelowAVersion() {
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.15\n- **A.** b.\n## 0.2.17\n- **C.** d.\n"))
        XCTAssertThrowsError(try WhatsNew.parse("## 0.2.17\n- **A.** b.\n## Next\n- **C.** d.\n"))
    }

    // MARK: What a Mac sees

    func testOneVersionBehindSeesThatVersion() throws {
        // 0.2.16 was fix-only, so it has no notes
        let sheet = try notes().sheet(lastSeen: "0.2.15", current: "0.2.17")
        XCTAssertEqual(versions(sheet), ["0.2.17"])
        XCTAssertNil(sheet?.since)
        XCTAssertEqual(sheet?.heading, "What’s new in 0.2.17")
    }

    func testSkippedVersionsAreMergedNewestFirst() throws {
        let sheet = try notes().sheet(lastSeen: "0.2.10", current: "0.2.17")
        XCTAssertEqual(versions(sheet), ["0.2.17", "0.2.15", "0.2.12"])
        XCTAssertEqual(sheet?.heading, "What’s new since 0.2.10")
        XCTAssertEqual(sheet?.more, 0)
    }

    func testAlreadyReadShowsTheLatestVersion() throws {
        let sheet = try notes().sheet(lastSeen: "0.2.17", current: "0.2.17")
        XCTAssertEqual(versions(sheet), ["0.2.17"])
        XCTAssertNil(sheet?.since)
    }

    func testNothingStoredShowsTheLatestVersion() throws {
        XCTAssertEqual(versions(try notes().sheet(lastSeen: nil, current: "0.2.17")), ["0.2.17"])
    }

    func testAnOlderCopyOnlySeesVersionsUpToItself() throws {
        // Reinstalled 0.2.15 after reading 0.2.17's notes.
        XCTAssertEqual(versions(try notes().sheet(lastSeen: "0.2.17", current: "0.2.15")), ["0.2.15"])
    }

    func testVersionsCompareAsNumbers() throws {
        let notes = try WhatsNew.parse("## 0.2.10\n- **Ten.** t.\n## 0.2.9\n- **Nine.** n.\n")
        XCTAssertEqual(versions(notes.sheet(lastSeen: "0.2.8", current: "0.2.10")), ["0.2.10", "0.2.9"])
        XCTAssertGreaterThan(Version("0.2.10")!, Version("0.2.9")!)
        XCTAssertEqual(Version("1.0"), Version("1.0.0"))
        XCTAssertNil(Version("dev"))
    }

    func testNextIsTheRunningVersionInABuildNewerThanEveryRelease() throws {
        let sheet = try notes().sheet(lastSeen: "0.2.17", current: "0.2.18")
        XCTAssertEqual(versions(sheet), ["0.2.18"])
        XCTAssertEqual(sheet?.releases.first?.items.first?.title, "Coming soon")
    }

    func testManyItemsStopAtTheCapWithACountOfTheRest() throws {
        let sheet = try notes().sheet(lastSeen: "0.2.10", current: "0.2.17", cap: 2)
        XCTAssertEqual(versions(sheet), ["0.2.17"])
        XCTAssertEqual(sheet?.releases.first?.items.count, 2)
        XCTAssertEqual(sheet?.more, 2)
    }

    func testNoNotesAtAllIsNil() throws {
        XCTAssertNil(try WhatsNew.parse("# What's new\n").sheet(lastSeen: nil, current: "0.2.17"))
    }

    // MARK: The real file

    private static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("WHATS_NEW.md")

    /// The notes that ship read cleanly, fit the sheet, and draw an icon that
    /// macOS has. A typo in a symbol name fails here, not as a blank in the app.
    func testTheShippedNotesFitTheSheet() throws {
        let notes = try WhatsNew.parse(String(contentsOf: Self.file, encoding: .utf8))
        XCTAssertFalse(notes.releases.isEmpty)
        for release in notes.releases {
            for item in release.items {
                XCTAssertLessThanOrEqual(item.title.count, 40, "\(release.version): “\(item.title)” is too long for a title")
                XCTAssertLessThanOrEqual(item.text.count, 140, "\(release.version): “\(item.title)” needs a shorter line")
                XCTAssertNotNil(NSImage(systemSymbolName: item.icon, accessibilityDescription: nil), "\(release.version): no SF Symbol named \(item.icon)")
            }
        }
    }
}
