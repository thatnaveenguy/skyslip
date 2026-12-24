import AppKit
import DailyCore

/// The right-click menu's "About" and "Report a bug…".
enum AboutAndFeedback {
    /// The standard About window: icon, name, version, and links to the product
    /// page and the repo. The app has no Dock icon, so it has to bring
    /// itself forward or the window opens behind whatever has focus. That's the
    /// one place it takes focus, and only because the person asked for it.
    @MainActor
    static func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits()])
    }

    /// Opens the repo's bug form with version, macOS, chip and notch filled in.
    /// Nothing leaves the Mac until the person submits it on GitHub.
    @MainActor
    static func reportBug(hasNotch: Bool) {
        if let url = bugReportURL(hasNotch: hasNotch), url.isSafeHTTPS { NSWorkspace.shared.open(url) }
    }

    static func bugReportURL(hasNotch: Bool) -> URL? {
        guard let repository = Product.repository else { return nil }
        let report = BugReport(
            appVersion: Product.version,
            macOS: BugReport.currentMacOS,
            chip: BugReport.currentChip,
            hasNotch: hasNotch
        )
        return report.url(repository: repository)
    }

    private static func credits() -> NSAttributedString {
        let links: [(String, URL?)] = [
            ("Product page", Product.productPage),
            ("GitHub", Product.repository),
        ]
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString()
        for (index, (title, url)) in links.enumerated() {
            guard let url else { continue }
            if index > 0, text.length > 0 { text.append(NSAttributedString(string: "  ·  ", attributes: base)) }
            var attributes = base
            attributes[.link] = url
            text.append(NSAttributedString(string: title, attributes: attributes))
        }
        return text
    }
}
