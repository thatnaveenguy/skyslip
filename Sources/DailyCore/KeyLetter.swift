/// The letter a shortcut's key stands for, on any keyboard layout.
public enum KeyLetter {
    /// Where the shortcuts' letters are on a US keyboard.
    private static let positions: [UInt16: String] = [0: "a", 2: "d", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 17: "t"]

    /// The letter typed, lowercased. On a layout with another alphabet (Cyrillic,
    /// Greek…) it's the one at that position on a US keyboard, as in other apps.
    /// Latin layouts that move letters (Dvorak, AZERTY) keep what they type.
    public static func letter(keyCode: UInt16, characters: String?) -> String? {
        guard let characters, !characters.isEmpty else { return nil }
        return characters.allSatisfy(\.isASCII) ? characters.lowercased() : positions[keyCode]
    }
}
