import Foundation

/// The feed names the latest released version (`Feed.appVersion`), so a release
/// is noticed with the news instead of at the next daily update check.
public enum UpdateAnnouncement {
    /// Whether to look for an update now: `announced` is newer than the version
    /// running, and newer than the last one looked for. So a version is looked
    /// for once, however often the feed is read, and one that can't be installed
    /// (or was skipped) doesn't start a check every half hour.
    public static func shouldCheck(announced: String?, running: String, lastChecked: String?) -> Bool {
        guard let announced = announced.flatMap(Version.init), let running = Version(running), announced > running else { return false }
        guard let lastChecked = lastChecked.flatMap(Version.init) else { return true }
        return announced > lastChecked
    }
}
