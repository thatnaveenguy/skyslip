import Foundation

/// A newer version someone can choose to install, as the Update button and its
/// sheet show it.
public struct UpdateOffer: Equatable, Sendable {
    public var version: String
    /// What's new in it, and in the versions skipped on the way to it. Nil when
    /// they all shipped without notes.
    public var notes: WhatsNew.Sheet?

    public init(version: String, notes: WhatsNew.Sheet?) {
        self.version = version
        self.notes = notes
    }

    /// `markdown` is the newest sections of `WHATS_NEW.md`, as the appcast has
    /// them for everyone; the offer keeps those newer than `installed`. Notes
    /// that don't fit that shape leave the offer without any rather than without
    /// an update.
    public init(version: String, markdown: String?, installed: String) {
        let notes = markdown.flatMap { try? WhatsNew.parse($0) }
        self.init(version: version, notes: notes?.update(from: installed, to: version))
    }
}

/// "Later" on a version: its button stays away for the rest of that day.
public struct UpdateLater: Equatable, Sendable {
    public var version: String
    /// The local day it was chosen, "2026-12-28".
    public var day: String

    public init(version: String, day: String) {
        self.version = version
        self.day = day
    }

    public func hides(_ version: String, on today: String) -> Bool {
        self.version == version && day == today
    }
}
