import Foundation

/// Which of ↑ and ↓ shows what's next: the next card in Cards, the next item
/// in List. What's next always rises from below; this only picks the key.
/// Chosen with "Natural arrow keys" in the right-click menu.
public enum CardArrowKeys: String, CaseIterable, Sendable {
    /// ↑ for the next card, ↓ for the previous one: the arrow points the way
    /// the card moves, like pushing a phone feed up with a finger. The default,
    /// and the blog's keys. In List, ↑ brings the next item up the same way
    /// (`ListKeyScroll`).
    case upForNext
    /// ↓ for the next card, ↑ for the previous one: the arrow points the way
    /// you travel through the day, like ↓ in a list.
    case downForNext

    public enum Arrow: Sendable { case up, down }

    /// The card move an arrow key makes.
    public func move(for arrow: Arrow) -> ScrollPager.Move {
        switch (self, arrow) {
        case (.downForNext, .down), (.upForNext, .up): return .next
        case (.downForNext, .up), (.upForNext, .down): return .previous
        }
    }

    /// The other mapping, for the menu's toggle.
    public var swapped: CardArrowKeys { self == .downForNext ? .upForNext : .downForNext }
}

extension CardArrowKeys {
    /// The right-click menu's toggle, worded like the Mac's "Natural scrolling":
    /// it names the default, `upForNext`, and is ticked while that's on.
    /// Unticked, ↓ shows what's next.
    public static let menuTitle = "Natural arrow keys"
    /// The line under the title, on macOS 14.4 and later, where menus have one.
    /// It says what ticked means, so it stays the same either way. "What's next"
    /// covers both views: the next card in Cards, the next item in List.
    public static let menuSubtitle = "↑ shows what’s next"
}
