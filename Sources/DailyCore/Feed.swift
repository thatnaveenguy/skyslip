import Foundation

public extension URL {
    /// True only for `https://` URLs with a non-empty, non-whitespace host and
    /// no embedded userinfo (`user@host`).
    /// Feed links are opened via `NSWorkspace.shared.open`, so non-HTTPS
    /// schemes (`http://`, `file://`, `smb://`, `javascript:`, app deep-links,
    /// etc.) are rejected to prevent arbitrary local execution or redirects.
    var isSafeHTTPS: Bool {
        guard let components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              let host = components.host,
              !host.isEmpty,
              !host.contains(where: \.isWhitespace)
        else { return false }
        return true
    }
}

/// The last week of the Daily AI news, as the blog publishes it at
/// `https://thecuriousengineer.dev/daily/latest.json` (built from
/// `src/pages/daily/latest.json.ts` in the blog repo).
public struct Feed: Codable, Equatable, Sendable {
    /// The newest format this app understands. The blog only bumps it for a
    /// change that would break older readers; new fields are simply ignored.
    public static let supportedVersion = 1

    public var version: Int
    /// Up to seven days, newest first.
    public var days: [Day]
    /// The day before the oldest one here, which only the blog has.
    public var earlier: DayLink?

    public struct DayLink: Codable, Equatable, Sendable {
        public var date: String
        public var url: URL
    }

    public struct Day: Codable, Equatable, Sendable, Identifiable {
        /// `YYYY-MM-DD`
        public var date: String
        /// The day's page on the blog.
        public var url: URL
        public var sections: [Section]
        public var id: String { date }

        /// How many items the day has, prompts included.
        public var count: Int { sections.reduce(0) { $0 + $1.items.count } }

        /// The first story of the day (the "Top story" section when there is one).
        public var topStory: Card? { cards.first { !$0.item.isPrompt } }

        /// Every item in page order, with where it sits in the day and in its section.
        public var cards: [Card] {
            let total = count
            var cards: [Card] = []
            for section in sections {
                for (index, item) in section.items.enumerated() {
                    cards.append(Card(id: cards.count, section: section, item: item, indexInSection: index, dayCount: total))
                }
            }
            return cards
        }
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public var heading: String
        /// Four shades of the section's colour (base, lighter, deeper, palest or deepest).
        /// Cards cycles through them, like the blog.
        public var shades: [String]
        /// The text colour that reads on every shade.
        public var ink: String
        /// The section's colour as a small mark, when the base shade wouldn't read as one:
        /// Prompts' posters are a near-black teal, lost as a dot on the black panel, so the
        /// feed names the teal itself. Feeds built before the blog had this leave it out.
        public var accent: String?
        /// The colour of the section's bullet in List and Peek, and of its wing on the pill.
        public var mark: String { accent ?? shades.first ?? "#8B949E" }
        /// The section's colour bright enough to read on its own dark posters: the
        /// mark at OKLCH lightness 0.82, a little more saturated. A prompt card's
        /// "Show full prompt" and its sheet's Copy prompt button are set in it.
        public var highlight: RGB { RGB(hex: mark).withLightness(0.82, chromaScale: 1.15) }
        /// Dark text on a light colour (Builders' orange, Product launches' yellow).
        /// Its posters aren't darkened and its text isn't faded, as either would take
        /// dark text below 4.5:1, as on the blog.
        public var hasDarkInk: Bool { RGB(hex: ink).luminance < 0.5 }
        public var items: [Item]
        public var id: String { heading }
        public var isPrompts: Bool { items.allSatisfy(\.isPrompt) && !items.isEmpty }
    }

    public struct Item: Codable, Hashable, Sendable {
        /// "story" or "prompt". Kept as a string so a new kind doesn't break decoding.
        public var kind: String
        /// The headline, or the prompt itself.
        public var title: String
        /// One line on why it matters.
        public var gist: String?
        /// Who posted it on X, without the @.
        public var handle: String
        /// The X post the item opens.
        public var url: URL
        /// Other links, shown after the handle.
        public var extras: [Link]
        public var isPrompt: Bool { kind == "prompt" }

        /// The prompt as Copy prompt puts it on the clipboard: its exact text,
        /// without the backticks that mark code.
        public var promptText: String { title.replacingOccurrences(of: "`", with: "") }

