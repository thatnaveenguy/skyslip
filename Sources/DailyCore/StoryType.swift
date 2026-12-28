import CoreText
import Foundation

/// The type a story card sets its headline and hook in. A card starts at its
/// layout's own size (`of(_:)`); a story too long for that steps down through
/// `smaller`, the headline shrinking faster than the hook and the hook going
/// fainter, so the two still read apart. Below `floor` the hook is cut instead
/// (`cuts(hookLines:)`), with "Show full story" opening the rest.
public struct StoryType: Equatable, Sendable {
    public let titleSize: Double
    /// The size `code` runs in the headline are set at.
    public let codeSize: Double
    /// The headline's `.kerning`.
    public let tracking: Double
    public let gistSize: Double
    /// Between the headline, the hook and the links row.
    public let spacing: Double
    /// The hook's ink opacity on a dark poster (a light one draws it at full ink).
    public let gistOpacity: Double

    public init(titleSize: Double, codeSize: Double, tracking: Double,
                gistSize: Double, spacing: Double, gistOpacity: Double = 0.88) {
        self.titleSize = titleSize
        self.codeSize = codeSize
        self.tracking = tracking
        self.gistSize = gistSize
        self.spacing = spacing
        self.gistOpacity = gistOpacity
    }

    /// A 21pt headline over a 16pt hook.
    public static let standard = StoryType(titleSize: 21, codeSize: 19, tracking: -0.4, gistSize: 16, spacing: 12)
    /// A headline of 181–300 characters: 18pt over 15.5pt.
    public static let compact = StoryType(titleSize: 18, codeSize: 16.5, tracking: -0.3, gistSize: 15.5, spacing: 11)
    /// The smallest step, and a headline over 300 characters' own size: 15.5pt
    /// Semibold over a 14pt hook at 74%, set 13pt apart.
    public static let floor = StoryType(titleSize: 15.5, codeSize: 14.5, tracking: -0.2, gistSize: 14, spacing: 13, gistOpacity: 0.74)

    /// The steps below a card's own size, largest first, ending at `floor`.
    public static let smaller: [StoryType] = [
        StoryType(titleSize: 17.5, codeSize: 16, tracking: -0.3, gistSize: 15, spacing: 13, gistOpacity: 0.78),
        StoryType(titleSize: 16.5, codeSize: 15, tracking: -0.25, gistSize: 14.5, spacing: 13, gistOpacity: 0.76),
        floor,
    ]

    /// A hook longer than this at the card's own size starts a step down, so
    /// the card keeps room around the story instead of filling up, and the
    /// card's big number gives way.
    public static let roomyHookLines = 5

    /// Clear space kept above and below the story on a card, from the header
    /// row and the card's foot.
    public static let gap = 28.0

    /// The card's own size for `layout`. A prompt has its own type (`PromptType`).
    public static func of(_ layout: CardLayout) -> StoryType {
        switch layout {
        case .standard, .prompt: .standard
        case .compactHeadline: .compact
        case .denseHeadline: .floor
        }
    }

    /// The sizes to try, in order, for a story laid out as `layout` whose hook
    /// takes `hookLines(type)` lines at a type's size: the card's own size if
    /// its hook fits in `roomyHookLines` there (a dense headline's always
    /// does: it's the floor), then every smaller step. The last is `floor`.
    public static func steps(for layout: CardLayout, hookLines: (StoryType) -> Int) -> [StoryType] {
        let own = of(layout)
        let roomy = own == floor || hookLines(own) <= roomyHookLines
        return (roomy ? [own] : []) + smaller.filter { $0.titleSize < own.titleSize }
    }

    /// The hook's line counts to cut at when even `floor` can't hold the whole
    /// story: longest first, down to 2 lines.
    public static func cuts(hookLines: Int) -> [Int] {
        hookLines > 2 ? Array((2..<hookLines).reversed()) : []
    }
}

/// The type of "Show full story", the sheet with a story's whole headline and
/// hook: as on the card, a longer headline is set smaller, over a smaller,
/// fainter hook set further off, so the two read apart.
public struct StorySheetType: Equatable, Sendable {
    public let titleSize: Double
    public let gistSize: Double
    public let gistOpacity: Double
    /// Between the headline and the hook.
    public let gap: Double

