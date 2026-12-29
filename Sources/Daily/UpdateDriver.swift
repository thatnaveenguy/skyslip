import Sparkle

/// What Sparkle shows during an update, sent to the right place: a version it
/// finds goes to `Updates`, which offers it in the panel, and so does the
/// progress of one installed from there. The rest (Checking…, "You're up to
/// date", errors) stays in Sparkle's own windows, which only follow something
/// a person asked for.
@MainActor
final class UpdateDriver: NSObject, SPUUserDriver {
    weak var updates: Updates?
    private let standard = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
    private var expectedLength: UInt64 = 0
    private var receivedLength: UInt64 = 0

    /// Whether the update under way was started from the panel.
    private var isInstalling: Bool { updates?.installStep != nil }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping @Sendable (SUUpdatePermissionResponse) -> Void) {
        standard.show(request, reply: reply)
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard !isInstalling else { return }
        standard.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping @Sendable (SPUUserUpdateChoice) -> Void) {
        guard let updates else { return reply(.dismiss) }
        if isInstalling { return reply(.install) }
        guard updates.found(item, isUserInitiated: state.userInitiated) else {
            // There's no day to show it over, so Sparkle's window does.
            return standard.showUpdateFound(with: item, state: state, reply: reply)
        }
        // Closes "Checking…". The check ends here, so later ones still run
        // while the offer waits, and a newer version can take its place.
        standard.dismissUpdateInstallation()
        reply(.dismiss)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        standard.showUpdateReleaseNotes(with: downloadData)
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
        standard.showUpdateReleaseNotesFailedToDownloadWithError(error)
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        updates?.notFound()
        standard.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        updates?.installFailed()
        standard.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expectedLength = 0
        receivedLength = 0
        guard isInstalling else { return standard.showDownloadInitiated(cancellation: cancellation) }
        updates?.installStep = .downloading(percent: 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        guard isInstalling else { return standard.showDownloadDidReceiveExpectedContentLength(expectedContentLength) }
        expectedLength = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard isInstalling else { return standard.showDownloadDidReceiveData(ofLength: length) }
        receivedLength += length
        guard expectedLength > 0 else { return }
        // Data comes in many small pieces: redraw once per percent, not for each.
        let step = Updates.InstallStep.downloading(percent: Int(min(receivedLength * 100 / expectedLength, 100)))
        if updates?.installStep != step { updates?.installStep = step }
    }

    func showDownloadDidStartExtractingUpdate() {
        guard isInstalling else { return standard.showDownloadDidStartExtractingUpdate() }
        updates?.installStep = .preparing
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        guard !isInstalling else { return }
        standard.showExtractionReceivedProgress(progress)
    }

    func showReady(toInstallAndRelaunch reply: @escaping @Sendable (SPUUserUpdateChoice) -> Void) {
        guard isInstalling else { return standard.showReady(toInstallAndRelaunch: reply) }
        updates?.installStep = .restarting
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        guard isInstalling else {
            return standard.showInstallingUpdate(withApplicationTerminated: applicationTerminated, retryTerminatingApplication: retryTerminatingApplication)
        }
        updates?.installStep = .restarting
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        standard.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
    }

    func showUpdateInFocus() {
        guard !isInstalling else { return }
        standard.showUpdateInFocus()
    }

    func dismissUpdateInstallation() {
        updates?.installEnded()
        standard.dismissUpdateInstallation()
    }
}