        /// The whole post as Copy puts it on the clipboard, without the
        /// backticks that mark code, as the blog's Copy does. A story is its
        /// headline and gist, who posted it, and the post's link:
        ///
        ///     Headline. Gist. (@handle)
        ///     https://x.com/handle/status/1
        ///
        /// A prompt is its summary and who posted it, the prompt, and the link,
        /// a blank line apart so the prompt stands on its own.
        public var copyText: String {
            let plain = { (text: String) in text.replacingOccurrences(of: "`", with: "") }
            if isPrompt {
                let lead = gist.map { "\(plain($0)) (@\(handle))" } ?? "@\(handle)"
                return "\(lead)\n\n\(promptText)\n\n\(url.absoluteString)"
            }
            let words = [title, gist].compactMap { $0 }.map(plain).joined(separator: " ")
            return "\(words) (@\(handle))\n\(url.absoluteString)"
        }
    }

    public struct Link: Codable, Hashable, Sendable {
        public var label: String
        public var url: URL
    }

    public enum DecodeError: Error, Equatable {
        case unsupportedVersion(Int)
        case empty
    }

    public static func decode(_ data: Data) throws -> Feed {
        var feed = try JSONDecoder().decode(Feed.self, from: data)
        guard feed.version <= supportedVersion else { throw DecodeError.unsupportedVersion(feed.version) }
        feed = feed.sanitizingURLs()
        guard let latest = feed.days.first, latest.count > 0 else { throw DecodeError.empty }
        return feed
    }

    /// Drops any link, item, section, or day whose URL isn't `https://` with a
    /// host, so a malformed or tampered feed entry can never reach `openURL`.
    private func sanitizingURLs() -> Feed {
        let safeEarlier = earlier.flatMap { $0.url.isSafeHTTPS ? $0 : nil }
        let safeDays: [Day] = days.compactMap { day in
            guard day.url.isSafeHTTPS else { return nil }
            let safeSections: [Section] = day.sections.compactMap { section in
                let safeItems: [Item] = section.items.compactMap { item in
                    guard item.url.isSafeHTTPS else { return nil }
                    var clean = item
                    clean.extras = item.extras.filter { $0.url.isSafeHTTPS }
                    return clean
                }
                guard !safeItems.isEmpty else { return nil }
                var clean = section
                clean.items = safeItems
                return clean
            }
            guard !safeSections.isEmpty else { return nil }
            var clean = day
            clean.sections = safeSections
            return clean
        }
        return Feed(version: version, days: safeDays, earlier: safeEarlier)
    }

    /// Today's news: the newest day. What the pill and the pop are about.
    public var latest: Day { days[0] }

    /// What "‹" leads to from the day at `index`: an older day in the feed, or
    /// (from the oldest one) the blog's page for the day before it.
    public enum Older: Equatable, Sendable {
        case day(Int)
        case blog(DayLink)
        case none
    }

    public func older(than index: Int) -> Older {
        if days.indices.contains(index + 1) { return .day(index + 1) }
        if let earlier { return .blog(earlier) }
        return .none
    }

    /// The newer day's index, if `index` isn't already the newest.
    public func newer(than index: Int) -> Int? {
        index > 0 && days.indices.contains(index - 1) ? index - 1 : nil
    }
}

/// One item with its section, as Cards shows it.
public struct Card: Identifiable, Equatable, Sendable {
    /// Its place in the day, from 0.
    public let id: Int
    public let section: Feed.Section
    public let item: Feed.Item
    public let indexInSection: Int
    /// How many items the day has.
    public let dayCount: Int

    /// "9 / 10": one count through the whole day, as on the blog, so the 9th
    /// card says where it is in the day rather than in its section.
    public var position: String { "\(id + 1) / \(dayCount)" }
    /// "09": the big faint number on the poster.
    public var number: String { String(format: "%02d", id + 1) }
    /// A long section cycles through its four shades, so each card changes colour
    /// but stays its section's colour (the blog's `nth-child(4n + …)` rule).
    public var shade: String {
        guard !section.shades.isEmpty else { return "#000000" }
        return section.shades[indexInSection % section.shades.count]
    }
    /// The poster's colour: the shade darkened as in the blog's dark mode, except
    /// under dark text, where darkening would leave the text hard to read.
    public var poster: RGB {
        let colour = RGB(hex: shade)
        return section.hasDarkInk ? colour : colour.mixedWithBlack(keeping: RGB.darkModeMix)
    }
}
