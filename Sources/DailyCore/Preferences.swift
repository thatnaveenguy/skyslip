import Foundation

/// List or Cards. The choice is remembered.
public enum ViewMode: String, Sendable {
    case list, cards
}

/// Where the app lives: in the notch (or top-centre without one), or as a
/// menu bar icon when another app occupies the notch.
public enum Placement: String, Sendable {
    case notch, menuBar
}

/// What the app remembers between launches, in `UserDefaults`.
public final class Preferences: @unchecked Sendable {
    public static let defaultFeedURL = URL(string: "https://skyslip.thecuriousengineer.dev/latest.json")!

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private enum Key {
        static let viewMode = "viewMode"
        static let placement = "placement"
        static let cardArrowKeys = "cardArrowKeys"
        static let textSize = "textSize"
        static let opensWithControl = "opensWithControl"
        static let lastSeenDate = "lastSeenDate"
        static let lastPeekedDate = "lastPeekedDate"
        static let etag = "feedETag"
        #if DEBUG
        static let feedURL = "feedURL"
        #endif
        static let launchedBefore = "launchedBefore"
        static let lastSeenWhatsNew = "lastSeenWhatsNew"
        static let skippedUpdate = "skippedUpdate"
        static let updateLater = "updateLater"
    }

    /// Cards until someone picks List: one story at a time, in its colour, stands
    /// out more than another list of links.
    public var viewMode: ViewMode {
        get { defaults.string(forKey: Key.viewMode).flatMap(ViewMode.init(rawValue:)) ?? .cards }
        set { defaults.set(newValue.rawValue, forKey: Key.viewMode) }
    }

    /// ↑ for the next card, as on the blog, until someone switches the arrows
    /// from the right-click menu.
    public var cardArrowKeys: CardArrowKeys {
        get { defaults.string(forKey: Key.cardArrowKeys).flatMap(CardArrowKeys.init(rawValue:)) ?? .upForNext }
        set { defaults.set(newValue.rawValue, forKey: Key.cardArrowKeys) }
    }

    /// List's text size: Medium (`TextSize.default`) until someone picks
    /// another from the right-click menu or with ⌘+ and ⌘−.
    public var textSize: TextSize {
        get { defaults.string(forKey: Key.textSize).flatMap(TextSize.init(rawValue:)) ?? .default }
        set { defaults.set(newValue.rawValue, forKey: Key.textSize) }
    }

    /// Whether tapping Control twice opens the day from any app. On until
    /// someone turns it off in the Keyboard Shortcuts sheet.
    public var opensWithControl: Bool {
        get { defaults.object(forKey: Key.opensWithControl) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.opensWithControl) }
    }

    /// Explicit placement chosen from the right-click menu. `nil` means automatic:
    /// notch / top-centre unless another app already occupies the physical notch.
    public var placement: Placement? {
        get { defaults.string(forKey: Key.placement).flatMap(Placement.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: Key.placement) }
    }

    /// The newest day the person has opened (or hidden for the day).
    public var lastSeenDate: String? {
        get { defaults.string(forKey: Key.lastSeenDate) }
        set { defaults.set(newValue, forKey: Key.lastSeenDate) }
    }

    /// The newest day the notch has popped for, so it pops once per day.
    public var lastPeekedDate: String? {
        get { defaults.string(forKey: Key.lastPeekedDate) }
        set { defaults.set(newValue, forKey: Key.lastPeekedDate) }
    }

    /// The cached feed's ETags, so an unchanged feed comes back as an empty 304.
    /// Usually one. The host's servers can give the same file different ETags, and
    /// then it's a list, stored as `If-None-Match` takes it: older versions of the
    /// app send this as it is.
    public var etag: String? {
        get { defaults.string(forKey: Key.etag) }
        set { defaults.set(newValue, forKey: Key.etag) }
    }

    /// The version whose What's new this Mac last showed. The right-click menu's
    /// "What's New in …" lists every version after it. Set to the running
    /// version on a launch that finds it empty (a new install, or the first
    /// version with What's new), so only later versions count as new.
    public var lastSeenWhatsNew: String? {
        get { defaults.string(forKey: Key.lastSeenWhatsNew) }
        set { defaults.set(newValue, forKey: Key.lastSeenWhatsNew) }
    }

    /// The version someone chose to skip. It isn't offered again unless they
    /// check for updates themselves.
    public var skippedUpdate: String? {
        get { defaults.string(forKey: Key.skippedUpdate) }
        set { defaults.set(newValue, forKey: Key.skippedUpdate) }
    }

    /// The last "Later", stored as the version and the day.
    public var updateLater: UpdateLater? {
        get {
            guard let saved = defaults.stringArray(forKey: Key.updateLater), saved.count == 2 else { return nil }
            return UpdateLater(version: saved[0], day: saved[1])
        }
        set { defaults.set(newValue.map { [$0.version, $0.day] }, forKey: Key.updateLater) }
    }

    /// Where to read the feed from. In debug builds, override with
    /// `defaults write ~/Library/Containers/com.nobodyme.daily/Data/Library/Preferences/com.nobodyme.daily.plist feedURL <url>`
    /// (a `file://` URL inside the container works too), or the `DAILY_FEED_URL`
    /// environment variable. Release builds always use the built-in HTTPS feed URL.
    public var feedURL: URL {
        #if DEBUG
        if let env = ProcessInfo.processInfo.environment["DAILY_FEED_URL"], let url = URL(string: env) {
            return url
        }
        if let saved = defaults.string(forKey: Key.feedURL), let url = URL(string: saved) {
            return url
        }
        #endif
        return Self.defaultFeedURL
    }

    /// Forget what was read and popped, so the current day pops again.
    public func resetReadState() {
        defaults.removeObject(forKey: Key.lastSeenDate)
        defaults.removeObject(forKey: Key.lastPeekedDate)
    }

    /// Whether an installed copy has run on this Mac before. Read it before
    /// `isFirstLaunch()`, which records this launch.
    public var hasLaunchedBefore: Bool { defaults.bool(forKey: Key.launchedBefore) }

    /// True once, on the very first launch.
    public func isFirstLaunch() -> Bool {
        if defaults.bool(forKey: Key.launchedBefore) { return false }
        defaults.set(true, forKey: Key.launchedBefore)
        return true
    }
}
