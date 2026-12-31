import Foundation

/// What changed in each version, read from `WHATS_NEW.md`, which the app ships
/// with. The right-click menu's "What's New in …" shows the versions this Mac
/// hasn't read yet (`sheet(lastSeen:current:)`).
///
/// The file is Markdown that reads well on GitHub, kept to a small shape the app
/// can lay out: a `## X.Y.Z` heading per version, newest first, and under it one
/// line per change,
///
///     - **Title.** One line saying what it does. <!-- icon: sf.symbol.name -->
///
/// The comment names the SF Symbol drawn beside it; GitHub doesn't show it.
/// `## Next` holds what the next release will ship, until the release PR
/// renames it (`scripts/whats-new.sh stamp`). Text before the first heading is
/// for people reading the file, and is skipped.
public struct WhatsNew: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var title: String
        public var text: String
        /// An SF Symbol name.
        public var icon: String

        public init(title: String, text: String, icon: String) {
            self.title = title
            self.text = text
            self.icon = icon
        }
    }

    public struct Release: Equatable, Sendable {
        /// "0.2.17", or "Next" for what isn't released yet.
        public var version: String
        public var items: [Item]

        public init(version: String, items: [Item]) {
            self.version = version
            self.items = items
        }
    }

    /// Newest first, as in the file, without the versions that have no notes.
    public var releases: [Release]

    public init(releases: [Release]) {
        self.releases = releases
    }

    /// Drawn when a line names no icon.
    public static let defaultIcon = "sparkles"
    public static let nextHeading = "Next"

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public var line: Int
        public var reason: String
        public var description: String { "WHATS_NEW.md line \(line): \(reason)" }
    }

    /// Reads the file. A line that doesn't fit the shape above is an error, so
    /// a test catches it before it ships rather than the app drawing it oddly.
    public static func parse(_ markdown: String) throws -> WhatsNew {
        var releases: [Release] = []
        var current: Release?
        for (offset, raw) in markdown.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let number = offset + 1
            if line.hasPrefix("## ") {
                if let current, !current.items.isEmpty { releases.append(current) }
                let version = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                guard version == nextHeading || Version(version) != nil else {
                    throw ParseError(line: number, reason: "a heading must be a version like 0.2.17, or Next")
                }
                current = Release(version: version, items: [])
            } else if current == nil, line.hasPrefix("- ") {
                throw ParseError(line: number, reason: "a note needs a version heading above it: ## Next or ## X.Y.Z")
            } else if current == nil || line.isEmpty {
                continue
            } else if line.hasPrefix("- ") {
                current?.items.append(try item(String(line.dropFirst(2)), line: number))
            } else {
                throw ParseError(line: number, reason: "under a version, only lines starting “- **Title.**”")
            }
        }
        if let current, !current.items.isEmpty { releases.append(current) }
        let named = releases.compactMap { Version($0.version) }
        guard zip(named, named.dropFirst()).allSatisfy({ $0 > $1 }) else {
            throw ParseError(line: 0, reason: "versions must be newest first, each once")
        }
        if let next = releases.firstIndex(where: { $0.version == nextHeading }), next != 0 {
            throw ParseError(line: 0, reason: "## Next must be the first heading")
        }
        return WhatsNew(releases: releases)
    }

    private static func item(_ text: String, line: Int) throws -> Item {
        var rest = text
        var icon = defaultIcon
        if let open = rest.range(of: "<!--") {
            guard let close = rest.range(of: "-->", range: open.upperBound..<rest.endIndex) else {
                throw ParseError(line: line, reason: "the comment isn't closed with -->")
            }
            let comment = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            guard comment.hasPrefix("icon:") else {
                throw ParseError(line: line, reason: "the only comment a line can have is <!-- icon: name -->")
            }
            icon = comment.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard !icon.isEmpty, !icon.contains(" ") else { throw ParseError(line: line, reason: "the icon needs an SF Symbol name") }
            rest = String(rest[..<open.lowerBound] + rest[close.upperBound...])
        }
        rest = rest.trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("**"), let end = rest.range(of: "**", range: rest.index(rest.startIndex, offsetBy: 2)..<rest.endIndex) else {
            throw ParseError(line: line, reason: "a line starts with its title in bold: - **Title.** …")
        }
        var title = rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound].trimmingCharacters(in: .whitespaces)
        if title.hasSuffix(".") { title.removeLast() }
        let body = rest[end.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw ParseError(line: line, reason: "the title is empty") }
        guard !body.isEmpty else { throw ParseError(line: line, reason: "the title needs a line after it") }
        return Item(title: title, text: body, icon: icon)
    }

    // MARK: What a Mac sees

    /// What a sheet shows: one version ("What's new in 0.2.17"), or every
    /// version since the one last read ("What's new since 0.2.14") or, in an
    /// update's, since the one installed.
    public struct Sheet: Equatable, Sendable {
        /// Set when each version needs its label, as when there's more than one:
        /// the version they're new since.
        public var since: String?
        public var releases: [Release]
        /// Items left out past `cap`, for "+ N more".
        public var more: Int

        public init(since: String?, releases: [Release], more: Int) {
            self.since = since
            self.releases = releases
            self.more = more
        }

        /// "What’s new in 0.2.17" or "What’s new since 0.2.14".
        public var heading: String {
            if let since { return "What’s new since \(since)" }
            return "What’s new in \(releases.first?.version ?? "")"
        }
    }

    /// Most items a sheet lists before "+ N more".
    public static let cap = 10

    /// The versions newer than `lastSeen` (the version whose notes this Mac last
    /// showed), up to the one running. With none new, the latest version's
    /// notes, so the menu item always shows something. Nil only when there are
    /// no notes at all.
    ///
    /// `## Next` counts as the running version when the build is newer than
    /// every stamped one (a build of `dev`), and is left out otherwise.
    public func sheet(lastSeen: String?, current: String, cap: Int = Self.cap) -> Sheet? {
        let running = Version(current)
        let newestStamped = releases.compactMap { Version($0.version) }.first
        let shown: [Release] = releases.compactMap { release in
            guard release.version == Self.nextHeading else {
                // A release newer than the app can't be in it.
                if let running, let version = Version(release.version), version > running { return nil }
                return release
            }
            guard let running else { return release }
            if let newestStamped, running <= newestStamped { return nil }
            return Release(version: current, items: release.items)
        }
        guard let latest = shown.first else { return nil }

        let seen = lastSeen.flatMap(Version.init)
        let unread = seen.map { seen in shown.filter { Version($0.version).map { $0 > seen } ?? true } } ?? []
        guard unread.count > 1, let lastSeen else {
            return Sheet(since: nil, releases: [unread.first ?? latest], more: 0)
        }
        return Self.capped(unread, since: lastSeen, cap: cap)
    }

    /// What an update from `installed` to `version` brings: the notes of every
    /// version after the first, up to the second. Nil when none of them has any.
    /// When `installed` isn't a version (a build of `dev`), `version`'s alone.
    public func update(from installed: String, to version: String, cap: Int = Self.cap) -> Sheet? {
        guard let target = Version(version) else { return nil }
        let current = Version(installed)
        let new = releases.filter { release in
            guard let version = Version(release.version) else { return false }
            guard let current else { return version == target }
            return version > current && version <= target
        }
        guard let first = new.first else { return nil }
        if new.count == 1, Version(first.version) == target {
            return Sheet(since: nil, releases: new, more: 0)
        }
        return Self.capped(new, since: installed, cap: cap)
    }

    private static func capped(_ unread: [Release], since: String, cap: Int) -> Sheet {
        var left = cap
        var kept: [Release] = []
        for release in unread where left > 0 {
            let items = Array(release.items.prefix(left))
            left -= items.count
            kept.append(Release(version: release.version, items: items))
        }
        let total = unread.reduce(0) { $0 + $1.items.count }
        return Sheet(since: since, releases: kept, more: total - (cap - left))
    }
}

/// A `MAJOR.MINOR.PATCH` version, compared part by part, so 0.2.10 comes after 0.2.9.
public struct Version: Comparable, Sendable {
    public var parts: [Int]

    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        self.parts = parts.map { $0! }
    }

    public static func < (lhs: Version, rhs: Version) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        let l = lhs.parts + Array(repeating: 0, count: count - lhs.parts.count)
        let r = rhs.parts + Array(repeating: 0, count: count - rhs.parts.count)
        return l.lexicographicallyPrecedes(r)
    }

    public static func == (lhs: Version, rhs: Version) -> Bool { !(lhs < rhs) && !(rhs < lhs) }
}
