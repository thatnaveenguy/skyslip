import AppKit
import DailyCore
import SwiftUI

/// What `ResponsiveScrollView` scrolls: a plain view around the hosted content.
/// It must be plain: `NSHostingView` overrides `scrollWheel(with:)`, and with it
/// as the document view AppKit turns responsive scrolling off again.
///
/// Under the content it can take more rows, each in a hosting view of its own,
/// built as the List nears them. A search can match the whole week, 75 rows and
/// more, and about four fit on screen. In one stack, each row added laid out all
/// the rows above it again, which dropped frames, as a `LazyVStack` did (see
/// `DailyList`). Here a new row only lays out itself, once, and stays: scrolling
/// back only moves it.
final class ListDocument: NSView {
    override var isFlipped: Bool { true }

    /// The rows below the content: how many, and how to build one.
    struct Rows {
        var count = 0
        var view: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
    }

    private let content = ListHostingView(rootView: AnyView(EmptyView()))
    private var rows = Rows()
    /// The rows built so far, from the first.
    private var built: [ListHostingView] = []
    /// The last place scrolled to, to tell how fast it's going.
    private var scrolledTo: CGFloat = 0
    /// The next row ahead, waiting for its turn. Nil when there are enough.
    private var ahead: DispatchWorkItem?
    /// Whether that is still the wait for typing to pause.
    private var isPausing = false

    /// Hears where the rows built so far are, as they're laid out.
    var onRowFrames: (([CGRect]) -> Void)?
    /// Hears where the pointer is over the List, from its top-left, as it moves
    /// or the List scrolls under it; nil once it's off the List.
    private let onPointer: ((CGPoint?) -> Void)?

    init(onPointer: ((CGPoint?) -> Void)?) {
        self.onPointer = onPointer
        super.init(frame: .zero)
        add(content)
        // To VoiceOver this is one group with every row's text in it, not a group a row
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Rows

    /// Shows `view`, with `rows` under it, at the width of `visible`, what the
    /// List is scrolled to. Rows already built are kept for the new ones as far
    /// down as that needs, and the rest are dropped.
    func show(_ view: AnyView, rows: Rows, visible: CGRect) {
        content.rootView = watched(view)
        scrolledTo = visible.minY
        self.rows = rows
        let end = ListGrowth.mustReach(visibleBottom: visible.maxY, viewport: visible.height, step: 0)
        var height = content.intrinsicContentSize.height, kept = 0
        while kept < min(built.count, rows.count), height < end {
            built[kept].rootView = watched(rows.view(kept))
            height += built[kept].intrinsicContentSize.height
            kept += 1
        }
        built[kept...].forEach { $0.removeFromSuperview() }
        built.removeSubrange(kept...)
        addRows(from: height, to: end)
        place(width: visible.width)
        buildAhead(after: ListGrowth.pause)
        isPausing = true
    }

    /// The List scrolled: builds the rows it needs now, and the ones ahead of
    /// them after this frame is drawn, so it doesn't wait for them.
    func scrolled(to visible: CGRect) {
        reportPointer()
        let step = visible.minY - scrolledTo
        scrolledTo = visible.minY
        build(through: ListGrowth.mustReach(visibleBottom: visible.maxY, viewport: visible.height, step: step))
        if ahead == nil || isPausing { buildAhead(after: ListGrowth.between) }
    }

    /// The next screens' rows, one at a time from `delay` on, so a scroll finds
    /// them built. Ends with enough of them past what shows, or no List;
    /// showing anything else starts the wait again.
    private func buildAhead(after delay: Double) {
        ahead?.cancel()
        ahead = nil
        isPausing = false
        guard built.count < rows.count, let clip = enclosingScrollView?.contentView,
              frame.height < ListGrowth.shouldReach(visibleBottom: clip.bounds.maxY, viewport: clip.bounds.height) else { return }
        let next = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.build(through: self.frame.height + 1)
            self.buildAhead(after: ListGrowth.between)
        }
        ahead = next
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
    }

    /// Builds rows until they reach `y`, so the List can be scrolled there
    /// straight away.
    func build(through y: CGFloat) {
        guard built.count < rows.count, frame.height < y else { return }
        addRows(from: frame.height, to: y)
        place(width: frame.width)
    }

    private func addRows(from height: CGFloat, to y: CGFloat) {
        var height = height
        while built.count < rows.count, height < y {
            let row = ListHostingView(rootView: watched(rows.view(built.count)))
            // No safe area: worked out again for every row on each frame of a scroll
            row.safeAreaRegions = []
            add(row)
            built.append(row)
            height += row.intrinsicContentSize.height
        }
    }

    /// `view`, telling the document when its height changes: a prompt that opens
    /// or folds moves the rows under it. A hosting view placed by its frame
    /// doesn't say so itself.
    private func watched(_ view: AnyView) -> AnyView {
        AnyView(view.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] _ in self?.needsLayout = true })
    }

    private func add(_ host: ListHostingView) {
        host.sizingOptions = [.intrinsicContentSize]
        // Each view hears the pointer over itself; where it is, is asked of the
        // whole List, so leaving one row for the next is never leaving the List.
        if onPointer != nil { host.onPointer = { [weak self] _ in self?.reportPointer() } }
        addSubview(host)
    }

    override func layout() {
        place(width: frame.width)
        super.layout()
    }

    /// Places every view under the one before it. By their frames: constraints
    /// made each new row cost a quarter more. The document's own height last,
    /// and once: a shorter one on the way would move what the List is scrolled to.
    private func place(width: CGFloat) {
        var y: CGFloat = 0
        for host in [content] + built {
            let rect = NSRect(x: 0, y: y, width: width, height: host.intrinsicContentSize.height)
            if host.frame != rect { host.frame = rect }
            y = rect.maxY
        }
        let size = NSSize(width: width, height: y)
        if frame.size != size { setFrameSize(size) }
        onRowFrames?(built.map(\.frame))
    }

    /// VoiceOver, or anything else that reads the List this way, finds every
    /// row, scrolled to or not. Only then are they all built.
    override func accessibilityChildren() -> [Any]? {
        build(through: .infinity)
        return NSAccessibility.unignoredChildren(from: [content] + built)
    }

    // MARK: Pointer

    /// Where the pointer really is now, whatever event brought us here.
    func reportPointer() {
        guard let onPointer, let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        onPointer(visibleRect.contains(point) ? point : nil)
    }
}

/// The content or a row in the List. VoiceOver goes past it to the text inside,
/// so the rows read as one list, not a group each.
private final class ListHostingView: FirstMouseHostingView<AnyView> {
    override func isAccessibilityElement() -> Bool { false }
}