    public init(titleSize: Double, gistSize: Double, gistOpacity: Double, gap: Double) {
        self.titleSize = titleSize
        self.gistSize = gistSize
        self.gistOpacity = gistOpacity
        self.gap = gap
    }

    /// By the card's headline tier (`CardLayout`): up to 180 characters 17pt
    /// over 15pt; up to 300, 16.5 over 14.5; longer, 15.5 over 14.
    public static func of(_ layout: CardLayout) -> StorySheetType {
        switch layout {
        case .standard, .prompt: StorySheetType(titleSize: 17, gistSize: 15, gistOpacity: 0.88, gap: 10)
        case .compactHeadline: StorySheetType(titleSize: 16.5, gistSize: 14.5, gistOpacity: 0.78, gap: 15)
        case .denseHeadline: StorySheetType(titleSize: 15.5, gistSize: 14, gistOpacity: 0.74, gap: 18)
        }
    }
}

/// A card's "@handle  link ↗  link ↗" row kept to `maxLines`: the links that
/// fit, then "+N more" for the rest, wrapped as the row wraps (a link that
/// doesn't fit on a line moves to the next one whole). A link wider than a
/// whole line is cut short to one line with "…". There's always at least one
/// link when the story has any.
public enum LinkFold {
    public static let maxLines = 2

    public struct Fold: Equatable, Sendable {
        /// How many of the links to show; the rest go behind "+N more".
        public let shown: Int
        /// When even the first link won't fit, the width to cut it short to,
        /// so "+N more" fits beside it.
        public let firstLinkWidth: Double?

        public init(shown: Int, firstLinkWidth: Double? = nil) {
            self.shown = shown
            self.firstLinkWidth = firstLinkWidth
        }
    }

    /// The fold for these links, measured in `font` ("+N more" in
    /// `moreFont`), items `spacing` apart in a row `width` wide.
    public static func fold(handle: String, labels: [String], font: CTFont, moreFont: CTFont,
                            spacing: Double, width: Double) -> Fold {
        fold(handleWidth: self.width(of: "@\(handle)", font),
             linkWidths: labels.map { self.width(of: label($0), font) },
             moreWidth: { self.width(of: more($0), moreFont) },
             spacing: spacing, width: width)
    }

    /// As above, with the items' widths given: the handle's, each link's, and
    /// "+N more"'s for `N` links left out. All the links if they fit;
    /// otherwise the most that fit with "+N more" after them; at the least,
    /// the first link, cut short to leave room for "+N more".
    public static func fold(handleWidth: Double, linkWidths: [Double], moreWidth: (Int) -> Double,
                            spacing: Double, width: Double) -> Fold {
        // An item wider than the row takes a line of its own, cut short.
        let handle = min(handleWidth, width)
        let links = linkWidths.map { min($0, width) }
        for k in stride(from: links.count, through: 1, by: -1) {
            var widths = [handle] + links.prefix(k)
            if k < links.count { widths.append(moreWidth(links.count - k)) }
            if lines(widths, spacing: spacing, width: width) <= maxLines { return Fold(shown: k) }
        }
        guard !links.isEmpty else { return Fold(shown: 0) }
        // Not even one link fits with "+N more": cut the first one short so
        // "+N more" fits beside it, on the line after the handle.
        return Fold(shown: 1, firstLinkWidth: max(0, width - spacing - moreWidth(links.count - 1)))
    }

    /// Lines items `widths` wide take, `spacing` apart, wrapped at `width`.
    public static func lines(_ widths: [Double], spacing: Double, width: Double) -> Int {
        var count = 1, x = 0.0
        for (index, w) in widths.enumerated() {
            if index > 0, x + spacing + w > width {
                count += 1
                x = w
            } else {
                x += (index > 0 ? spacing : 0) + w
            }
        }
        return count
    }

    /// A link as the row shows it: "label ↗".
    public static func label(_ label: String) -> String { "\(label) ↗" }

    /// "+3 more"
    public static func more(_ count: Int) -> String { "+\(count) more" }

    /// The width of `text` set in `font`, rounded up.
    public static func width(of text: String, _ font: CTFont) -> Double {
        let key = NSAttributedString.Key(kCTFontAttributeName as String)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [key: font]))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}
