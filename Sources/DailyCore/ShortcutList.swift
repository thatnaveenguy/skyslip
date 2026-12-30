/// Every key the open day takes, as the Keyboard Shortcuts sheet lists them.
/// The keys themselves are handled in `NotchController`: one added there goes here too.
public enum ShortcutList {
    public struct Group: Equatable, Sendable {
        public let title: String
        public let rows: [Row]
    }

    public struct Row: Equatable, Sendable {
        public let title: String
        public let keys: [Part]

        /// The keys in words, for VoiceOver: "Command 1 to Command 9".
        public var spokenKeys: String { keys.map(\.spoken).joined(separator: " ") }
    }

    /// A key, drawn as a cap, or a word between keys.
    public enum Part: Equatable, Sendable {
        case key(String)
        case word(String)

        var spoken: String {
            switch self {
            case .word("–"): return "to"
            case .word(let word): return word
            case .key(let key):
                // "space" and "esc" are words already; "⌘F" is two keys
                guard key.contains(where: { Self.names[$0] != nil }) else { return key }
                return key.map { Self.names[$0] ?? String($0) }.joined(separator: " ")
            }
        }

        private static let names: [Character: String] = [
            "⌘": "Command", "⌥": "Option", "↑": "Up arrow", "↓": "Down arrow", "←": "Left arrow", "→": "Right arrow",
            "↩": "Return", "⌃": "Control", "+": "Plus", "−": "Minus", "?": "Question mark", "/": "Slash",
        ]
    }

    /// The row with a switch beside it (`Preferences.opensWithControl`).
    public static let openFromAnyApp = "Open or close from any app"

    /// `arrows`: which of ↑ and ↓ is next, so the row names them in the order it says.
    public static func groups(arrows: CardArrowKeys) -> [Group] {
        let next = arrows.move(for: .up) == .next ? "↑" : "↓"
        let previous = next == "↑" ? "↓" : "↑"
        return [
            Group(title: "Getting around", rows: [
                Row(title: openFromAnyApp, keys: [.key("⌃"), .word("twice")]),
                Row(title: "Next or previous story", keys: [.key(next), .key(previous)]),
                Row(title: "Day before or after", keys: [.key("←"), .key("→")]),
                Row(title: "Back to today", keys: [.key("T")]),
                Row(title: "Switch List and Cards", keys: [.key("V")]),
                Row(title: "Search the news", keys: [.key("⌘F"), .word("or"), .key("/")]),
                Row(title: "Show bookmarks", keys: [.key("B")]),
                Row(title: "Close", keys: [.key("esc")]),
            ]),
            Group(title: "Stories", rows: [
                Row(title: "Open a story in List", keys: [.key("⌘1"), .word("–"), .key("⌘9")]),
                Row(title: "Open the card in front", keys: [.key("space")]),
                Row(title: "Open the top search result", keys: [.key("↩")]),
                Row(title: "Keep the panel open as you open", keys: [.word("hold"), .key("⌥")]),
                Row(title: "Bookmark the story", keys: [.key("⌘D")]),
                Row(title: "Copy the story", keys: [.key("⌘C")]),
            ]),
            Group(title: "Reading", rows: [
                Row(title: "List text size", keys: [.key("⌘+"), .key("⌘−")]),
                Row(title: "Show these shortcuts", keys: [.key("?")]),
            ]),
        ]
    }

    /// Whether a key typed `characters` is "?", which opens the sheet. By what
    /// it types, as "?" is on a different key from one layout to the next.
    public static func isQuestionMark(_ characters: String?) -> Bool {
        characters == "?" || characters == "؟"
    }

    /// Whether a key typed `characters` is "/", which opens the search. By what
    /// it types too: on a German keyboard it's ⇧7.
    public static func isSlash(_ characters: String?) -> Bool {
        characters == "/"
    }
}
