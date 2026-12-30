import AppKit
import Combine
import DailyCore
import SwiftUI

/// A borderless panel that sits over the notch, above the menu bar. Nothing
/// private: it's an ordinary window placed where the notch is. It joins every
/// space but not full-screen ones, so it never covers a full-screen app.
class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        // The palette is sRGB. Left to the screen's own wide colour, macOS keeps
        // each line of text at 8 bytes a pixel instead of 4.
        colorSpace = .sRGB
    }

    // Becomes key when pulled down, for the arrow keys and Esc, without
    // activating the app or taking focus from what's in front.
    // Only while it's open: launched with a double-click or by an update, macOS
    // makes the app active and gives the keys to any window that takes them, and
    // the hidden panel would swallow what's typed in the app in front.
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
}

extension Timer {
    /// A one-shot timer on the main thread. In `.common` modes, so it still fires
    /// while a menu or a modal alert (Sparkle's "You're up to date!") is open.
    @MainActor static func once(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// A clear, click-through window over the notch's hover zone, which says when
/// the pointer comes in. macOS watches its edge, so a pointer moving anywhere
/// else never wakes the app. It draws nothing. Apart from the notch panel,
/// which is a few points smaller than the zone and changes size: a tracking
/// area there missed a pointer resting on the zone's outer points.
/// Like the panel, it has no title bar, so an update waiting to install doesn't
/// take it for an open window (`Updates`).
final class HoverTrigger: NotchPanel {
    var onEnter: (() -> Void)?

    override init() {
        super.init()
        // Above everything: macOS doesn't say the pointer came in while another
        // app's window is over this one. Clear and click-through, it's in nobody's way.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = false
        setAccessibilityElement(false)
        contentView?.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override var canBecomeKey: Bool { false }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
}

/// Clicks work on the first try, without first focusing the panel.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Set for the List: where the pointer is over this view, from its top-left
    /// (SwiftUI's coordinates), as it moves; nil once it leaves. Only while the
    /// pointer is on the view, so it costs nothing otherwise.
    var onPointer: ((CGPoint?) -> Void)? {
        didSet { updateTrackingAreas() }
    }
    private var pointerArea: NSTrackingArea?

    /// VoiceOver, or anything else that uses accessibility, looked at the views.
    /// SwiftUI builds them no accessibility tree until something does.
    var onAccessibilityRead: (() -> Void)?

    override func accessibilityChildren() -> [Any]? {
        onAccessibilityRead?()
        return super.accessibilityChildren()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        onAccessibilityRead?()
        return super.accessibilityHitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        pointerArea = nil
        guard onPointer != nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        reportPointer()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        reportPointer()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        reportPointer()
    }

    /// Where the pointer really is now, whatever event brought us here.
    func reportPointer() {
        guard let onPointer, let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point) else { return onPointer(nil) }
        onPointer(CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y))
    }
}

/// Keeps the panel on the notch at the right size for each mode, and turns
/// mouse and keyboard events into model actions.
@MainActor
final class NotchController {
    private let model: NotchModel
    private let panel = NotchPanel()
    private let hoverTrigger = HoverTrigger()
    private let statusItem: MenuBarStatusItem
    private var screen: NSScreen?
    private var outsideClickMonitors: [Any] = []
    /// Set for a few seconds after an ⌥-open (`keepKeysWhileOpening`).
    private var browserObserver: NSObjectProtocol?
    private var browserObserverTimer: Timer?
    private var keyLossObserver: NSObjectProtocol?
    private var mouseMoveMonitors: [Any] = []
    /// Hears modifier keys pressed in other apps, for ⌃ twice. Nil when it's off.
    private var controlMonitor: Any?
    private var controlTwice = ControlTwice()
    /// Runs for up to 0.6 s after ⌃ is tapped twice (`checkControlTaps`).
    private var controlCheck: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var scrollPager = ScrollPager()
    private var shrinkTimer: Timer?
    /// Counts shrink passes so a deferred post-commit frame shrink overtaken by
    /// a newer state change does nothing.
    private var shrinkGeneration = 0
    /// The wait before the pill shows for a pointer on the notch (`HoverDwell`).
    private var hoverDwell = HoverDwell()
    private var hoverTimer: Timer?
    /// Whether the pointer-move monitors stay on after it leaves the notch.
    private var hoverWatch = HoverWatch()
    /// Whether `HoverTrigger` can be relied on. Until it can, the monitors stay
    /// on while nothing is showing.
    private var hoverProof = HoverProof() {
        didSet {
            if debugHooks != nil, hoverProof.isProven != oldValue.isProven { DebugHooks.log("hover trigger \(hoverProof.isProven ? "proven" : "not proven")") }
        }
    }
    /// Where `HoverTrigger` is, nil in Menu Bar mode. Kept, as every move is
    /// checked against it, and working out `hoverZone` costs more than the rest.
    private var triggerFrame: NSRect?
    /// `HoverTrigger` wasn't on the last Space (a full-screen app's).
    private var triggerWasAway = false
    private var rebuildTimer: Timer?
    /// Nothing is left of the day as it was last open: the views were rebuilt
    /// with the panel closed since (`scheduleRebuild`).
    private var dayIsFresh = true
    /// Whether anything read the views through accessibility since they were last rebuilt.
    private var dayWasRead = false
    /// ⌘ held alone in List: the wait before its ⌘1–⌘9 badges show
    /// (`ListShortcut.revealDelay`). Nil the rest of the time.
    private var shortcutHintTimer: Timer?
    private var debugHooks: DebugHooks?
    /// While the panel waits for macOS to put a new menu bar icon in the menu
    /// bar (`waitForIcon`): the observer of the icon's window moving, and the
    /// timer that gives up on it. Nil the rest of the time, so idle costs nothing.
    private var iconWait: (observer: NSObjectProtocol, timer: Timer)?
    /// The icon didn't move into the menu bar in time: place the panel without it.
    private var gaveUpOnIcon = false
    /// True from the moment the open panel starts fading out for a placement
    /// change until it has faded in at its new place (`fadeOutForPlacement`).
    /// Meanwhile `apply` leaves the panel's alpha to the fade.
    private var placementFading = false
    /// While the pill shows where the app went, just after a move to the notch
    /// (`showArrival`). Nil the rest of the time.
    private var arrivalTimer: Timer?
    /// One of the app's menus is open. Its pointer-move monitors are taken
    /// down meanwhile: while a global mouse-moved monitor is installed, macOS
    /// starves the background mouse-moved events copied to a non-front app's
    /// menu, so the highlight freezes and skips items during a sweep.
    private var menuIsOpen = false
    /// When the panel last appeared, in uptime: when it was made, when it last
    /// went from showing nothing to a pill, a peek or the day, and when macOS
    /// last changed its mind about whether it's visible (`isSteadilyShown`).
    private var appearedAt = ProcessInfo.processInfo.systemUptime
    /// Counts the placement fades, so a fade's end that's been overtaken does nothing.
    private var placementFadeGeneration = 0

