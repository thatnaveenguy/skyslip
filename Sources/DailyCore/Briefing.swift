import Foundation

/// A day read aloud ("Listen"): the date, then every item in page order, with
/// its section's name where a new section starts. A story is its headline and
/// gist. A prompt is only its gist: the prompt itself is long, full of links and
/// code, and is there to be copied, not heard.
public struct Briefing: Equatable, Sendable {
    public struct Story: Equatable, Sendable {
        /// The card it is read from (`Card.id`), so Cards can follow along.
        public let card: Int
        public let section: String
        /// The first item of its section: its section's name is said before it.
        public let startsSection: Bool
        /// What is said first: a story's headline, or a prompt's gist.
        public let headline: String
        /// A story's gist, said after a short pause.
        public let gist: String?
        public let isPrompt: Bool
    }

    /// One utterance, and how long to wait after it.
    public struct Line: Equatable, Sendable {
        public let text: String
        /// The story it belongs to, or nil for the opening and closing lines.
        public let story: Int?
        public let pauseAfter: Double
    }

    /// Pauses, in seconds.
    public enum Pause {
        public static let afterOpening = 0.7
        public static let afterSection = 0.35
        public static let afterHeadline = 0.3
        /// Between one story and the next.
        public static let betweenStories = 0.9
    }

    public let date: String
    public let stories: [Story]

    public init(day: Feed.Day) {
        date = day.date
        stories = day.cards.map { card in
            let item = card.item
            if item.isPrompt {
                let gist = item.gist.map(Self.spoken).flatMap { $0.isEmpty ? nil : $0 }
                return Story(card: card.id, section: card.section.heading, startsSection: card.indexInSection == 0,
                             headline: gist ?? "A prompt from \(item.handle).", gist: nil, isPrompt: true)
            }
            let gist = item.gist.map(Self.spoken).flatMap { $0.isEmpty ? nil : $0 }
            return Story(card: card.id, section: card.section.heading, startsSection: card.indexInSection == 0,
                         headline: Self.spoken(item.title), gist: gist, isPrompt: false)
        }
    }

    /// "Daily AI news for Thursday, 10 December. 9 stories and 2 prompts."
    public var opening: String {
        let prompts = stories.filter(\.isPrompt).count
        let news = stories.count - prompts
        var counts = news == 1 ? "1 story" : "\(news) stories"
        if prompts > 0 { counts += prompts == 1 ? " and 1 prompt" : " and \(prompts) prompts" }
        return "Daily AI news for \(DayFormat.weekday(date)), \(DayFormat.dayMonth(date)). \(counts)."
    }

    /// "That's the Daily for Thursday."
    public var closing: String { "That's the Daily for \(DayFormat.weekday(date))." }

    /// Everything said from story `index` to the end. From the top (`index` nil)
    /// it starts with the opening line. Jumping into the middle of a section
    /// says the section's name too, so it's clear where it is.
    public func lines(from index: Int?) -> [Line] {
        var lines: [Line] = []
        let start: Int
        if let index {
            start = min(max(index, 0), stories.count)
        } else {
            start = 0
            lines.append(Line(text: opening, story: nil, pauseAfter: Pause.afterOpening))
        }
        for position in stories.indices where position >= start {
            let story = stories[position]
            if story.startsSection || position == start {
                lines.append(Line(text: Self.sentence(story.section), story: position, pauseAfter: Pause.afterSection))
            }
            if let gist = story.gist {
                lines.append(Line(text: story.headline, story: position, pauseAfter: Pause.afterHeadline))
                lines.append(Line(text: gist, story: position, pauseAfter: Pause.betweenStories))
            } else {
                lines.append(Line(text: story.headline, story: position, pauseAfter: Pause.betweenStories))
            }
        }
        lines.append(Line(text: closing, story: nil, pauseAfter: 0))
        return lines
    }

    /// The story read from `card`, if it's read.
    public func story(forCard card: Int) -> Int? {
        stories.firstIndex { $0.card == card }
    }

