import DailyCore
import XCTest

final class ListShortcutTests: XCTestCase {
    func testTheFirstNineItemsHaveANumber() {
        XCTAssertEqual((0..<12).map(ListShortcut.number(forItemAt:)), [1, 2, 3, 4, 5, 6, 7, 8, 9, nil, nil, nil])
        XCTAssertNil(ListShortcut.number(forItemAt: -1))
    }

    func testTheNumberRowAndKeypadDigits() {
        XCTAssertEqual(ListShortcut.number(keyCode: 18, characters: "1"), 1)
        XCTAssertEqual(ListShortcut.number(keyCode: 25, characters: "9"), 9)
        XCTAssertEqual(ListShortcut.number(keyCode: 83, characters: "1"), 1)
        XCTAssertEqual(ListShortcut.number(keyCode: 92, characters: nil), 9)
    }

    func testANumberRowThatTypesSomethingElse() {
        // AZERTY's number row, unshifted
        XCTAssertEqual(ListShortcut.number(keyCode: 18, characters: "&"), 1)
        XCTAssertEqual(ListShortcut.number(keyCode: 19, characters: "é"), 2)
        XCTAssertEqual(ListShortcut.number(keyCode: 28, characters: "!"), 8)
    }

    func testOtherKeysAreNotShortcuts() {
        XCTAssertNil(ListShortcut.number(keyCode: 29, characters: "0"))
        XCTAssertNil(ListShortcut.number(keyCode: 8, characters: "c"))
        XCTAssertNil(ListShortcut.number(keyCode: 24, characters: "="))
        XCTAssertNil(ListShortcut.number(keyCode: 27, characters: "-"))
    }
}