    init(model: NotchModel) {
        self.model = model
        self.statusItem = MenuBarStatusItem(model: model)
        let hosting = FirstMouseHostingView(rootView: NotchRootView(model: model))
        hosting.onAccessibilityRead = { [weak self] in self?.dayWasRead = true }
        hosting.sizingOptions = []
        panel.contentView = hosting
        hoverTrigger.onEnter = { [weak self] in self?.pointerReachedNotch() }
        model.canPop = { [weak panel] in panel?.isOnActiveSpace ?? false }
        // Menus post these on the main thread; a nil queue runs them there and
        // then, before the menu draws.
        for (name, began) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self, weak model] _ in
                MainActor.assumeIsolated {
                    model?.menuTracking(began: began)
                    guard let self else { return }
                    self.menuIsOpen = began
                    self.updateMonitors(for: self.model.state.phase)
                    // Catch up after the menu item's action (if any) runs, in case
                    // the pointer moved off the pill/peek or beside Cards while
                    // monitors were off.
                    if !began {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, !self.menuIsOpen, !self.placementFading else { return }
                            self.mouseMoved()
                        }
                    }
                }
            }
        }
        // No mouse-moved events come during a drag: the drag says where it is.
        model.dragOutMoved = { [weak self] point in self?.passClicksOutsideShape(at: point) }
        model.willOpenInBackground = { [weak self] url in self?.keepKeysWhileOpening(url) }
        model.willChangeMode = { [weak self] next in self?.growPanelBeforeModeChange(to: next) }
        model.hideBeforePlacementChange = { [weak self] change in
            guard let self else { return change() }
            self.fadeOutForPlacement(then: change)
        }
        model.isPointerOverPanel = { [weak self] in
            guard let self else { return false }
            // A few points of slack: the pointer can rest on the screen's very top edge.
            return self.shapeFrame(for: self.model.mode).insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
        }

        resolveScreen()
        let competing = screen.flatMap { Self.competingNotchOwner(on: $0, geometry: model.geometry) }
        model.resolveInitialPlacement(hasNotch: model.geometry.hasNotch, competingNotchOwner: competing)
        applyPlacement(model.placement)
        panel.orderFrontRegardless()

        model.$state
            .map(\.mode)
            .removeDuplicates()
            .sink { [weak self] mode in self?.apply(mode) }
            .store(in: &cancellables)
        model.$state
            .map(\.phase)
            .removeDuplicates()
            .sink { [weak self] phase in self?.updateMonitors(for: phase) }
            .store(in: &cancellables)
        // The menu bar icon shows only the unread count: the other changes to
        // the state (every card, day and mode) leave its title alone.
        model.$state
            .map { $0.isUnread ? $0.feed?.latest.count ?? 0 : 0 }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.statusItem.update() }
            .store(in: &cancellables)
        model.$placement
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] placement in
                self?.applyPlacement(placement)
                if placement == .notch { self?.showArrival() }
            }
            .store(in: &cancellables)
        // Open, the panel fits List and Cards both (`NotchLayout.panelSize`), and
        // is a little taller while the "Showing …" line is up. Switching between
        // List and Cards never resizes it. `@Published` sends in `willSet` (before
        // storing); resizing the panel synchronously inside `willSet` triggers
        // `NSHostingView` layout while the old value is still stored, which
        // consumes SwiftUI's pending redraw and leaves the change stuck until the
        // next one. `.receive(on: DispatchQueue.main)` runs after the new values are stored.
        Publishers.CombineLatest(model.$state, model.$waitingStatus.map { $0 != nil })
            .map { [unowned model] state, waiting -> CGSize? in
                guard state.mode == .expanded else { return nil }
                return NotchLayout.panelSize(for: .expanded, model: model, showsWaitingLine: state.dayIndex == 0 && waiting)
            }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in
                guard let self, size != nil, self.model.mode == .expanded else { return }
                self.fit(NotchLayout.panelSize(for: .expanded, model: self.model)) { [weak self] in self?.model.mode == .expanded }
                // On opening, and when the shape changes height under a resting
                // pointer: the new state is stored by now, as it isn't in `apply`.
                self.passClicksOutsideShape(at: NSEvent.mouseLocation)
            }
            .store(in: &cancellables)
        // The peek is as tall as its top story, which can change with the peek
        // still up: today's edition arrives over yesterday's, or List Text Size
        // changes. The mode stays `.peek`, so `apply` doesn't run, and a panel
        // left at the old height clipped a taller story, top and bottom.
        Publishers.CombineLatest(model.$state.map { $0.feed?.latest }.removeDuplicates(), model.$textSize.removeDuplicates())
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.model.mode == .peek else { return }
                self.fit(NotchLayout.panelSize(for: .peek, model: self.model)) { [weak self] in self?.model.mode == .peek }
            }
            .store(in: &cancellables)
        // In Cards, the open panel is wider than the shape: what's under the
        // pointer may have changed. And the window's shadow, which only Menu Bar
        // mode has, is worked out from what it draws only when the window resizes
        // or is told to: once the spring has settled, as it was when the panel resized then.
        model.$viewMode
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.passClicksOutsideShape(at: NSEvent.mouseLocation)
                guard self.panel.hasShadow else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    guard let self, self.panel.hasShadow else { return }
                    self.panel.invalidateShadow()
                }
            }
            .store(in: &cancellables)
        Publishers.CombineLatest(
            model.$state.map(\.dayIndex).removeDuplicates(),
            model.$viewMode.removeDuplicates()
        )
        .dropFirst()
        .sink { [weak self] _, _ in
            self?.scrollPager.reset()
        }
        .store(in: &cancellables)
        installLocalInputMonitor()
        model.$opensWithControl
            .removeDuplicates()
            .sink { [weak self] isOn in self?.listenForControl(isOn) }
            .store(in: &cancellables)
        // ⌘-Tab to another app takes ⌘'s release with it: the badges go when
        // the panel stops taking keys.
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: panel)
            .sink { [weak self] _ in self?.hideShortcutHints() }
            .store(in: &cancellables)
        debugHooks = DebugHooks.installIfEnabled(model: model, panel: panel) { [weak self] in
            guard let self else { return .zero }
            return self.shapeFrame(for: self.model.mode)
        }

        // An animation that starts while the panel isn't visible yet (just after
        // launch, or while macOS thinks it's covered) never gets a frame and stays
        // stuck on its first one, so a launch-time pop showed an empty notch.
        // On becoming visible, rebuild the views at their current state.
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: panel)
            .sink { [weak self] _ in
                guard let self else { return }
                self.appearedAt = ProcessInfo.processInfo.systemUptime
                guard self.panel.occlusionState.contains(.visible) else { return }
                DebugHooks.log("became visible in \(self.model.mode); rebuilding views")
                self.model.renderToken += 1
                // A pop held back because the panel wasn't visible yet goes out now.
                DispatchQueue.main.async { self.model.popIfDue() }
            }
            .store(in: &cancellables)
    }

    /// Drops a shrink still to come: its timer, and its frame change after a commit.
    private func cancelShrink() {
        shrinkTimer?.invalidate()
        shrinkTimer = nil
        shrinkGeneration += 1
    }

    /// Moves to the notched screen (or the primary one) and fits the current mode.
    func reposition() {
        cancelShrink()
        resolveScreen()
        guard screen != nil else { return }
        if model.placement == .menuBar && model.mode != .peek && model.mode != .expanded {
            setPanelFrame(frame(for: CGSize(width: 1, height: 1)), display: false)
        } else {
            setPanelFrame(frame(for: model.mode), display: true)
        }
        // To whole points outwards: a little early does no harm, as `mouseMoved` decides.
        triggerFrame = hoverZone?.integral
        if let triggerFrame {
            hoverTrigger.setFrame(triggerFrame, display: false)
            hoverTrigger.orderFrontRegardless()
        } else {
            hoverTrigger.orderOut(nil)
        }
        proveHoverAgain()
    }

    private func resolveScreen() {
        screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first ?? NSScreen.main
        if let screen {
            model.geometry = NotchGeometry.of(screen)
        }
    }

    private func applyPlacement(_ placement: Placement) {
        arrivalTimer?.invalidate()
        arrivalTimer = nil
        // A hover's pill is the notch's: kept, it would be up already on the way back.
        if placement == .menuBar, model.state.phase == .hoveredPill { model.leavePill() }
        stopWaitingForIcon()
        gaveUpOnIcon = false
        statusItem.setVisible(placement == .menuBar)
        reposition()
        apply(model.mode)
        updateMonitors(for: model.state.phase)
        model.renderToken += 1
        fadeInAfterPlacement()
    }

    /// Whether the panel shows something people are looking at: the peek or the day.
    private var panelIsOpen: Bool { model.mode == .peek || model.mode == .expanded }

    /// Moved to the notch, the app shows where it went: the pill grows out of
    /// the notch, and goes back as it does after a hover, once it's been seen
    /// and the pointer is off it.
    private func showArrival() {
        // Unread, the pill is up already, and stays.
        guard model.mode == .hidden else { return }
        // See-through for a moment, so nothing of a day that has just closed
        // shows beside the notch.
        panel.alphaValue = 0
        arrivalTimer = .once(after: 0.25) { [weak self] in
            guard let self else { return }
            self.arrivalTimer = nil
            self.panel.alphaValue = 1
            guard self.model.mode == .hidden, self.panel.isOnActiveSpace else { return }
            self.arrivalTimer = .once(after: 1.2) { [weak self] in
                guard let self else { return }
                self.arrivalTimer = nil
                self.mouseMoved()
            }
            self.model.hoverNotch()
        }
    }

    /// Moving between the notch and the menu bar with the panel open, the
    /// panel fades out where it is, in the look it has there. Under the menu bar
    /// icon it fades in again, as menu bar popovers appear. Going to the notch,
    /// the day closes, and the pill shows where it went (`showArrival`). Without
    /// the fade, the views restyled in place and then jumped. Closed, the change
    /// is immediate.
    private func fadeOutForPlacement(then change: @escaping @MainActor () -> Void) {
        guard panelIsOpen, panel.alphaValue > 0 || placementFading else { return change() }
        placementFading = true
        placementFadeGeneration += 1
        let generation = placementFadeGeneration
        DebugHooks.log("placement fade out from \(Int(panel.frame.minX)),\(Int(panel.frame.minY))")
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.reduceMotion ? 0.08 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = self.model.placement
                if before == .menuBar, self.model.requestedPlacement == .notch, self.panelIsOpen {
                    // Out of sight already: its closing animation would carry on at the notch.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { self.model.collapse() }
                }
                // Always made, even if the panel closed meanwhile.
                change()
                // Moved: `applyPlacement` shows the panel, once it's in its new place.
                guard self.model.placement == before else { return }
                if generation != self.placementFadeGeneration {
                    // Closed meanwhile (`endPlacementFade`): this fade ran to 0 over what `apply` set.
                    if !self.placementFading { self.panel.alphaValue = self.restingAlpha }
                } else {
                    // Asked back to where it was before the fade ended: nothing moves, so fade in here.
                    self.fadeInAfterPlacement()
                }
            }
        })
    }

    /// Ends a placement fade: fades the open panel in at its new place, or,
    /// if it closed meanwhile, gives it the alpha `apply` would have. While the
    /// panel waits for the menu bar icon, it does nothing: `waitForIcon` calls
    /// it again once the panel is placed.
    private func fadeInAfterPlacement() {
        guard placementFading, iconWait == nil else { return }
        placementFadeGeneration += 1
        let generation = placementFadeGeneration
        guard panelIsOpen else {
            placementFading = false
            panel.alphaValue = restingAlpha
            return
        }
        DebugHooks.log("placement fade in at \(Int(panel.frame.minX)),\(Int(panel.frame.minY)) \(Int(panel.frame.width))x\(Int(panel.frame.height))")
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.reduceMotion ? 0.1 : 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard generation == self.placementFadeGeneration else {
                    // Closed meanwhile: this fade ran to 1 over what `apply` set.
                    if !self.placementFading { self.panel.alphaValue = self.restingAlpha }
                    return
                }
                self.placementFading = false
                // The mode may have changed during the fade: end on the alpha it wants.
                self.panel.alphaValue = self.restingAlpha
                DebugHooks.log("placement fade done, alpha=\(self.panel.alphaValue)")
            }
        })
    }

    /// Whether the panel shows a pill, a peek or the day. In Menu Bar mode the
    /// closed panel is see-through, whatever the mode.
    private var isShown: Bool { model.mode != .hidden && panel.alphaValue > 0 }

    /// Whether the panel has been showing something, where people can see it,
    /// for as long as an animation takes. SwiftUI's animation clock can fail
    /// to run for a panel that has just appeared or just become visible
    /// (`scheduleRebuild`), and not otherwise.
    private var isSteadilyShown: Bool {
        isShown && panel.isOnActiveSpace && panel.occlusionState.contains(.visible)
            && ProcessInfo.processInfo.systemUptime - appearedAt > 0.5
    }

    /// The panel's alpha when no fade is running: in Menu Bar mode it's
    /// see-through unless open (`apply`); on the notch, always shown.
    private var restingAlpha: CGFloat { model.placement == .menuBar && !panelIsOpen ? 0 : 1 }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The panel's frame in `mode`.
    private func frame(for mode: NotchMode) -> NSRect {
        frame(for: NotchLayout.panelSize(for: mode, model: model))
    }

    /// Where the shape drawn in `mode` is on screen. The same as the panel,
    /// except open in Cards, where the panel is List-wide.
    /// In Menu Bar mode it goes by the span the panel was placed in, as the
    /// views do, rather than by where the icon is now: other apps' icons can
    /// move it while the panel is open.
    private func shapeFrame(for mode: NotchMode) -> NSRect {
        let size = NotchLayout.size(for: mode, model: model)
        guard model.placement == .menuBar, let span = model.menuBarSpan else { return frame(for: size) }
        return NSRect(x: span.minX(width: size.width), y: panel.frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Open in Cards, the panel is wider than the black shape: List's width,
    /// so switching between them doesn't resize it. Clicks and scrolls on
    /// either side of the shape go through to what's under it, as they would
    /// with no panel there, and the click closes the day as any click outside does.
    private func passClicksOutsideShape(at point: NSPoint) {
        guard model.mode == .expanded else { return }
        let outside = !shapeFrame(for: .expanded).contains(point)
        guard panel.ignoresMouseEvents != outside else { return }
        panel.ignoresMouseEvents = outside
        DebugHooks.log("clicks at \(Int(point.x)),\(Int(point.y)) \(outside ? "pass through, beside the shape" : "are the panel's")")
    }

    /// Where the panel goes in Menu Bar mode: the span along the menu bar
    /// (under the icon, or at the right without one) and the y of its top.
    private func menuBarPlace() -> (span: NotchLayout.MenuBarSpan, topY: CGFloat)? {
        if let anchor = statusItem.anchorRect() {
            let visible = anchor.screen.visibleFrame
            return (NotchLayout.MenuBarSpan(anchorMidX: anchor.rect.midX, minX: visible.minX, maxX: visible.maxX),
                    min(anchor.rect.minY, visible.maxY) - 6)
        }
        guard let screen else { return nil }
        return (NotchLayout.MenuBarSpan(anchorMidX: nil, minX: screen.visibleFrame.minX, maxX: screen.visibleFrame.maxX),
                screen.visibleFrame.maxY - 6)
    }

    /// Moves or resizes the panel. In Menu Bar mode, the views place the shape
    /// in it by the span it's placed in, so the model learns that here, as the
    /// panel moves, rather than whenever a frame is worked out.
    private func setPanelFrame(_ frame: NSRect, display: Bool) {
        if model.placement == .menuBar && waitForIcon() { return }
        let span = model.placement == .menuBar ? menuBarPlace()?.span : nil
        if model.menuBarSpan != span { model.menuBarSpan = span }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        panel.setFrame(frame, display: display)
        NSAnimationContext.endGrouping()
        CATransaction.commit()
    }

    /// Growing the panel before `model.state` changes ensures SwiftUI starts the
    /// `.panelOpen` spring inside the final window bounds instead of resizing the
    /// window mid-animation (which snapped the shape's centre to mid-screen).
    private func growPanelBeforeModeChange(to next: NotchState) {
        guard model.placement == .notch else { return }
        let target: CGSize
        switch next.mode {
        case .hidden, .pill:
            target = NotchLayout.size(for: next.mode, model: model)
        case .peek:
            target = CGSize(width: NotchLayout.peekWidth, height: model.peekHeight(for: next.feed?.latest))
        case .expanded:
            target = NotchLayout.panelSize(for: .expanded, model: model, showsWaitingLine: next.dayIndex == 0 && model.waitingStatus != nil)
        }
        let room = CGSize(width: max(target.width, panel.frame.width), height: max(target.height, panel.frame.height))
        guard room != panel.frame.size else { return }
        cancelShrink()
        DebugHooks.log("grow \(Int(room.width))x\(Int(room.height)) from \(Int(panel.frame.width))x\(Int(panel.frame.height)) before \(next.mode)")
        setPanelFrame(frame(for: room), display: true)
    }

    /// A new menu bar icon starts below the bottom of the screen, and macOS
    /// moves it into the menu bar about 0.1 s later. Placed under it before
    /// then, the panel went below the screen too ("Move to Menu Bar" with the
    /// day open). Returns true while the panel should stay where it is: it's
    /// placed when the icon's window moves, or after 1 s without the icon,
    /// at the right of the menu bar.
    private func waitForIcon() -> Bool {
        guard !gaveUpOnIcon, let window = statusItem.buttonWindow, !statusItem.isPlaced else { return false }
        guard iconWait == nil else { return true }
        DebugHooks.log("menu bar icon not placed yet at \(Int(window.frame.minX)),\(Int(window.frame.minY)); waiting for it to move")
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stopWaitingForIcon()
                self.reposition()
                self.fadeInAfterPlacement()
                DebugHooks.log("menu bar icon moved to \(Int(window.frame.minX)),\(Int(window.frame.minY)); panel=\(Int(self.panel.frame.minX)),\(Int(self.panel.frame.minY)) \(Int(self.panel.frame.width))x\(Int(self.panel.frame.height))")
            }
        }
        let timer = Timer.once(after: 1) { [weak self] in
            guard let self else { return }
            DebugHooks.log("menu bar icon still not placed after 1 s; placing without it")
            self.stopWaitingForIcon()
            self.gaveUpOnIcon = true
            self.reposition()
            self.fadeInAfterPlacement()
        }
        iconWait = (observer, timer)
        return true
    }

    private func stopWaitingForIcon() {
        guard let iconWait else { return }
        NotificationCenter.default.removeObserver(iconWait.observer)
        iconWait.timer.invalidate()
        self.iconWait = nil
    }

    private func frame(for size: CGSize) -> NSRect {
        if model.placement == .menuBar {
            guard let (span, topY) = menuBarPlace() else { return .zero }
            return NSRect(x: span.minX(width: size.width), y: topY - size.height, width: size.width, height: size.height)
        }
        guard let screen else { return .zero }
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// One-shot check at launch for whether another app already has a notch-sized
    /// window sitting over the physical notch. Uses `CGWindowListCopyWindowInfo`,
    /// which needs no Screen Recording or Accessibility permission.
    private static func competingNotchOwner(on screen: NSScreen, geometry: NotchGeometry) -> String? {
        guard geometry.hasNotch else { return nil }
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let screenNotch = NotchConflict.ScreenNotch(
            screenX: screen.frame.minX,
            screenY: primaryHeight - screen.frame.maxY,
            screenWidth: screen.frame.width,
            notchWidth: geometry.notchWidth,
            notchHeight: geometry.notchHeight
        )
        let windows: [NotchConflict.Window] = list.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let owner = entry[kCGWindowOwnerName as String] as? String,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return NotchConflict.Window(
                ownerPID: pid,
                ownerName: owner,
                layer: layer,
                x: rect.origin.x,
                y: rect.origin.y,
                width: rect.width,
                height: rect.height
            )
        }
        return NotchConflict.competingOwner(
            in: windows,
            notch: screenNotch,
            ignoringPID: ProcessInfo.processInfo.processIdentifier
        )
    }

    private func apply(_ mode: NotchMode) {
        DebugHooks.log("apply \(mode) placement=\(model.placement.rawValue) visible=\(panel.occlusionState.contains(.visible))")
        // Asked before anything below changes the panel.
        let wasSteadilyShown = isSteadilyShown
        HoverHints.shared.close()
        if !isShown && mode != .hidden { appearedAt = ProcessInfo.processInfo.systemUptime }
        panel.takesKeys = mode == .expanded
        cancelShrink()
        rebuildTimer?.invalidate()
        rebuildTimer = nil
        if mode != .expanded {
            scrollPager.reset()
        }

        if model.placement == .menuBar {
            let showPanel = mode == .peek || mode == .expanded
            panel.ignoresMouseEvents = !showPanel
            panel.hasShadow = showPanel
            if !showPanel {
                // Keep the panel ordered in (transparent and click-through) so
                // `panel.isOnActiveSpace` still suppresses peeks in full-screen apps.
                endPlacementFade()
                panel.alphaValue = 0
                setPanelFrame(frame(for: CGSize(width: 1, height: 1)), display: false)
                if panel.isKeyWindow { panel.resignKey() }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.mode == mode, self.model.placement == .menuBar else { return }
                self.fit(NotchLayout.panelSize(for: mode, model: self.model)) { [weak self] in
                    self?.model.mode == mode && self?.model.placement == .menuBar
                }
                if !self.placementFading { self.panel.alphaValue = 1 }
                self.panel.orderFrontRegardless()
                if mode == .expanded { self.panel.makeKey() }
            }
            scheduleRebuild(for: mode, wasSteadilyShown: wasSteadilyShown)
            return
        }

        panel.hasShadow = false
        // `model.mode` is still the old mode here: `@Published` sends in `willSet`.
        if mode != .peek && mode != .expanded { endPlacementFade() }
        if !placementFading { panel.alphaValue = 1 }
        // Open, the size subscription fits the panel. For other modes, defer `fit`
        // out of `@Published`'s `willSet` so the new `state` (and `feed` on first
        // launch peek) is stored before `panel.setFrame` triggers `NSHostingView` layout.
        // `.common` RunLoop modes ensure the fit still runs if a modal alert
        // (e.g. Sparkle's "You're up to date!") starts immediately after collapsing.
        if mode != .expanded {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.model.mode == mode else { return }
                    self.fit(NotchLayout.panelSize(for: mode, model: self.model)) { [weak self] in self?.model.mode == mode }
                }
            }
        }
        // Safeguard: SwiftUI's animation clock doesn't always run for this panel
        // (just after it appears, or right after it becomes visible), and a stalled
        // animation stays on its first frame. Once the animation should be done,
        // rebuild the views at the final state, unless the day opened and got there.
        scheduleRebuild(for: mode, wasSteadilyShown: wasSteadilyShown)
        // Hidden, it's only the notch: let clicks fall through to the menu bar.
        panel.ignoresMouseEvents = mode == .hidden
        if mode == .expanded {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    /// Closing mid-fade: the fade's end does nothing, and `apply` sets the alpha.
    /// A fade-out still to finish leaves the placement change to its end.
    private func endPlacementFade() {
        guard placementFading else { return }
        DebugHooks.log("placement fade ended: closed mid-fade")
        placementFading = false
        placementFadeGeneration += 1
    }

    /// Runs in `.common` RunLoop modes so collapsing still finishes cleanly even
    /// while a modal alert (`NSAlert.runModal`, e.g. Sparkle's "You're up to date!")
    /// holds the run loop in `.modalPanel` mode.
    ///
    /// Not after pulling the day down from a pill or a peek that was steadily
    /// on screen (`wasSteadilyShown`), if the panel stays so: the clock was
    /// running, and the rebuild would lay the whole day out a second time,
    /// half a second into the open. Every other change still rebuilds: closing
    /// too, as an alert can stop its animation part-way.
    ///
    /// Pulled out of the notch any sooner, the day's animation is watched
    /// (`MotionWatch`), and the views are rebuilt unless it finished. Not when
    /// the views may still hold something of the last time the day was open,
    /// such as how far the List was scrolled, which the rebuild clears:
    /// reopened before they were rebuilt closed, and always in Menu Bar mode,
    /// which keeps them as they were while closed. Nor when VoiceOver or the like
    /// has read them: read as the List opens, they can go on listing no stories.
    private func scheduleRebuild(for mode: NotchMode, wasSteadilyShown: Bool) {
        // `model.mode` is still the old mode when it's the mode that changed (see `apply`).
        let watches = mode == .expanded && model.mode != mode && model.placement == .notch && dayIsFresh && !dayWasRead && !wasSteadilyShown
        if mode == .expanded { dayIsFresh = false }
        model.watchesOpening = watches
        // Watched, the first look is early, so stalled views are still rebuilt after 0.5 s.
        checkMotion(for: mode, after: watches ? 0.5 - MotionWatch.interval : 0.5, wasSteadilyShown: wasSteadilyShown, watch: watches ? MotionWatch() : nil)
    }

    /// Rebuilds the views after `delay`, unless they're known to have got there.
    private func checkMotion(for mode: NotchMode, after delay: TimeInterval, wasSteadilyShown: Bool, watch: MotionWatch?) {
        let appearedAt = appearedAt
        rebuildTimer = .once(after: delay) { [weak self] in
            guard let self, self.model.mode == mode else { return }
            self.rebuildTimer = nil
            if mode == .expanded, wasSteadilyShown, self.appearedAt == appearedAt,
               self.panel.isOnActiveSpace, self.panel.occlusionState.contains(.visible) {
                DebugHooks.log("no safeguard rebuild: the panel was on screen throughout")
                return
            }
            if watch != nil, self.dayWasRead {
                return self.checkMotion(for: mode, after: MotionWatch.interval, wasSteadilyShown: wasSteadilyShown, watch: nil)
            }
            if var watch, self.panel.isOnActiveSpace, self.panel.occlusionState.contains(.visible) {
                switch watch.look(at: self.model.shownOpenings, target: self.model.watchedOpenings) {
                case .arrived:
                    DebugHooks.log("no safeguard rebuild: the animation finished")
                    return
                case .unsure:
                    return self.checkMotion(for: mode, after: MotionWatch.interval, wasSteadilyShown: wasSteadilyShown, watch: watch)
                case .stalled:
                    DebugHooks.log("safeguard rebuild: the animation stalled")
                }
            }
            if mode == .hidden, self.model.placement == .notch {
                self.model.isHiddenSettled = true
            }
            if mode != .expanded { self.dayIsFresh = true }
            self.dayWasRead = false
            self.model.renderToken += 1
        }
    }

    /// Fits the panel to `target` without clipping the shape as it animates: first
    /// the panel takes room for both the old and new shape (wider from the peek to
    /// Cards, for instance, before it narrows), and once the animation is done it
    /// fits the new shape, if `stillCurrent` holds.
    private func fit(_ target: CGSize, stillCurrent: @escaping () -> Bool) {
        cancelShrink()
        let generation = shrinkGeneration
        let room = CGSize(width: max(target.width, panel.frame.width), height: max(target.height, panel.frame.height))
        DebugHooks.log("fit \(Int(target.width))x\(Int(target.height)) from \(Int(panel.frame.width))x\(Int(panel.frame.height))")
        if room != panel.frame.size {
            setPanelFrame(frame(for: room), display: true)
        }
        if room != target {
            // Wait past `.panelClose` (critically damped 0.28 s spring settles
            // below 0.1 pt by 0.5 s) so the window never resizes mid-spring.
            shrinkTimer = .once(after: 0.5) { [weak self] in
                guard let self, generation == self.shrinkGeneration, stillCurrent() else { return }
                self.shrinkTimer = nil
                if self.model.placement == .notch && self.model.mode == .hidden {
                    // Clear the hidden notch fill behind the physical notch
                    // and let SwiftUI commit that transparent frame before
                    // shrinking the window, so shrinking from expanded back
                    // to hidden can never stretch or flash black pixels.
                    self.rebuildTimer?.invalidate()
                    self.rebuildTimer = nil
                    self.dayIsFresh = true
                    self.dayWasRead = false
                    self.model.isHiddenSettled = true
                    self.model.renderToken += 1
                    self.afterNextCommit { [weak self] in
                        guard let self, generation == self.shrinkGeneration, stillCurrent(),
                              self.model.mode == .hidden, self.model.isHiddenSettled else { return }
                        self.setPanelFrame(self.frame(for: self.model.mode), display: true)
                        DebugHooks.log("fitted \(Int(self.panel.frame.width))x\(Int(self.panel.frame.height))")
                    }
                } else {
                    self.setPanelFrame(self.frame(for: self.model.mode), display: true)
                    DebugHooks.log("fitted \(Int(self.panel.frame.width))x\(Int(self.panel.frame.height))")
                }
            }
        }
    }

    /// Runs `work` on the next main run-loop turn after SwiftUI finishes
    /// committing the current turn's view updates (using `.commonModes` so
    /// collapsing still finishes cleanly while a modal alert is open).
    private func afterNextCommit(_ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { work() }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Some browsers (Brave, for one) come to the front for a link even when
    /// asked to open it in the background, and take the keyboard with them:
    /// the next ⌥Space or Esc would go to the browser. If the browser comes
    /// forward for this post, the panel takes the keys back, once. It listens
    /// for a few seconds after an ⌥-open, and not at all otherwise.
    private func keepKeysWhileOpening(_ url: URL) {
        stopKeepingKeys()
        guard let browser = NSWorkspace.shared.urlForApplication(toOpen: url)?.standardizedFileURL else { return }
        browserObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleURL?.standardizedFileURL == browser else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                // Usually the panel is still key here and loses the keys a moment
                // later, and `makeKey()` on a key window does nothing: wait for that.
                if self.debugHooks != nil { DebugHooks.log("browser came forward, key=\(self.panel.isKeyWindow)") }
                guard self.panel.isKeyWindow else { return self.takeKeysBack() }
                guard self.keyLossObserver == nil else { return }
                self.keyLossObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResignKeyNotification, object: self.panel, queue: .main
                ) { [weak self] _ in
                    // The next turn, once AppKit is done giving the keys up.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeKeysBack() } }
                }
            }
        }
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopKeepingKeys() }
        }
        RunLoop.main.add(timer, forMode: .common)
        browserObserverTimer = timer
    }

    private func takeKeysBack() {
        // Already taken back, too late, or the panel closed meanwhile.
        guard browserObserver != nil else { return }
        stopKeepingKeys()
        // A click in the browser has closed the panel by now.
        guard model.mode == .expanded else { return }
        panel.makeKey()
        // ⌘ may still be held for the next ⌥⌘1–⌥⌘9: its badges went with the keys.
        updateShortcutHints(NSEvent.modifierFlags)
        if debugHooks != nil { DebugHooks.log("panel takes the keys back, key=\(panel.isKeyWindow)") }
    }

    private func stopKeepingKeys() {
        if let keyLossObserver { NotificationCenter.default.removeObserver(keyLossObserver) }
        keyLossObserver = nil
        browserObserverTimer?.invalidate()
        browserObserverTimer = nil
        if let browserObserver { NSWorkspace.shared.notificationCenter.removeObserver(browserObserver) }
        browserObserver = nil
    }

    private func installLocalInputMonitor() {
        // Return nil for consumed events so they don't reach the panel and make
        // macOS beep. Returning a Sendable Bool from `assumeIsolated` avoids
        // passing non-Sendable `NSEvent` out of the MainActor closure.
        // A local monitor hears only events sent to this app's own windows, so
        // `.flagsChanged` costs nothing while someone types elsewhere: it fires
        // only for modifier keys pressed while the pulled-down panel takes keys.
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel], handler: { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                if event.type == .flagsChanged { self.modifierChanged(event) }
                return self.consume(event)
            }
            return consumed ? nil : event
        })
    }

    /// ⌃ twice, in other apps. macOS hands over changes to the modifier keys
    /// without a permission (never other keys), so this wakes the app briefly
    /// for each ⌘, ⇧, ⌥ and ⌃ pressed anywhere. Switched off, nothing listens.
    private func listenForControl(_ isOn: Bool) {
        controlCheck?.invalidate()
        controlTwice = ControlTwice()
        if let controlMonitor { NSEvent.removeMonitor(controlMonitor) }
        controlMonitor = isOn ? NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.modifierChanged(event) }
        } : nil
    }

    private func modifierChanged(_ event: NSEvent) {
        guard model.opensWithControl else { return }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        let isControl = event.keyCode == 59 || event.keyCode == 62 // left, right
        guard let before = controlTwice.modifierChanged(
            isControl: isControl,
            held: flags.isEmpty ? .none : flags == .control ? .controlOnly : .others,
            at: event.timestamp,
            inputs: { Self.count(of: Self.inputs) }
        ) else { return }
        checkControlTaps(since: before)
    }

    /// Two taps, or ⌃C twice? The count of key presses and clicks tells, but
    /// macOS brings its counts up to date only every half second. They all move
    /// together, and the taps themselves change the modifiers' one: once that
    /// moves, the others are up to date too. A key pressed in the half second
    /// before the taps can count against them, and then nothing opens.
    private func checkControlTaps(since before: UInt32) {
        controlCheck?.invalidate()
        let modifiers = Self.count(of: [.flagsChanged])
        let giveUp = ProcessInfo.processInfo.systemUptime + 0.6
        controlCheck = .scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard Self.count(of: [.flagsChanged]) != modifiers || ProcessInfo.processInfo.systemUptime > giveUp else { return }
                timer.invalidate()
                self?.controlTapped(alone: Self.count(of: Self.inputs) == before)
            }
        }
    }

    private func controlTapped(alone: Bool) {
        // Not on a Space the panel isn't on: opening it unseen would mark the day
        // read. Nor in the middle of a menu, drag or fade.
        guard alone, panel.isOnActiveSpace, !menuIsOpen, !model.isDraggingOut, !placementFading else {
            return DebugHooks.log("control twice, ignored: \(alone ? "not now" : "with another key or a click")")
        }
        DebugHooks.log("control twice")
        if model.mode == .expanded { model.collapse() } else { model.expand() }
    }

    private static let inputs: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]

    /// How many of these events there have been, by macOS's count. It says that
    /// something was pressed, not what, and needs no permission.
    private static func count(of types: [CGEventType]) -> UInt32 {
        types.reduce(0) { $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1) }
    }

    /// Keeps global event monitors installed only for the phases that use them:
    /// no click monitor while collapsed, and no mouse-move monitors while empty,
    /// showing an unread pill, or peeking before timer expiry. Hidden, they're
    /// on only while the pointer is at the notch, once `HoverTrigger` has shown
    /// it works on this Mac (`HoverProof`): a global mouse-moved monitor
    /// wakes the app for every move anywhere on the Mac, and nearly all of that
    /// is macOS handing the event over, whatever the handler does. `HoverTrigger`
    /// starts them (`pointerReachedNotch`). (Expanded, they let clicks beside
    /// the Cards go through: `passClicksOutsideShape`.)
    /// Takes `phase` directly because `@Published` sends in `willSet`, before
    /// `model.state` has been updated.
    private func updateMonitors(for phase: NotchState.Phase) {
        // A click anywhere else puts the pulled-down day away — including clicks
        // on our own secondary windows (Sparkle updates, About), while ignoring
        // clicks on the panel itself, pop-up menus, and the menu bar status item.
        // Not the peek: for someone mid-task that would be their very next click,
        // and they'd never see it. The peek goes on its own after a few seconds,
        // or by its buttons.
        if phase == .expanded {
            if outsideClickMonitors.isEmpty {
                if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.model.mode == .expanded else { return }
                        DebugHooks.log("click in another app collapses")
                        self.model.collapse()
                    }
                }) { outsideClickMonitors.append(monitor) }
                if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
                    MainActor.assumeIsolated {
                        guard let self, self.model.mode == .expanded,
                              let window = event.window,
                              window !== self.panel,
                              window !== self.statusItem.buttonWindow,
                              window.level.rawValue < NSWindow.Level.popUpMenu.rawValue
                        else { return }
                        DebugHooks.log("click on our \(type(of: window)) collapses")
                        self.model.collapse()
                    }
                    return event
                }) { outsideClickMonitors.append(monitor) }
            }
        } else if !outsideClickMonitors.isEmpty {
            for monitor in outsideClickMonitors { NSEvent.removeMonitor(monitor) }
            outsideClickMonitors.removeAll()
        }

        // Hovering the notch shows the pill, moving off a read pill hides it, and
        // moving off an expired pointer-held peek collapses it. In Menu Bar mode
        // there is no notch hover trigger, so idle uses zero mouse-move monitors.
        let needsPointer: Bool
        if model.placement == .menuBar {
            needsPointer = phase == .peeking(awaitingPointerLeave: true) || phase == .expanded
        } else {
            switch phase {
            case .hidden:
                // Already there (just closed, say), it won't come in again:
                // listen for its next move. Already on, `mouseMoved` stops them.
                needsPointer = !hoverProof.isProven || isNearNotch(NSEvent.mouseLocation) || !mouseMoveMonitors.isEmpty
            case .hoveredPill, .peeking(awaitingPointerLeave: true), .expanded:
                needsPointer = true
            case .unreadPill:
                // A new edition: have the trigger prove itself again, so one that
                // stopped working is noticed within a day.
                hoverProof = HoverProof()
                needsPointer = false
            case .empty, .peeking(awaitingPointerLeave: false):
                needsPointer = false
            }
        }
        if needsPointer && !menuIsOpen { startPointerMonitors() } else { stopPointerMonitors() }
    }

    private func startPointerMonitors() {
        guard mouseMoveMonitors.isEmpty else { return }
        hoverWatch = HoverWatch()
        if debugHooks != nil { DebugHooks.log("pointer monitors on") }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { mouseMoveMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        }) { mouseMoveMonitors.append(monitor) }
    }

    private func stopPointerMonitors() {
        guard !mouseMoveMonitors.isEmpty else { return }
        if debugHooks != nil { DebugHooks.log("pointer monitors off") }
        for monitor in mouseMoveMonitors { NSEvent.removeMonitor(monitor) }
        mouseMoveMonitors.removeAll()
        cancelHoverTimer()
    }

    /// `HoverTrigger` has moved, or the Mac woke: what it did before says
    /// nothing about now, so listen for every move until it proves itself again.
    func proveHoverAgain() {
        hoverProof = HoverProof()
        updateMonitors(for: model.state.phase)
    }

    /// Back from a Space without `HoverTrigger` (a full-screen app's), it proves
    /// itself again. On any other, it may not have heard the pointer come in
    /// meanwhile: if it's on the notch, listen for its next move.
    func spaceChanged() {
        let isAway = !hoverTrigger.isOnActiveSpace
        defer { triggerWasAway = isAway }
        if triggerWasAway && !isAway { proveHoverAgain() } else { updateMonitors(for: model.state.phase) }
    }

    /// The pointer came into the hover zone with nothing showing. This only
    /// starts the monitors: from here on `mouseMoved` goes by where the pointer
    /// really is, and stops them once it's gone (`HoverWatch`). With them already on, the
    /// pointer was there before, and its next move counts, not this.
    private func pointerReachedNotch() {
        hoverProof.triggerReported()
        guard model.state.phase == .hidden, model.placement == .notch, !menuIsOpen, mouseMoveMonitors.isEmpty else { return }
        startPointerMonitors()
        // Dragging something across isn't hovering, as no mouse-moved events come then.
        if NSEvent.pressedMouseButtons == 0 { mouseMoved() }
    }

    /// Shows the pill once the pointer has rested on the notch for a moment
    /// (`HoverDwell`), and hides it once the pointer is clearly off the pill.
    /// Both follow where the pointer really is, so a pointer resting on the notch
    /// keeps the pill steady, and one passing over it shows nothing. The pill is
    /// wider than the notch and has a margin, so a pointer near an edge doesn't
    /// flicker it.
    private func mouseMoved() {
        let point = NSEvent.mouseLocation
        if model.mode != .hidden { cancelHoverTimer() }
        checkTrigger(at: point)
        let staysOn = hoverWatch.staysOn(atNotch: model.mode != .hidden || isNearNotch(point))
        guard staysOn || !hoverProof.isProven else { return stopPointerMonitors() }
        switch model.mode {
        case .hidden:
            // Not in a full-screen app's Space, where the panel isn't shown:
            // reaching for the menu bar there would open a pill nobody can see.
            guard isOnNotch(point), panel.isOnActiveSpace else { return cancelHoverTimer() }
            guard hoverTimer == nil else { return }
            let wait = hoverDwell.wait(at: ProcessInfo.processInfo.systemUptime)
            guard wait > 0 else { return model.hoverNotch() }
            // Still on the notch when the wait is up, wherever the last move
            // event left it: then the pill shows.
            hoverTimer = .once(after: wait) { [weak self] in
                guard let self else { return }
                self.hoverTimer = nil
                guard self.model.mode == .hidden, self.model.placement == .notch, self.isOnNotch(NSEvent.mouseLocation),
                      self.panel.isOnActiveSpace else { return }
                self.model.hoverNotch()
            }
        case .pill:
            guard model.placement == .notch, arrivalTimer == nil else { return }
            if !frame(for: .pill).insetBy(dx: -8, dy: -8).contains(point) {
                if model.state.phase == .hoveredPill { hoverDwell.pointerLeft(at: ProcessInfo.processInfo.systemUptime) }
                model.leavePill()
            }
        case .peek:
            if !frame(for: .peek).insetBy(dx: -4, dy: -4).contains(point) { model.leavePeek() }
        case .expanded:
            passClicksOutsideShape(at: point)
        }
    }

    /// Checks `HoverTrigger` against where the pointer really is. Right on its
    /// edge, macOS may round either way, so that says nothing.
    private func checkTrigger(at point: NSPoint) {
        guard let triggerFrame else { return }
        if !triggerFrame.insetBy(dx: -1, dy: -1).contains(point) {
            hoverProof.pointerMoved(inside: false)
        } else if triggerFrame.insetBy(dx: 1, dy: 1).contains(point) {
            hoverProof.pointerMoved(inside: true)
        }
    }

    /// The notch, or where the pill shows on a Mac without one, with a few
    /// points to spare. Nil in Menu Bar mode, where there's nothing to hover.
    private var hoverZone: NSRect? {
        guard let screen, model.placement == .notch else { return nil }
        let geometry = model.geometry
        let width = geometry.hasNotch ? geometry.notchWidth : NotchLayout.size(for: .pill, model: model).width
        let zone = NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - geometry.notchHeight, width: width, height: geometry.notchHeight)
        return zone.insetBy(dx: -4, dy: -2)
    }

    private func isOnNotch(_ point: NSPoint) -> Bool { hoverZone?.contains(point) ?? false }

    /// On the notch, or so close that `HoverTrigger` may already have said the
    /// pointer came in.
    private func isNearNotch(_ point: NSPoint) -> Bool { triggerFrame?.insetBy(dx: -1, dy: -1).contains(point) ?? false }

    private func cancelHoverTimer() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    /// The pulled-down day's keys and swipes, noted where each is handled below.
    /// ↑ and ↓ move the same way round in Cards and List, unless the arrows are
    /// switched from the menu (`CardArrowKeys`).
    /// Other keys do nothing, quietly: outside the search nothing in the panel
    /// takes typing, so passing them on would only make macOS beep. Other ⌘
    /// shortcuts still go through. While a card's sheet is open, scrolling stays
    /// in it, and the arrow keys still move on, closing it.
    /// Returns true if the event was consumed and should not be forwarded to the panel.
    private func consume(_ event: NSEvent) -> Bool {
        guard model.mode == .expanded, event.window === panel || event.window == nil else { return false }
        // While a story is being dragged out, keys and swipes belong to the drag
        // (Esc cancels it): they don't page, change days or close the panel.
        guard !model.isDraggingOut else { hideShortcutHints(); return false }
        if event.type == .flagsChanged {
            updateShortcutHints(event.modifierFlags)
            return false
        }
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            // ⌘1–⌘9, or ⌥⌘1–⌥⌘9 to keep the panel open
            let listNumber = modifiers == .command || modifiers == [.command, .option]
                ? ListShortcut.number(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) : nil
            // Any key, ⌘C or ⌘+ among them, puts the badges away, except
            // ⌥⌘1–⌥⌘9: they stay for the next post while the keys are held.
            if listNumber == nil || modifiers == .command { hideShortcutHints() }
            // ⌘F: the search field, from List or Cards, over a sheet too
            if modifiers == .command,
               event.charactersIgnoringModifiers?.lowercased() == "f" || event.keyCode == 3 {
                model.startSearch()
                return true
            }
            if model.isSearching, !model.isCovered, model.viewMode == .list,
               let consumed = consumeWhileSearching(event) {
                return consumed
            }
            if event.modifierFlags.contains(.command) {
                let commandAlone = modifiers == .command
                // ⌘C: the List item under the pointer, or the card in front
                let isC = event.charactersIgnoringModifiers?.lowercased() == "c" || event.keyCode == 8
                if isC, commandAlone, model.copyForKeyboard() { return true }
                // ⌘D: bookmarks it, or removes its bookmark. Held, it does it once.
                if commandAlone, KeyLetter.letter(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) == "d",
                   event.isARepeat || model.bookmarkForKeyboard() { return true }
                // ⌘1–⌘9: open that item in List, once however long it's held
                if let listNumber {
                    if event.isARepeat { return true }
                    if model.openListItem(number: listNumber, keepingPanel: !commandAlone) { return true }
                }
                guard model.viewMode == .list,
                      let step = TextSize.shortcutStep(characters: event.charactersIgnoringModifiers) else { return false }
                // At the biggest or smallest size, it stays there and says so.
                model.stepTextSize(step)
                return true
            }
            // ⌃ and ⌥ keys do nothing, but for ⌥Space, below
            let isSpace = event.keyCode == 49
            if !modifiers.isDisjoint(with: [.control, .option]), !(isSpace && modifiers.isOptionAlone) { return true }
            // /: the search, as ⌘F, over a sheet too
            if ShortcutList.isSlash(event.characters) {
                if !event.isARepeat { model.startSearch() }
                return true
            }
            // ?: every shortcut, over the day (in place of What's New), and away again
            if ShortcutList.isQuestionMark(event.characters) {
                guard !event.isARepeat else { return true }
                if model.showsShortcutsSheet { model.closeShortcutsSheet() } else { model.showShortcutsSheet() }
                return true
            }
            // What's new and the shortcuts sit over the day: Esc closes them, and
            // the keys that would move the day or card under them wait until they're gone.
            if model.isCovered {
                if event.keyCode == 53 { model.escapeCover() }
                return true
            }
            switch KeyLetter.letter(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) {
            case "t":
                model.showToday()
                return true
            case "b":
                model.showBookmarks()
                return true
            case "v":
                // Held, it switches once.
                if !event.isARepeat { model.switchToOtherView() }
                return true
            default: break
            }
            // Space, in Cards: the card in front. Held, it opens it once.
            if isSpace {
                if !event.isARepeat { model.openCardForKeyboard(keepingPanel: modifiers.isOptionAlone) }
                return true
            }
            // Held down, a key's repeats change the card or day without animating:
            // each would start another fade, and half-faded cards would pile up
            // under the one being shown. The first press still slides.
            var transaction = Transaction()
            transaction.disablesAnimations = event.isARepeat
            withTransaction(transaction) {
                switch event.keyCode {
                case 53: // Esc: a card's sheet first, then the day
                    if model.isSheetOpen { model.closeSheet() } else { model.collapse() }
                case 123: model.showOlderDay() // ←
                case 124: model.showNewerDay() // →
                case 126: moveCardOrList(model.cardArrowKeys.move(for: .up), isARepeat: event.isARepeat) // ↑
                case 125: moveCardOrList(model.cardArrowKeys.move(for: .down), isARepeat: event.isARepeat) // ↓
                default: break
                }
            }
            return true
        }
        guard event.type == .scrollWheel else { return false }
        let phase = Self.scrollPhase(of: event)
        let time = ProcessInfo.processInfo.systemUptime
        if model.isCovered {
            // What's New's notes scroll; nothing pages or changes the day under it.
            scrollPager.reset()
            return false
        }
        guard model.viewMode == .cards else {
            // List scrolls itself up and down; a sideways swipe changes the
            // day, except over search results, which are from every day.
            if !model.isSearching, case .day(let day) = scrollPager.handle(phase: phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, time: time) {
                moveDay(day)
            }
            return false
        }
        if model.isSheetOpen {
            // The sheet keeps its scrolling to itself, like CSS
            // `overscroll-behavior: contain`: reaching its end never pages the
            // card away from under the reader. × or Esc closes it first.
            scrollPager.reset()
            return false
        }
        switch scrollPager.handle(phase: phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, time: time) {
        case .card(let move): moveCard(move)
        case .day(let day): moveDay(day)
        case nil: break
        }
        return true
    }

    /// A key while the search field is open. Typing goes to the field: letters
    /// (T, B, V, ? and / too), ← and →, Delete, ⌥ and ⌃ keys, and ⌘A, ⌘X, ⌘V, ⌘Z and ⌘C with
    /// text selected in it, which with no Edit menu in the menu bar would
    /// otherwise do nothing. The day's keys work on the results: Esc closes the
    /// search, or with nothing searched for, the day (`NotchModel.escapeSearch`), Return opens the result at the
    /// top, ↑ and ↓ step through them. Nil for keys that carry on as in List
    /// (↑, ↓, ⌘C, ⌘D, ⌘1–⌘9, ⌘+ and ⌘−). While an input method is composing
    /// (Japanese, Chinese…), every key is its own.
    private func consumeWhileSearching(_ event: NSEvent) -> Bool? {
        let editor = model.searchField?.currentEditor() as? NSTextView
        if editor?.hasMarkedText() == true { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags.contains(.command) {
            guard let editor, flags.isDisjoint(with: [.option, .control]) else { return nil }
            switch KeyLetter.letter(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) {
            case "a": editor.selectAll(nil)
            case "x": editor.cut(nil)
            case "v": editor.pasteAsPlainText(nil)
            case "z": if flags.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
            case "c" where editor.selectedRange().length > 0: editor.copy(nil)
            default: return nil
            }
            return true
        }
        switch event.keyCode {
        case 53: // Esc
            model.escapeSearch()
            return true
        case 36, 76: // Return, Enter
            if !event.isARepeat { model.openSearchResultForKeyboard(keepingPanel: flags.isOptionAlone) }
            return true
        case 125, 126: // ↓, ↑
            return flags.isEmpty ? nil : false
        case 48: // Tab: nowhere else to go
            return true
        case _ where event.isARepeat && model.searchQuery.isEmpty && ShortcutList.isSlash(event.characters):
            // Still held from opening the search: it isn't typing yet
            return true
        default:
            // Typing, with the caret back in the field if a click took it away
            if editor == nil, let field = model.searchField, let window = field.window {
                window.makeFirstResponder(field)
                if let editor = field.currentEditor() {
                    editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
                }
            }
            return false
        }
    }

    /// ⌘ pressed or released, or another modifier with it. Held alone in List
    /// for `ListShortcut.revealDelay`, ⌘ (or ⌥⌘) shows the ⌘1–⌘9 badges; anything
    /// else hides them. The wait keeps them from flashing for ⌘C and ⌘+.
    private func updateShortcutHints(_ flags: NSEvent.ModifierFlags) {
        let held = flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard held == .command || held == [.command, .option], model.viewMode == .list, !model.isCovered else { return hideShortcutHints() }
        guard shortcutHintTimer == nil, !model.shortcutHints.shown else { return }
        shortcutHintTimer = .once(after: ListShortcut.revealDelay) { [weak self] in
            guard let self else { return }
            self.shortcutHintTimer = nil
            // Still held, as the keyboard has it now (debug hooks post a ⌘
            // no keyboard is holding).
            guard self.debugHooks != nil || NSEvent.modifierFlags.contains(.command) else { return }
            self.model.showShortcutHints(true)
        }
    }

    private func hideShortcutHints() {
        shortcutHintTimer?.invalidate()
        shortcutHintTimer = nil
        model.showShortcutHints(false)
    }

    /// A sideways swipe is ← or →. Past the oldest or newest day here it stops.
    private func moveDay(_ day: ScrollPager.DayMove) {
        DebugHooks.log("swipe day \(day)")
        switch day {
        case .newer:
            model.showNewerDay()
        case .older:
            model.showOlderDay()
        }
    }

    /// ↑ or ↓: a card in Cards, an item in List, the same way in both.
    private func moveCardOrList(_ move: ScrollPager.Move, isARepeat: Bool) {
        switch model.viewMode {
        case .cards: moveCard(move)
        case .list: model.stepList(move, animated: !isARepeat)
        }
    }

    private func moveCard(_ move: ScrollPager.Move) {
        switch move {
        case .next: model.nextCard()
        case .previous: model.previousCard()
        }
    }

    /// Where a scroll event sits in its swipe. A mouse wheel's events have no phase.
    private static func scrollPhase(of event: NSEvent) -> ScrollPager.Phase {
        if !event.momentumPhase.isEmpty { return .momentum }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { return .began }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { return .ended }
        if event.phase.isEmpty { return .wheel }
        return .changed
    }
}

