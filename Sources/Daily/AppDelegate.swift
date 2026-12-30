import AppKit
import DailyCore

/// Wires the app together and decides when to check the feed: at launch, when
/// the Mac wakes or is unlocked, and on an accuracy-first timer. Once today's
/// edition is fetched it checks every 30 minutes (empty 304 when unchanged);
/// while waiting for today from 8:45 AM local onward it checks every 5 minutes
/// (with an 8:50 AM catch-up) so India and East-of-India readers get today promptly.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: NotchModel!
    private var controller: NotchController!
    private var timer: Timer?
    private var scheduledRefresh: Task<Void, Never>?
    private var updates: Updates!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let preferences = Preferences()
        let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Daily", isDirectory: true)
        let client = FeedClient(url: preferences.feedURL, preferences: preferences, cacheDirectory: cache)

        model = NotchModel(preferences: preferences, client: client, bookmarkStore: BookmarkStore(directory: cache))
        model.startWhatsNewFromThisVersion(isInstalled: LoginItem.isInstalled)
        model.didRefresh = { [weak self] in self?.scheduleNextCheck() }
        updates = Updates(
            preferences: preferences,
            today: { [weak model] in model?.today ?? "" },
            isPanelBusy: { [weak model] in
                guard let model else { return false }
                return model.mode == .expanded || model.mode == .peek
            }
        )
        updates.showOffer = { [weak model] in model?.showUpdateSheet() ?? false }
        updates.closeOffer = { [weak model] in model?.closeUpdateSheet() }
        updates.collapsePanel = { [weak model] in model?.collapse() }
        model.updates = updates
        controller = NotchController(model: model)

        // A background app people forget they installed is the point: start it at
        // login from the first launch once installed. "Open at Login" in the
        // notch's menu turns it off. Dev builds run from build/ are left alone.
        if LoginItem.isInstalled, preferences.isFirstLaunch() { LoginItem.setEnabled(true) }
        model.refreshOpensAtLogin()

        if let cached = client.cached() { model.show(cached) }
        refresh(after: 0)

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            // Give the network a few seconds to come back after wake, but release
            // any already-cached edition whose 9:00 AM has passed straight away.
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.model.popIfDue()
                    self?.controller.proveHoverAgain()
                    self?.refresh(after: 5)
                }
            }
        }
        // A pop held back while a full-screen app was in front goes out on return.
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.popIfDue()
                self?.controller.spaceChanged()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.reposition() }
        }
        // Travelling across timezones or changing the system timezone immediately
        // re-evaluates the 9:00 AM local release gate and poll schedule.
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.popIfDue()
                self?.scheduleNextCheck()
            }
        }
    }

    /// Re-opening the app from Spotlight or Applications while it's already
    /// running opens the day's view — handy both for quick access and as an
    /// escape hatch to right-click "Move to Menu Bar" if another app covers the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.expand()
        return false
    }

    private func scheduleNextCheck() {
        timer?.invalidate()
        let now = model.now()
        let next = PopPolicy.nextPollTime(after: now, latestFetchedDay: model.latestFetchedDay, calendar: model.calendar())
        // Schedule by relative delay rather than absolute `next.date`: if a debug
        // clock override sits in the past (or the system clock steps forward),
        // `Timer(fire:)` would fire immediately in a tight loop.
        let delay = max(next.date.timeIntervalSince(now), 1)
        let timer = Timer.once(after: delay) { [weak self] in self?.refresh(after: 0) }
        timer.tolerance = next.isTight ? 30 : 5 * 60
        self.timer = timer
        DebugHooks.log("next poll in \(Int(delay / 60)) min (tight=\(next.isTight)) at \(next.date.formatted(.iso8601))")
    }

    private func refresh(after seconds: Double) {
        // Coalesce bursts (e.g. wake + screen wake + session active) into one check.
        scheduledRefresh?.cancel()
        scheduledRefresh = Task { [weak self, model] in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            self?.scheduledRefresh = nil
            await model?.refresh()
        }
    }
}
