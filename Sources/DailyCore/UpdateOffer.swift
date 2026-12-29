import Foundation

/// A newer version someone can choose to install, as the Update button and its
/// sheet show it.
public struct UpdateOffer: Equatable, Sendable {
    public var version: String
    /// What's new in it. Empty when it shipped without notes.
    public var notes: [WhatsNew.Item]

    public init(version: String, notes: [WhatsNew.Item]) {
        self.version = version
        self.notes = notes
    }

    /// `markdown` is the version's lines from `WHATS_NEW.md`, as its appcast has
    /// them. Lines that don't fit that shape leave the offer without notes
    /// rather than without an update.
    public init(version: String, markdown: String?) {
        let release = markdown.flatMap { try? WhatsNew.parse("## \(WhatsNew.nextHeading)\n\($0)") }?.releases.first
        self.init(version: version, notes: release?.items ?? [])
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