/// How big the notch grows in each mode.
enum NotchLayout {
    static let wing: CGFloat = 84

    static let peekWidth: CGFloat = 560

    /// List: room for a day's paragraphs.
    static let listSize = CGSize(width: 680, height: 646)
    static let menuBarListSize = CGSize(width: 680, height: 624)

    /// Cards: the panel hugs the poster, with the day nav's inset either side and
    /// below it. From top to bottom: the notch (or popover top inset), the day nav,
    /// the "Showing …" line while today's edition waits, the poster, and the key hints.
    enum Cards {
        static let inset: CGFloat = 24
        static let navTop: CGFloat = 6
        static let navHeight: CGFloat = 30
        static let navBottom: CGFloat = 10
        static let spacing: CGFloat = 10
        static let waitingLineHeight: CGFloat = 16
        static let keyHintHeight: CGFloat = 18
    }

    static func expandedSize(viewMode: ViewMode, topInset: CGFloat, placement: Placement, showsWaitingLine: Bool) -> CGSize {
        switch viewMode {
        case .list:
            return placement == .menuBar ? menuBarListSize : listSize
        case .cards:
            let waiting = showsWaitingLine ? Cards.waitingLineHeight + Cards.spacing : 0
            let height = topInset + Cards.navTop + Cards.navHeight + Cards.navBottom
                + waiting + Poster.size.height + Cards.spacing + Cards.keyHintHeight + Cards.inset
            return CGSize(width: Poster.size.width + 2 * Cards.inset, height: height)
        }
    }

