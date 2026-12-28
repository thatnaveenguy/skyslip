import XCTest
@testable import DailyCore

final class KeyLetterTests: XCTestCase {
    func testOtherAlphabetsGoByPosition() {
        // Russian: the keys that type a, z, x, c, v, t, d and b on a US keyboard
        let russian: [(UInt16, String, String)] = [
            (0, "ф", "a"), (6, "я", "z"), (7, "ч", "x"), (8, "с", "c"), (9, "м", "v"), (17, "е", "t"),
            (2, "в", "d"), (11, "и", "b"),
        ]
        for (keyCode, typed, letter) in russian {
            XCTAssertEqual(KeyLetter.letter(keyCode: keyCode, characters: typed), letter)
        }
        XCTAssertEqual(KeyLetter.letter(keyCode: 6, characters: "Я"), "z") // ⇧⌘Z
        XCTAssertNil(KeyLetter.letter(keyCode: 12, characters: "й")) // no shortcut on Q
    }

    func testLatinLayoutsGoByWhatTheKeyTypes() {
        XCTAssertEqual(KeyLetter.letter(keyCode: 9, characters: "V"), "v")
        // Dvorak: the key at V's position types k, and v is on another key
        XCTAssertEqual(KeyLetter.letter(keyCode: 9, characters: "k"), "k")
        XCTAssertEqual(KeyLetter.letter(keyCode: 47, characters: "v"), "v")
    }
}
