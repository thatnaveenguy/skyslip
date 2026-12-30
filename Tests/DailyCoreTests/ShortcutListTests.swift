import XCTest
@testable import DailyCore

final class ShortcutListTests: XCTestCase {
    private func row(_ title: String, _ arrows: CardArrowKeys = .upForNext) -> ShortcutList.Row? {
        ShortcutList.groups(arrows: arrows).flatMap(\.rows).first { $0.title == title }
    }

    func testTheNextStorysArrowComesFirst() {
        XCTAssertEqual(row("Next or previous story")?.keys, [.key("↑"), .key("↓")])
        XCTAssertEqual(row("Next or previous story", .downForNext)?.keys, [.key("↓"), .key("↑")])
    }

    func testNoKeyIsListedTwice() {
        for arrows in [CardArrowKeys.upForNext, .downForNext] {
            let keys = ShortcutList.groups(arrows: arrows).flatMap(\.rows).flatMap(\.keys).filter { $0 != .word("–") }
            for (index, key) in keys.enumerated() { XCTAssertFalse(keys[..<index].contains(key), "\(key)") }
        }
    }

    func testKeysReadAsWords() {
        XCTAssertEqual(row("Open a story in List")?.spokenKeys, "Command 1 to Command 9")
        XCTAssertEqual(row("Keep the panel open as you open")?.spokenKeys, "hold Option")
        XCTAssertEqual(row(ShortcutList.openFromAnyApp)?.spokenKeys, "Control twice")
        XCTAssertEqual(row("Close")?.spokenKeys, "esc")
        XCTAssertEqual(row("Search the news")?.spokenKeys, "Command F or Slash")
        XCTAssertEqual(row("Switch List and Cards")?.spokenKeys, "V")
    }

    func testQuestionMarkGoesByWhatTheKeyTypes() {
        XCTAssertTrue(ShortcutList.isQuestionMark("?"))
        XCTAssertTrue(ShortcutList.isQuestionMark("؟")) // Arabic
        XCTAssertFalse(ShortcutList.isQuestionMark("/"))
        XCTAssertFalse(ShortcutList.isQuestionMark(nil))
    }

    func testSlashGoesByWhatTheKeyTypes() {
        XCTAssertTrue(ShortcutList.isSlash("/"))
        XCTAssertFalse(ShortcutList.isSlash("?"))
        XCTAssertFalse(ShortcutList.isSlash(nil))
    }
}
