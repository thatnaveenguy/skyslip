import Foundation

/// Control tapped twice, which opens and closes the day from any app.
///
/// It's told only about modifier keys, as those are all the app hears from
/// other apps without a permission. So ⌃C twice looks the same as two taps.
/// What tells them apart is macOS's running count of key presses and clicks:
/// on two taps this hands back the count from before the first, and the caller
/// opens the day only if it hasn't moved since (`NotchController.checkControlTaps`).
public struct ControlTwice: Equatable, Sendable {
    /// The longest a tap can be held.
    public static let longestTap: TimeInterval = 0.3
    /// The longest wait between the two taps.
    public static let longestGap: TimeInterval = 0.3

    /// Which modifiers are held, Caps Lock aside.
    public enum Held: Equatable, Sendable {
        case none, controlOnly, others
    }

    private enum Step: Equatable, Sendable {
        case idle
        case firstDown(at: TimeInterval, inputs: UInt32)
        case firstUp(at: TimeInterval, inputs: UInt32)
        case secondDown(at: TimeInterval, inputs: UInt32)
    }

    private var step: Step = .idle

    public init() {}

    /// A modifier key was pressed or released. When that completes two taps,
    /// returns what `inputs` was as the first began.
    /// - Parameters:
    ///   - isControl: The key is one of the Control keys.
    ///   - held: Which modifiers are held now.
    ///   - inputs: Read only as a first tap begins: every ⌘ and ⇧ comes here too.
    public mutating func modifierChanged(isControl: Bool, held: Held, at time: TimeInterval, inputs: () -> UInt32) -> UInt32? {
        guard isControl, held != .others else {
            step = .idle
            return nil
        }
        switch (step, held) {
        case (.firstDown(let start, let count), .none) where time - start <= Self.longestTap:
            step = .firstUp(at: time, inputs: count)
        case (.firstUp(let end, let count), .controlOnly) where time - end <= Self.longestGap:
            step = .secondDown(at: time, inputs: count)
        case (.secondDown(let start, let count), .none):
            step = .idle
            return time - start <= Self.longestTap ? count : nil
        case (.idle, .controlOnly), (.firstUp, .controlOnly):
            // The last tap was too long ago: this is a first one
            step = .firstDown(at: time, inputs: inputs())
        default:
            step = .idle
        }
        return nil
    }
}
