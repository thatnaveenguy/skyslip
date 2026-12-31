import AppKit
import Combine
import DailyCore
import Sparkle

/// Updates, through Sparkle. Once a day, or as soon as the feed names a newer
/// version (`feedAnnounced`), it fetches `appcast.xml` from the latest GitHub
/// Release (about 1 KB). Every download's EdDSA signature is checked against
/// `SUPublicEDKey`. Settings are in Support/Info.plist.
///
/// A newer version is offered: an Update button in the open panel, whose sheet
/// has what's new and Install, Later and Skip. Nothing downloads until someone
/// installs it. With Automatic Updates on, it downloads in the background
/// instead, and installs silently once the panel is collapsed and the Mac is
/// idle or locked (or when the app quits, whichever comes first).
///
/// Either way it never opens a window on its own, and the menu's "Check for
/// Updates" becomes "Update to X" while one is waiting.
@MainActor
final class Updates: NSObject, ObservableObject {
    /// How far along an update installed from the panel is.
    enum InstallStep: Equatable {
        case starting, downloading(percent: Int), preparing, restarting
    }

    /// The version to offer, if a check found one.
    @Published private(set) var offer: UpdateOffer? {
        didSet { if offer == nil, oldValue != nil { closeOffer() } }
    }
    /// A version already downloaded, waiting to swap in.
    @Published private var staged: UpdateOffer?
    /// Set while an update installed from the panel is under way.
    @Published var installStep: InstallStep?
    static let automaticTitle = "Automatic Updates"
    /// "Automatic Updates" in the menu.
    @Published private(set) var isAutomatic = false
    /// The sheet's "Turn on Automatic Updates", which counts once they choose.
    @Published var wantsAutomatic = false

    /// The version waiting to be installed, for the menu's "Update to X".
    var waiting: String? { staged?.version ?? offer?.version }

    /// Opens the offer's sheet in the panel. False when there's no day to show it over.
    var showOffer: () -> Bool = { false }
    /// Closes that sheet, once there's nothing left on offer.
    var closeOffer: () -> Void = {}
    /// Puts the panel away before one of Sparkle's windows opens under it.
    var collapsePanel: () -> Void = {}

