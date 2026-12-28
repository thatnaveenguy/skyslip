import AppKit
import Combine
import DailyCore
import Sparkle

/// Updates, through Sparkle. Once a day, or as soon as the feed names a newer
/// version (`feedAnnounced`), it fetches `appcast.xml` from the latest GitHub
/// Release (about 1 KB). When there's a newer version it
/// downloads it in the background, checks its EdDSA signature against
/// `SUPublicEDKey`, and installs it silently once the panel is collapsed and
/// the Mac is idle or locked (or when the app quits, whichever comes first).
/// Settings are in Support/Info.plist.
///
/// It never opens a window on its own: a scheduled check that has an update
/// ready (or one Sparkle couldn't install by itself) turns the menu's
/// "Check for Updates" into "Update to X" instead, so it stays quiet like
/// the rest of the app.
@MainActor
final class Updates: NSObject, ObservableObject {
    /// The version waiting to be installed, if a scheduled check found one.
    @Published private(set) var waiting: String?

    private var controller: SPUStandardUpdaterController?
    private let isPanelBusy: @MainActor () -> Bool
    private let hasOtherWindows: @MainActor () -> Bool
    private let idleSeconds: @MainActor () -> TimeInterval
    private let idleThreshold: TimeInterval

    /// The last version the feed announced that was looked for.
    private var lastAnnounced: String?
    private var pendingInstall: (() -> Void)?
    private var idleTimer: Timer?
    private var lockObservers: [NSObjectProtocol] = []

    /// Only installed copies update themselves, so a dev build run from build/
    /// isn't replaced by the latest release. In debug builds `DAILY_UPDATES=1`
    /// turns it on anyway, for testing.
    static var isEnabled: Bool {
        #if DEBUG
        LoginItem.isInstalled || ProcessInfo.processInfo.environment["DAILY_UPDATES"] == "1"
        #else
        LoginItem.isInstalled
        #endif
    }

    init(
        isPanelBusy: @escaping @MainActor () -> Bool = { false },
        // About's and Sparkle's windows have title bars. The panel doesn't, nor
        // does the menu bar icon, which has a window of its own in NSApp.windows.
        hasOtherWindows: @escaping @MainActor () -> Bool = { NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) } },
        idleSeconds: @escaping @MainActor () -> TimeInterval = { NotchModel.idleSeconds() }
    ) {
        self.isPanelBusy = isPanelBusy
        self.hasOtherWindows = hasOtherWindows
        self.idleSeconds = idleSeconds
        #if DEBUG
        if ProcessInfo.processInfo.environment["DAILY_UPDATES"] == "1",
           let raw = ProcessInfo.processInfo.environment["DAILY_UPDATE_IDLE_SECONDS"],
           let seconds = Double(raw), seconds > 0 {
            self.idleThreshold = seconds
        } else {
            self.idleThreshold = UpdateInstallPolicy.idleThreshold
        }
        #else
        self.idleThreshold = UpdateInstallPolicy.idleThreshold
        #endif
        super.init()
        guard Self.isEnabled, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    var isRunning: Bool { controller != nil }

    func checkForUpdates() {
        // If an update is already downloaded and staged for idle/quit install,
        // Sparkle's update cycle is paused waiting on us — apply it straight away.
        if pendingInstall != nil {
            installPending(reason: "manual")
            return
        }
        controller?.checkForUpdates(nil)
    }

    /// The feed was read, and names `version` as the latest release. A newer one
    /// starts the same quiet check the daily timer does, which then counts a day
    /// from it. One already under way or waiting to install is left alone, and
    /// the next read of the feed asks again.
    func feedAnnounced(_ version: String?) {
        guard let updater = controller?.updater, updater.automaticallyChecksForUpdates,
              waiting == nil, pendingInstall == nil, !updater.sessionInProgress,
              let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              UpdateAnnouncement.shouldCheck(announced: version, running: running, lastChecked: lastAnnounced)
        else { return }
        lastAnnounced = version
        DebugHooks.log("the feed announced \(version ?? "")")
        updater.checkForUpdatesInBackground()
    }

    // MARK: Silent idle relaunch

    private func stageForIdleInstall(version: String, handler: @escaping () -> Void) {
        pendingInstall = handler
        waiting = version
        DebugHooks.log("update \(version) staged; waiting for idle (\(Int(idleThreshold))s) or screen lock")
        installLockObservers()
        evaluatePendingInstall(isScreenLocked: false)
    }

    private func evaluatePendingInstall(isScreenLocked: Bool) {
        guard pendingInstall != nil else { return }
        idleTimer?.invalidate()
        idleTimer = nil

        let busy = isPanelBusy()
        let otherWindows = hasOtherWindows()
        let idle = idleSeconds()
        switch UpdateInstallPolicy.evaluate(
            isPanelBusy: busy,
            hasOtherWindows: otherWindows,
            isScreenLocked: isScreenLocked,
            idleSeconds: idle,
            idleThreshold: idleThreshold
        ) {
        case .installNow:
            installPending(reason: isScreenLocked ? "screen-lock" : "idle-\(Int(idle))s")
        case .wait(let delay):
            DebugHooks.log("deferring update install for \(Int(delay))s (busy=\(busy), otherWindows=\(otherWindows), idle=\(Int(idle))s)")
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluatePendingInstall(isScreenLocked: false) }
            }
            // Generous tolerance lets macOS coalesce the single wakeup, and
            // .default mode avoids firing while a right-click menu is open.
            timer.tolerance = min(delay * 0.2, 30)
            RunLoop.main.add(timer, forMode: .default)
            idleTimer = timer
        }
    }

    private func installPending(reason: String) {
        guard let handler = pendingInstall else { return }
        pendingInstall = nil
        waiting = nil
        clearIdleSchedule()
        DebugHooks.log("installing staged update silently (\(reason))")
        handler()
    }

    private func installLockObservers() {
        guard lockObservers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            lockObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluatePendingInstall(isScreenLocked: true) }
            })
        }
        lockObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluatePendingInstall(isScreenLocked: true) }
        })
    }

    private func clearIdleSchedule() {
        idleTimer?.invalidate()
        idleTimer = nil
        for observer in lockObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        lockObservers.removeAll()
    }
}

extension Updates: SPUUpdaterDelegate {
    /// In debug builds, `DAILY_UPDATE_FEED_URL` points a test copy at another appcast.
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["DAILY_UPDATE_FEED_URL"]
        #else
        nil
        #endif
    }

    /// Take over installing silently-downloaded updates so we can swap and
    /// relaunch once the Mac is idle or locked instead of waiting weeks for a
    /// reboot. Sparkle still installs on normal quit as a fallback.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        stageForIdleInstall(version: item.displayVersionString, handler: immediateInstallHandler)
        return true
    }
}

extension Updates: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Never pop Sparkle's window from a scheduled check; the menu shows it instead.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { waiting = version }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { waiting = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            if pendingInstall == nil { waiting = nil }
        }
    }
}
