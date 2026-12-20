import Foundation

/// ⌘1 to ⌘9 in List open the day's first nine items, in page order, as a
/// click on them would: the shortcut browsers use for their first tabs, and
/// Slack for its workspaces. Holding ⌘ for a moment shows each item's number
/// beside it. A day has 9 to 12 items, so the last few may have none.
public enum ListShortcut {
    /// How many items have a shortcut.
    public static let count = 9

    /// How long ⌘ is held alone before the numbers show. Chords like ⌘C and ⌘+
    /// are pressed within this time, so the numbers don't flash for them.
    public static let revealDelay: Double = 0.25

    /// The number shown for the item at `index` (from 0) in the day, if it has one.
    public static func number(forItemAt index: Int) -> Int? {
        (0..<count).contains(index) ? index + 1 : nil
    }

    /// The number a ⌘ shortcut asks for, from 1 to 9: a digit on the number row or the
    /// keypad. Keyboards that type something else on the number row without
    /// Shift (AZERTY's "&", "é" …) are matched by the key's position.
    public static func number(keyCode: UInt16, characters: String?) -> Int? {
        if let characters, characters.count == 1, let digit = Int(characters), (1...count).contains(digit) {
            return digit
        }
        return keyNumbers[keyCode]
    }

    /// The number row's 1 to 9, and the keypad's.
    private static let keyNumbers: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]
}