    /// Showing an offer no check found (`pretend`, in debug builds).
    fileprivate var isPretending = false
    private var updater: SPUUpdater?
    private let driver = UpdateDriver()
    private let preferences: Preferences
    private let today: @MainActor () -> String
    private var whenReadyToInstall: AnyCancellable?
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
        preferences: Preferences,
        today: @escaping @MainActor () -> String,
        isPanelBusy: @escaping @MainActor () -> Bool = { false },
        // About's and Sparkle's windows have title bars. The panel doesn't, nor
        // does the menu bar icon, which has a window of its own in NSApp.windows.
        hasOtherWindows: @escaping @MainActor () -> Bool = { NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) } },
        idleSeconds: @escaping @MainActor () -> TimeInterval = { NotchModel.idleSeconds() }
    ) {
        self.preferences = preferences
        self.today = today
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
        driver.updates = self
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        keepAutomaticForPeopleWhoHadIt(updater)
        do {
            try updater.start()
        } catch {
            NSLog("couldn't start the updater: \(error)")
            return
        }
        self.updater = updater
        isAutomatic = updater.automaticallyDownloadsUpdates
    }

    var isRunning: Bool { updater != nil || isPretending }

    /// Updates used to install silently for everyone. Whoever had the app then
    /// keeps that, and only new installs are asked. Sparkle's setting is written
    /// either way, so this decides once.
    private func keepAutomaticForPeopleWhoHadIt(_ updater: SPUUpdater) {
        guard UserDefaults.standard.object(forKey: "SUAutomaticallyUpdate") == nil else { return }
        updater.automaticallyDownloadsUpdates = preferences.hasLaunchedBefore
    }

    // MARK: Choosing

    /// Whether the panel shows its Update button. Read as the panel opens, so
    /// a "Later" from yesterday is over without a timer.
    var showsButton: Bool {
        guard let offer, !isAutomatic else { return false }
        return installStep != nil || preferences.updateLater?.hides(offer.version, on: today()) != true
    }

    /// A check found `item`. False when a person asked for the check and the
    /// panel can't show the answer.
    func found(_ item: SUAppcastItem, isUserInitiated: Bool) -> Bool {
        let found = UpdateOffer(item)
        guard isUserInitiated else {
            offer = preferences.skippedUpdate == found.version ? nil : found
            DebugHooks.log("update \(found.version) \(offer == nil ? "skipped" : "offered")")
            return true
        }
        offer = found
        guard showOffer() else {
            offer = nil
            return false
        }
        // They asked for it, so an earlier Skip or Later is over.
        preferences.skippedUpdate = nil
        preferences.updateLater = nil
        return true
    }

    /// Install Update: downloads it, checks its signature, swaps it in and relaunches.
    func install() {
        guard installStep == nil else { return }
        DebugHooks.log("install \(offer?.version ?? "") chosen")
        if wantsAutomatic { setAutomatic(true, fetches: false) }
        if pendingInstall != nil {
            installPending(reason: "chosen")
            return
        }
        guard let updater else { return }
        installStep = .starting
        // A check may be under way: Sparkle takes one at a time.
        whenReadyToInstall = updater.publisher(for: \.canCheckForUpdates)
            .first { $0 }
            .sink { _ in MainActor.assumeIsolated { updater.checkForUpdates() } }
    }

    /// Later, × and Esc: the button is back tomorrow. The menu still says
    /// "Update to X".
    func later() {
        guard let offer, installStep == nil else { return }
        if wantsAutomatic { return setAutomatic(true) }
        objectWillChange.send()
        preferences.updateLater = UpdateLater(version: offer.version, day: today())
        DebugHooks.log("update \(offer.version) later")
    }

    /// Skip This Version: quiet until the next one, unless they check themselves.
    func skip() {
        guard let offer, installStep == nil else { return }
        preferences.skippedUpdate = offer.version
        self.offer = nil
        DebugHooks.log("update \(offer.version) skipped")
    }

    /// Automatic Updates, from the menu or the sheet. Turned on with a version
    /// on offer, it goes and gets it, unless that's about to be installed anyway.
    func setAutomatic(_ on: Bool, fetches: Bool = true) {
        wantsAutomatic = false
        guard on != isAutomatic else { return }
        isAutomatic = on
        updater?.automaticallyDownloadsUpdates = on
        DebugHooks.log("automatic updates \(on ? "on" : "off")")
        if let staged {
            // Already downloaded: wait for a quiet moment, or for them to choose.
            // Off, it still goes in when the app quits, as Sparkle has it ready.
            offer = on ? nil : staged
            if on { scheduleInstall() } else { clearIdleSchedule() }
            return
        }
        guard on else { return }
        preferences.skippedUpdate = nil
        guard fetches else { return }
        offer = nil
        if let updater, !updater.sessionInProgress { updater.checkForUpdatesInBackground() }
    }

    // MARK: From UpdateDriver

    /// There's nothing newer, so whatever was on offer has gone.
    func notFound() {
        offer = nil
        installFailed()
    }

    func installFailed() {
        installEnded()
        collapsePanel()
    }

    func installEnded() {
        whenReadyToInstall = nil
        if installStep != nil { installStep = nil }
    }

    func checkForUpdates() {
        // If an update is already downloaded and staged for idle/quit install,
        // Sparkle's update cycle is paused waiting on us — apply it straight away.
        if pendingInstall != nil {
            installPending(reason: "manual")
            return
        }
        updater?.checkForUpdates()
    }

    /// The feed was read, and names `version` as the latest release. A newer one
    /// starts the same quiet check the daily timer does, which then counts a day
    /// from it. One already under way or downloaded is left alone, and the next
    /// read of the feed asks again.
    func feedAnnounced(_ version: String?) {
        guard let updater, updater.automaticallyChecksForUpdates,
              waiting != version, pendingInstall == nil, !updater.sessionInProgress,
              let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              UpdateAnnouncement.shouldCheck(announced: version, running: running, lastChecked: lastAnnounced)
        else { return }
        lastAnnounced = version
        DebugHooks.log("the feed announced \(version ?? "")")
        updater.checkForUpdatesInBackground()
    }

    // MARK: Silent idle relaunch

    private func stageForIdleInstall(_ update: UpdateOffer, handler: @escaping () -> Void) {
        pendingInstall = handler
        staged = update
        if installStep != nil {
            installPending(reason: "chosen")
        } else if isAutomatic {
            offer = nil
            scheduleInstall()
        } else {
            // Turned off while it downloaded.
            offer = update
        }
    }

    private func scheduleInstall() {
        DebugHooks.log("update \(staged?.version ?? "") staged; waiting for idle (\(Int(idleThreshold))s) or screen lock")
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
        staged = nil
        clearIdleSchedule()
        DebugHooks.log("installing staged update (\(reason))")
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
        stageForIdleInstall(UpdateOffer(item), handler: immediateInstallHandler)
        return true
    }
}

private extension UpdateOffer {
    /// `whatsNew` is `description` with each line's icon (scripts/appcast.sh).
    init(_ item: SUAppcastItem) {
        self.init(version: item.displayVersionString, markdown: item.propertiesDictionary["whatsNew"] as? String ?? item.itemDescription, installed: Product.version)
    }
}

#if DEBUG
extension Updates {
    /// Puts `offer` in the panel without a check. Outside Applications there's
    /// no updater behind it, so its Install does nothing: for snapshots, and
    /// for trying the button without touching the real app.
    func pretend(_ offer: UpdateOffer?, step: InstallStep? = nil) {
        isPretending = offer != nil
        self.offer = offer
        installStep = step
    }
}
#endif
