import AppKit
import SwiftUI

extension View {
    /// Says what a button does while the pointer is on it. The system's own hints
    /// (`.help`) take over a second to show, every time, with no supported way to
    /// change that. VoiceOver reads it too, as it does `.help`.
    func hoverHint(_ text: String) -> some View {
        modifier(HoverHint(text: text))
    }
}

private struct HoverHint: ViewModifier {
    let text: String
    @State private var size = Size()

    /// A class, so measuring the view doesn't redraw it.
    private final class Size { var value = CGSize.zero }

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { size.value = proxy.size }
                        .onChange(of: proxy.size) { _, new in size.value = new }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): HoverHints.shared.pointerMoved(to: point, in: size.value, text: text)
                case .ended: HoverHints.shared.pointerLeft()
                }
            }
            .accessibilityHint(text)
    }
}

/// The one hint on screen. The first waits a moment, so a pointer passing by
/// doesn't set it off, then grows a little out of its button; while it's up, or
/// just after, the next button's hint shows at once and without moving. A click,
/// a key or a scroll puts it away until the pointer has left the button.
///
/// It has a window of its own, so the panel's edge doesn't cut it off. That and
/// the event monitors are only there while the pointer is on a button with a hint.
@MainActor
final class HoverHints {
    static let shared = HoverHints()

    private static let wait = 0.4
    /// How long after a hint closes the next one still shows at once.
    private static let warm = 0.3
    private static let fadeIn = 0.125
    private static let fadeOut = 0.1
    private static let gap: CGFloat = 5
    /// The hint's width, past which it wraps.
    private static let maxWidth: CGFloat = 300

    private struct Target {
        var text: String
        /// The button, on screen.
        var frame: CGRect
    }

    private var target: Target?
    /// The button whose hint was put away, until the pointer leaves it.
    private var dismissed: CGRect?
    private var isOpen = false
    private var closedAt = -Double.infinity
    /// The first hint's wait, and taking the window away once one has faded out.
    private var waiting: Timer?
    private var hiding: Timer?
    private var monitors: [Any] = []
    private let look = HintLook()
    private lazy var window = makeWindow()

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// `point` is in the button's own coordinates, down from its top left. With
    /// the pointer's place on screen it gives the button's, whatever the button is in.
    func pointerMoved(to point: CGPoint, in size: CGSize, text: String) {
        let mouse = NSEvent.mouseLocation
        if let dismissed, dismissed.contains(mouse) { return }
        dismissed = nil
        let frame = CGRect(x: mouse.x - point.x, y: mouse.y + point.y - size.height, width: size.width, height: size.height)
        if let target, abs(target.frame.midX - frame.midX) < 6, abs(target.frame.midY - frame.midY) < 6 {
            self.target = Target(text: text, frame: frame)
            // The same button, saying something else
            if isOpen, target.text != text { open(animated: false) }
            return
        }
        target = Target(text: text, frame: frame)
        watchEvents()
        waiting?.invalidate()
        if isOpen || now - closedAt < Self.warm {
            open(animated: false)
        } else {
            waiting = .once(after: Self.wait) { [weak self] in self?.open(animated: true) }
        }
    }

    /// A rebuilt view says the pointer left with it still there, so go by where it is.
    func pointerLeft() {
        guard let target, !target.frame.contains(NSEvent.mouseLocation) else { return }
        close()
    }

    /// The panel changed, or the pointer left the button.
    func close() {
        waiting?.invalidate()
        target = nil
        if dismissed == nil { stopWatchingEvents() }
        guard isOpen else { return }
        isOpen = false
        closedAt = now
        withAnimation(.easeOut(duration: Self.fadeOut)) { look.isShown = false }
        hiding = .once(after: Self.fadeOut + 0.05) { [weak self] in
            guard let self, !self.isOpen else { return }
            self.window.orderOut(nil)
        }
    }

    private func dismiss() {
        guard let target else { return }
        dismissed = target.frame
        close()
        closedAt = -.infinity
    }

    private func open(animated: Bool) {
        guard let target else { return }
        waiting?.invalidate()
        hiding?.invalidate()
        let screen = NSScreen.screens.first { $0.frame.intersects(target.frame) } ?? NSScreen.main
        guard let screen, let content = window.contentView else { return }
        look.text = target.text
        look.width = HintLook.width(of: target.text, upTo: Self.maxWidth)
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        // Over the button, clear of the pointer; under one at the top of the
        // screen, where the notch or the menu bar is.
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        let isAbove = target.frame.maxY + Self.gap + size.height <= top
        look.anchor = isAbove ? .bottom : .top
        let x = min(max(target.frame.midX - size.width / 2, screen.frame.minX + 4), screen.frame.maxX - size.width - 4)
        let y = isAbove ? target.frame.maxY + Self.gap : target.frame.minY - Self.gap - size.height
        window.setFrame(CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size), display: true)
        isOpen = true
        window.orderFrontRegardless()
        DebugHooks.log("hint \"\(target.text)\" animated=\(animated) frame=\(window.frame)")
        guard animated else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { look.isShown = true }
            return
        }
        // On the next turn, so it's drawn small and clear first
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen else { return }
            withAnimation(.easeOut(duration: Self.fadeIn)) { self.look.isShown = true }
        }
    }

    private func watchEvents() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        let inside = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event.type) }
            return event
        }
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event.type) }
        }
        monitors = [inside, outside].compactMap { $0 }
    }

    private func stopWatchingEvents() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func saw(_ type: NSEvent.EventType) {
        guard type == .mouseMoved else { return dismiss() }
        let mouse = NSEvent.mouseLocation
        if let dismissed, !dismissed.contains(mouse) { self.dismissed = nil }
        if let target, !target.frame.insetBy(dx: -1, dy: -1).contains(mouse) { return close() }
        if target == nil, dismissed == nil { stopWatchingEvents() }
    }

    private func makeWindow() -> NSWindow {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Over the panel, on whichever Space it's on, and never in the way of a click
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.contentView = NSHostingView(rootView: HintLabel(look: look))
        return window
    }
}

@MainActor
private final class HintLook: ObservableObject {
    static let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)

    @Published var text = ""
    /// Set for a hint too long for one line.
    @Published var width: CGFloat?
    @Published var anchor = UnitPoint.bottom
    @Published var isShown = false

    static func width(of text: String, upTo limit: CGFloat) -> CGFloat? {
        (text as NSString).size(withAttributes: [.font: font]).width > limit ? limit : nil
    }
}

private struct HintLabel: View {
    @ObservedObject var look: HintLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(look.text)
            .font(Font(HintLook.font))
            .foregroundStyle(Theme.headline)
            .frame(width: look.width, alignment: .leading)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.segmentOn))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.border))
            .scaleEffect(look.isShown || reduceMotion ? 1 : 0.97, anchor: look.anchor)
            .opacity(look.isShown ? 1 : 0)
            // It says what the button's own label or hint already does
            .accessibilityHidden(true)
    }
}
