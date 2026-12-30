import AppKit
import DailyCore

/// The menu bar status item shown in Menu Bar mode (when another app occupies
/// the notch or the user chooses "Move to Menu Bar").
///
/// Renders a colourless template 4-square glyph matching the app icon's motif,
/// plus the unread story count beside it while today's edition is unread.
/// Left-click toggles the expanded popover; right-click opens the standard menu.
@MainActor
final class MenuBarStatusItem: NSObject {
    private let model: NotchModel
    private var statusItem: NSStatusItem?

    /// Template image of four rounded squares: adapts automatically to light and dark menu bars.
    private static let glyphImage: NSImage = {
        let size = NSSize(width: 22, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let square: CGFloat = 4
            let gap: CGFloat = 2
            let totalWidth = 4 * square + 3 * gap
            let startX = (rect.width - totalWidth) / 2
            let y = (rect.height - square) / 2
            for index in 0..<4 {
                let frame = NSRect(x: startX + CGFloat(index) * (square + gap), y: y, width: square, height: square)
                NSBezierPath(roundedRect: frame, xRadius: 1.1, yRadius: 1.1).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    init(model: NotchModel) {
        self.model = model
    }

    func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                if let button = item.button {
                    button.image = Self.glyphImage
                    button.target = self
                    button.action = #selector(buttonClicked(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                }
                statusItem = item
            }
            update()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func update() {
        guard let button = statusItem?.button else { return }
        if model.isUnread, let day = model.feed?.latest, day.count > 0 {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            button.attributedTitle = NSAttributedString(
                string: " \(day.count)",
                attributes: [.font: font]
            )
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel("\(Product.name), \(day.count) unread stories")
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(Product.name)
        }
    }

    /// The status item button's window, while the icon is shown.
    var buttonWindow: NSWindow? { statusItem?.button?.window }

    /// Whether macOS has put the icon in the menu bar yet. A new status item's
    /// window starts at the bottom of the screen, and macOS moves it into
    /// the menu bar about 0.1 s later (`NSWindow.didMoveNotification`).
    var isPlaced: Bool { anchorRect() != nil }

    /// Screen rectangle of the status item button and its display, for anchoring
    /// the popover. Nil until the icon is in the menu bar (`isPlaced`).
    func anchorRect() -> (rect: NSRect, screen: NSScreen)? {
        guard let button = statusItem?.button,
              let window = button.window,
              let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        // Merely on screen isn't enough: a new icon starts at the bottom left
        // corner, overlapping the edge, and can pass the menu bar's left end,
        // which is the Apple menu's.
        guard rect.intersects(screen.frame),
              rect.midY > screen.frame.midY,
              rect.minX > screen.frame.minX
        else { return nil }
        return (rect, screen)
    }

    @objc private func buttonClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            openContextMenu(from: sender)
            return
        }
        if model.mode == .expanded {
            model.collapse()
        } else {
            model.expand()
        }
    }

    private func openContextMenu(from button: NSStatusBarButton) {
        guard let statusItem else { return }
        let menu = buildMenu()
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let login = makeItem("Open at Login", action: #selector(toggleLoginItem))
        login.state = model.opensAtLogin ? .on : .off
        menu.addItem(login)
        let arrows = makeItem(CardArrowKeys.menuTitle, action: #selector(swapCardArrows))
        arrows.state = model.cardArrowKeys == .upForNext ? .on : .off
        menu.addItem(arrows)
        menu.addItem(makeItem(model.movePlacementTitle, action: #selector(togglePlacement)))
        let textSize = NSMenuItem(title: TextSize.menuTitle, action: nil, keyEquivalent: "")
        let sizes = NSMenu(title: TextSize.menuTitle)
        for size in TextSize.menuOrder {
            let item = makeItem(size.title, action: #selector(pickTextSize(_:)))
            item.representedObject = size.rawValue
            item.state = model.textSize == size ? .on : .off
            sizes.addItem(item)
        }
        textSize.submenu = sizes
        menu.addItem(textSize)

        menu.addItem(.separator())
        let updates = model.updates.flatMap { $0.isRunning ? $0 : nil }
        if let updates {
            let title = updates.waiting.map { "Update to \($0)" } ?? "Check for Updates"
            menu.addItem(makeItem(title, action: #selector(checkForUpdates)))
            let automatic = makeItem(Updates.automaticTitle, action: #selector(toggleAutomaticUpdates))
            automatic.state = updates.isAutomatic ? .on : .off
            menu.addItem(automatic)
        }
        let hasNotes = model.whatsNewSheet != nil
        if hasNotes {
            menu.addItem(makeItem("What’s New in \(Product.name)", action: #selector(showWhatsNew)))
        }
        if updates != nil || hasNotes { menu.addItem(.separator()) }

        menu.addItem(makeItem("About \(Product.name)", action: #selector(showAbout)))
        if model.feed != nil {
            menu.addItem(makeItem("Keyboard Shortcuts", action: #selector(showShortcuts)))
        }
        if Product.repository != nil {
            menu.addItem(makeItem("Report a Bug", action: #selector(reportBug)))
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("Quit \(Product.name)", action: #selector(quitApp)))
        return menu
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleLoginItem() { model.setOpensAtLogin(!model.opensAtLogin) }
    @objc private func togglePlacement() { model.setPlacement(model.placement == .menuBar ? .notch : .menuBar) }
    @objc private func swapCardArrows() { model.cardArrowKeys = model.cardArrowKeys.swapped }
    @objc private func pickTextSize(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let size = TextSize(rawValue: raw) { model.textSize = size }
    }
    @objc private func showAbout() { model.showAbout() }
    @objc private func showShortcuts() { model.showShortcutsSheet() }
    @objc private func showWhatsNew() { model.showWhatsNew() }
    @objc private func checkForUpdates() { model.checkForUpdates() }
    @objc private func toggleAutomaticUpdates() {
        guard let updates = model.updates else { return }
        updates.setAutomatic(!updates.isAutomatic)
    }
    @objc private func reportBug() { model.reportBug() }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