    /// The panel's size in `mode`: the shape's (`size(for:model:)`), except
    /// open, where it fits List and Cards both. Switching between them then
    /// only changes the shape drawn in it. Resizing a window as it's seen,
    /// macOS can show it moved a frame before its content is redrawn to match:
    /// the panel jumped sideways (it grows from the middle, to stay under the notch).
    /// `showsWaitingLine` is for a value being published, which the model doesn't hold yet.
    @MainActor
    static func panelSize(for mode: NotchMode, model: NotchModel, showsWaitingLine: Bool? = nil) -> CGSize {
        guard mode == .expanded else { return size(for: mode, model: model) }
        let waiting = showsWaitingLine ?? model.showsWaitingLine
        let list = size(for: .expanded, model: model, viewMode: .list, showsWaitingLine: waiting)
        let cards = size(for: .expanded, model: model, viewMode: .cards, showsWaitingLine: waiting)
        return CGSize(width: max(list.width, cards.width), height: max(list.height, cards.height))
    }

    /// Where along the menu bar a panel goes in Menu Bar mode: centred under
    /// the icon, or at the right without one, and 12 points in from either
    /// edge of the screen.
    struct MenuBarSpan: Equatable {
        static let margin: CGFloat = 12
        var anchorMidX: CGFloat?
        var minX: CGFloat
        var maxX: CGFloat

