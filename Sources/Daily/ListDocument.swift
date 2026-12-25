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

    /// The rows below the content: what each shows, and how to build one.
    struct Rows {
        /// All a row's view is built from. The same key in the same place is the same view.
        struct Key: Equatable {
            let result: WeekSearch.Result
            let isLast: Bool
            let textSize: TextSize
        }
        var keys: [Key] = []
        var view: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
    }

    private let content = ListHostingView(rootView: AnyView(EmptyView()))
    private var rows = Rows()
    /// The rows built so far, from the first.
    private var built: [ListHostingView] = []
    /// The last place scrolled to, to tell how fast it's going.
    private var scrolledTo: CGFloat = 0
    /// The next row ahead, waiting for its turn. Nil when there are enough.
    private var ahead: (work: DispatchWorkItem, due: DispatchTime)?

    /// Hears what the rows built so far show and where they are, as they're laid out.
    var onRowFrames: (([(key: Rows.Key, frame: CGRect)]) -> Void)?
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
    /// down as that needs, or while they're the same rows, and the rest are
    /// dropped. `refresh` when something else a row is built from has changed.
    func show(_ view: AnyView, rows: Rows, visible: CGRect, refresh: Bool) {
        let old = self.rows.keys
        self.rows = rows
        content.rootView = watched(view)
        scrolledTo = visible.minY
        let end = ListGrowth.mustReach(visibleBottom: visible.maxY, viewport: visible.height, step: 0)
        var height = content.intrinsicContentSize.height, kept = 0
        while kept < min(built.count, rows.keys.count) {
            let isSame = !refresh && old[kept] == rows.keys[kept]
            guard isSame || height < end else { break }
            if !isSame { built[kept].rootView = watched(rows.view(kept)) }
            height += built[kept].intrinsicContentSize.height
            kept += 1
        }
        built[kept...].forEach { $0.removeFromSuperview() }
        built.removeSubrange(kept...)
        addRows(from: height, to: end)
        place(width: visible.width)
        ahead?.work.cancel()
        ahead = nil
        buildAhead(after: ListGrowth.pause)
    }

    /// The List scrolled: builds the rows it needs by the next frame, and leaves
    /// the ones past those for after this frame is drawn. Never a row that shows
    /// already: it would be drawn a frame late, and flash empty.
    func scrolled(to visible: CGRect) {
        reportPointer()
        let step = visible.minY - scrolledTo
        scrolledTo = visible.minY
        build(through: ListGrowth.mustReach(visibleBottom: visible.maxY, viewport: visible.height, step: step))
        buildAhead(after: ListGrowth.between)
    }

    /// The next screens' rows, one at a time from `delay` on, so a scroll finds
    /// them built. Ends with enough of them past what shows, or no List on screen.
    private func buildAhead(after delay: Double) {
        guard built.count < rows.keys.count, window != nil, let visible = enclosingScrollView?.contentView.bounds,
              frame.height < ListGrowth.shouldReach(visibleBottom: visible.maxY, viewport: visible.height) else { return }
        let due = DispatchTime.now() + delay
        if let ahead {
            // One is coming, unless it's still the wait for typing to pause
            guard due < ahead.due else { return }
            ahead.work.cancel()
        }
        let next = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.ahead = nil
            self.build(through: self.frame.height + 1)
            self.buildAhead(after: ListGrowth.between)
        }
        ahead = (next, due)
        DispatchQueue.main.asyncAfter(deadline: due, execute: next)
    }

    /// Builds rows until they reach `y`, so the List can be scrolled there
    /// straight away.
    func build(through y: CGFloat) {
        guard built.count < rows.keys.count, frame.height < y else { return }
        addRows(from: frame.height, to: y)
        place(width: frame.width)
    }

    private func addRows(from height: CGFloat, to y: CGFloat) {
        var height = height
        while built.count < rows.keys.count, height < y {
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
        onRowFrames?(zip(rows.keys, built).map { ($0, $1.frame) })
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