    // MARK: Moving between stories

    /// How long into a story ⏮ still goes to the one before it rather than back
    /// to its start, as in a music player.
    public static let restartAfter: TimeInterval = 3

    /// ⏭: the story after `current` (nil while the opening line is said), or nil
    /// past the last one.
    public func next(after current: Int?) -> Int? {
        let next = current.map { $0 + 1 } ?? 0
        return stories.indices.contains(next) ? next : nil
    }

    /// ⏮: back to the start of this story, or, in its first few seconds, to the
    /// story before it. Nil means back to the top, with the opening line.
    public func previous(from current: Int?, elapsed: TimeInterval) -> Int? {
        guard let current, stories.indices.contains(current) else { return nil }
        if elapsed >= Self.restartAfter { return current }
        return current > 0 ? current - 1 : nil
    }

    // MARK: Text

    /// The text as it should be said: no backticks, one line, "7x" as "7 times",
    /// and a full stop at the end so the voice falls at the end of it.
    static func spoken(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "`", with: "")
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\b(\d+(?:\.\d+)?)x\b"#, with: "$1 times", options: .regularExpression)
        return sentence(out.trimmingCharacters(in: .whitespaces))
    }

    private static func sentence(_ text: String) -> String {
        guard let last = text.last else { return text }
        return ".!?…".contains(last) ? text : text + "."
    }
}

/// Picks the voice Listen reads with. The Daily is in English, so it's the best
/// English voice installed: Premium over Enhanced over the compact voices every
/// Mac has, then the person's own English (en-GB, en-IN…), then the voice macOS
/// itself uses for that language. Novelty voices (Bubbles, Zarvox…) and Personal
/// Voice (which needs permission) are never picked.
public enum VoicePicker {
    public struct Voice: Equatable, Sendable {
        public let identifier: String
        public let name: String
        /// BCP 47, e.g. "en-GB".
        public let language: String
        /// `AVSpeechSynthesisVoiceQuality`'s raw value: 1 default, 2 enhanced, 3 premium.
        public let quality: Int
        public let isNovelty: Bool
        public let isPersonal: Bool

        public init(identifier: String, name: String, language: String, quality: Int, isNovelty: Bool = false, isPersonal: Bool = false) {
            self.identifier = identifier
            self.name = name
            self.language = language
            self.quality = quality
            self.isNovelty = isNovelty
            self.isPersonal = isPersonal
        }
    }

    /// The English the voice should speak: the person's own if their language is
    /// a kind of English, else American English.
    public static func language(for preferred: String) -> String {
        let normalised = preferred.replacingOccurrences(of: "_", with: "-")
        return normalised.lowercased().hasPrefix("en") ? normalised : "en-US"
    }

    /// The voice to use, or nil for none at all (then the system default).
    /// `systemDefaults` are the identifiers macOS picks for a language on its own.
    public static func best(of voices: [Voice], preferredLanguage: String, systemDefaults: Set<String>) -> Voice? {
        let wanted = language(for: preferredLanguage).lowercased()
        let candidates = voices.filter { $0.language.lowercased().hasPrefix("en") && !$0.isNovelty && !$0.isPersonal }
        return candidates.min { a, b in
            let (ra, rb) = (rank(a, wanted, systemDefaults), rank(b, wanted, systemDefaults))
            // Highest rank first, then by name, so the choice never depends on list order.
            return ra != rb ? rb.lexicographicallyPrecedes(ra) : a.name < b.name
        }
    }

    private static func rank(_ voice: Voice, _ wanted: String, _ defaults: Set<String>) -> [Int] {
        [
            voice.quality,
            voice.language.lowercased() == wanted ? 1 : 0,
            defaults.contains(voice.identifier) ? 1 : 0,
            // Today's voices over the old MacinTalk and Eloquence ones (Fred, Eddy…).
            voice.identifier.hasPrefix("com.apple.voice.") ? 1 : 0,
        ]
    }
}