        func minX(width: CGFloat) -> CGFloat {
            guard let anchorMidX else { return maxX - width - Self.margin }
            return min(max(anchorMidX - width / 2, minX + Self.margin), maxX - width - Self.margin)
        }

        func maxX(width: CGFloat) -> CGFloat { minX(width: width) + width }
    }

    @MainActor
    static func size(for mode: NotchMode, model: NotchModel) -> CGSize {
        size(for: mode, model: model, viewMode: model.viewMode, showsWaitingLine: model.showsWaitingLine)
    }

    @MainActor
    static func size(for mode: NotchMode, model: NotchModel, viewMode: ViewMode, showsWaitingLine: Bool) -> CGSize {
        let geometry = model.geometry
        switch mode {
        case .hidden, .pill:
            // Hidden keeps the pill's frame, transparent and click-through. A panel
            // that fits entirely behind the notch counts as occluded, and macOS
            // stops drawing it, so the next pop would show stale content.
            return CGSize(width: geometry.hasNotch ? geometry.notchWidth + 2 * wing : 248, height: geometry.notchHeight)
        case .peek:
            // As tall as the top story needs, up to 4 lines (a longer one ends in "…").
            return CGSize(width: peekWidth, height: model.peekHeight)
        case .expanded:
            return expandedSize(viewMode: viewMode, topInset: model.topInset, placement: model.placement, showsWaitingLine: showsWaitingLine)
        }
    }

    static func cornerRadius(for mode: NotchMode, placement: Placement) -> CGFloat {
        if placement == .menuBar {
            return mode == .peek ? 18 : 20
        }
        switch mode {
        case .hidden, .pill: return 12
        case .peek: return 24
        case .expanded: return 28
        }
    }
}
