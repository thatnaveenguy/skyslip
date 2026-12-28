import Foundation
import ServiceManagement

/// "Open at login", through the system's login items (System Settings › General › Login Items).
enum LoginItem {
    /// Only an app bundle can be a login item; `swift run` builds can't.
    private static var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// The user's real home directory (`/Users/<name>`), even inside the App
    /// Sandbox where `NSHomeDirectory()` points at the container's `Data/` dir.
    private static var realHomeDirectory: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }

    /// Running from /Applications or ~/Applications, not a dev build.
    static var isInstalled: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        return isBundled && (path.hasPrefix("/Applications/") || path.hasPrefix(realHomeDirectory + "/Applications/"))
    }

    static var isEnabled: Bool {
        isBundled && SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) {
        guard isBundled else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("couldn't change Open at login: \(error.localizedDescription)")
        }
    }
}
