import Foundation

/// How a card in Cards view lays out its text.
public enum CardLayout: Equatable, Sendable {
    /// Standard story poster: a 21pt headline over a 16pt gist.
    case standard
    /// Slightly tighter headline for unusually long story headlines (181–300 chars).
    case compactHeadline
    /// Dense headline fallback for extreme story headlines (> 300 chars) so header
    /// and footer never clip off the card.
    case denseHeadline
    /// Every prompt, whatever its length, laid out like a story card: the gist is
    /// the headline, the prompt itself the body (sized by `PromptType`), then the
    /// @handle and links with a Copy icon at the row's end. A prompt longer than
    /// `PromptType.maxLines` stops there, under a fade, with "Show full prompt".
    case prompt

    /// Character threshold above which a story headline tightens.
    public static let longThreshold = 180
    /// Character threshold above which a non-prompt story headline switches to dense mode.
    public static let denseHeadlineThreshold = 300

    public static func of(_ item: Feed.Item) -> CardLayout {
        if item.isPrompt { return .prompt }
        let length = item.title.count
        if length > denseHeadlineThreshold { return .denseHeadline }
        if length > longThreshold { return .compactHeadline }
        return .standard
    }
}

/// The size a prompt card sets its prompt at, by the prompt's length: a short
/// one is read at a glance, so it can be large; a long one steps down so more
/// of it fits before the cut. Matches the approved "Headline and body" mock.
public struct PromptType: Equatable, Sendable {
    /// The prompt's point size.
    public let size: Double
    /// Line height as a multiple of `size` (CSS `line-height`).
    public let lineHeight: Double

    public init(size: Double, lineHeight: Double) {
        self.size = size
        self.lineHeight = lineHeight
    }

    /// Lines of prompt shown on the card. Past this, the card shows the first
    /// lines under a fade and "Show full prompt" opens the rest in a sheet.
    public static let maxLines = 7

    /// The sizes a prompt card's headline (the item's gist) steps down
    /// through when it's too long to leave room for the prompt, "Show full
    /// prompt" and the @handle row: its own 18.5pt, then the story card's
    /// smaller steps (`StoryType.smaller`).
    public static let headlineSizes: [Double] = [18.5] + StoryType.smaller.map(\.titleSize)

    /// The line counts to cut the prompt at when even the smallest headline
    /// leaves too little room for 7 lines: shorter than it already shows
    /// (`maxLines`, or all of it), down to 2.
    public static func cuts(lines: Int) -> [Int] {
        StoryType.cuts(hookLines: min(lines, maxLines))
    }

    /// Up to 140 characters: 19pt. Up to 300: 17pt. Longer: 15pt.
    public static func of(_ prompt: String) -> PromptType {
        switch prompt.count {
        case ...140: PromptType(size: 19, lineHeight: 1.4)
        case ...300: PromptType(size: 17, lineHeight: 1.45)
        default: PromptType(size: 15, lineHeight: 1.52)
        }
    }
}
