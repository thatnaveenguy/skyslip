import AppKit
import CoreGraphics
import DailyCore

/// The notch's size and position on its screen. A Mac without a notch (an
/// external display, an older MacBook) gets the same pill, centred under the
/// top edge.
struct NotchGeometry: Equatable {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasNotch: Bool { notchWidth > 0 }

    static let preview = NotchGeometry(notchWidth: 185, notchHeight: 32)

    static func of(_ screen: NSScreen) -> NotchGeometry {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return NotchGeometry(notchWidth: screen.frame.width - left.width - right.width, notchHeight: top)
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return NotchGeometry(notchWidth: 0, notchHeight: max(menuBar, 24))
    }
}

/// What changes on one item while it's up. Each item has its own, apart from
/// the model: a row that watched the model was laid out again, text and all, on
/// every change to it, whichever row it was for. It's `@Observable`, so a view
/// is redrawn only for what it reads: the pointer crossing rows redraws two
/// rows' icons and no row. The model keeps them in step (`NotchModel.updateMarks`).
@MainActor @Observable
final class ItemMarks {
    private(set) var isHovered: Bool
    /// Which of its Copy buttons shows a tick.
    private(set) var isPostCopied: Bool
    private(set) var isPromptCopied: Bool
    /// A long prompt, opened past its fold.
    private(set) var isOpen: Bool
    private(set) var isDragged: Bool
    private(set) var isBookmarked: Bool
    /// Its bookmark was removed just now, and the row offers Undo.
    private(set) var isRemoved: Bool

    /// An item's marks as they should be now.
    fileprivate init(for item: Feed.Item, in model: NotchModel) {
        isHovered = model.hoveredItem == item.title
        isPostCopied = model.isCopied(item, .post)
        isPromptCopied = model.isCopied(item, .prompt)
        isOpen = model.openListPrompts.contains(item.title)
        isDragged = model.draggedItem == item
        isBookmarked = model.isBookmarked(item)
        isRemoved = model.isRemovedBookmark(item)
    }

    /// Takes on `now`. Each is set only if it differs, as setting one redraws
    /// what reads it.
    fileprivate func update(to now: ItemMarks) {
        if isHovered != now.isHovered { isHovered = now.isHovered }
        if isPostCopied != now.isPostCopied { isPostCopied = now.isPostCopied }
        if isPromptCopied != now.isPromptCopied { isPromptCopied = now.isPromptCopied }
        if isOpen != now.isOpen { isOpen = now.isOpen }
        if isDragged != now.isDragged { isDragged = now.isDragged }
        if isBookmarked != now.isBookmarked { isBookmarked = now.isBookmarked }
        if isRemoved != now.isRemoved { isRemoved = now.isRemoved }
    }
}

/// Whether List shows each item's ⌘1–⌘9 shortcut, while ⌘ is held. Apart from
/// the model, as `ItemMarks` is: only the badges watch it, so they come and go
/// without the rows' text being laid out again.
@MainActor
final class ListShortcutHints: ObservableObject {
    @Published fileprivate(set) var shown = false
}

/// What the notch shows and why. All state changes go through `state`, while
/// this class runs its side effects (preferences, timers, network, URLs).
@MainActor
final class NotchModel: ObservableObject {
    @Published private(set) var state: NotchState
    /// List or Cards. Change it with `switchView(to:)`, which makes room first.
    @Published private(set) var viewMode: ViewMode {
        didSet {
            preferences.viewMode = viewMode
            // The sheet sits over a card; List has none.
            if viewMode != .cards { closeSheet() }
            // The ⌘1–⌘9 badges are List's alone.
            if viewMode != .list { showShortcutHints(false) }
            // So is the search: Cards show one day.
            if viewMode != .list { endSearch() }
        }
    }

    /// The view being built, hidden, for `switchView(to:)` to bring in.
    @Published private(set) var preparedView: ViewMode?

    /// Whether `view` is in the panel: the one shown, or the one being built.
    func hasView(_ view: ViewMode) -> Bool {
        viewMode == view || preparedView == view
    }

    /// Switches between List and Cards in two steps, so the spring between
    /// them starts smoothly. First the new view is built, hidden, while nothing
    /// moves; then, once that's drawn, the switch. Building the List takes tens
    /// of milliseconds: done in the switch's own update, it held up the
    /// spring's first frames, and the shape lurched. (The panel itself fits
    /// both views, so it doesn't resize: `NotchLayout.panelSize`.)
    func switchView(to view: ViewMode) {
        guard view != (preparedView ?? viewMode) else { return }
        // Back to the view still shown before the other was built; and with
        // Reduce Motion, where the views cross-fade in a new shape that builds
        // the view again anyway: straight away.
        if view == viewMode || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            preparedView = nil
            if viewMode != view { viewMode = view }
            return
        }
        preparedView = view
        DebugHooks.log("view \(view): building it")
        // SwiftUI builds and draws the change just before the run loop waits,
        // in this turn. A block queued now (from a click, say) would run before
        // that; one queued once it's done runs in the next turn.
        let drawn = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            DispatchQueue.main.async { [weak self] in self?.finishSwitch(to: view) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), drawn, .commonModes)
    }

    /// V: from List to Cards, or back.
    func switchToOtherView() {
        switchView(to: (preparedView ?? viewMode) == .list ? .cards : .list)
    }

    private func finishSwitch(to view: ViewMode) {
        guard preparedView == view else { return }
        DebugHooks.log("view \(view), built")
        viewMode = view
        preparedView = nil
    }
    /// Which of ↑ and ↓ shows what's next in Cards and List, swapped from the
    /// right-click menu.
    @Published var cardArrowKeys: CardArrowKeys {
        didSet {
            preferences.cardArrowKeys = cardArrowKeys
            DebugHooks.log("cardArrowKeys \(cardArrowKeys.rawValue)")
        }
    }
    /// Tapping Control twice opens and closes the day from any app, switched off
    /// in the Keyboard Shortcuts sheet.
    @Published var opensWithControl: Bool {
        didSet {
            preferences.opensWithControl = opensWithControl
            DebugHooks.log("opensWithControl \(opensWithControl)")
        }
    }
    /// How big List's text is set, and the peek's with it, from the right-click
    /// menu or ⌘+ and ⌘−.
    @Published var textSize: TextSize {
        didSet {
            guard textSize != oldValue else { return }
            preferences.textSize = textSize
            DebugHooks.log("textSize \(textSize.rawValue)")
        }
    }
    /// Set for a moment when ⌘+ or ⌘− can go no further, so the key isn't
    /// simply ignored: List shows a small tip saying so.
    @Published private(set) var textSizeLimit: TextSize.Limit?
    /// Where the app currently lives: in the notch (or top-centre without one),
    /// or as a menu bar icon (auto-selected when another app occupies the notch,
    /// or toggled from the right-click menu).
    @Published var placement: Placement = .notch
    /// Non-nil when the newest visible day is earlier than today's local date
    /// (e.g. Tuesday morning before Tuesday's edition releases at 9:00 AM).
    @Published private(set) var waitingStatus: WaitingStatus?
    /// What was just copied, for 2 seconds, so its button can show a tick.
    @Published private(set) var copied: Copied? {
        didSet { updateMarks() }
    }
    /// "Open at Login", as the system has it. Asking the system takes tens of
    /// milliseconds, so it's asked off the main thread, at launch, as a menu
    /// opens and after a change (`refreshOpensAtLogin`), and never while the
    /// views draw: the right-click menu's view is drawn on every change to the
    /// model, open or not, and asking there stalled the menu under the pointer.
    @Published private(set) var opensAtLogin = false
    private var opensAtLoginAskedAt: TimeInterval = -.infinity

    /// Asks the system again, at most once a second, without waiting for it.
    /// A change made in System Settings shows from the next menu on.
    func refreshOpensAtLogin() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - opensAtLoginAskedAt > 1 else { return }
        opensAtLoginAskedAt = now
        Task.detached(priority: .utility) { [weak self] in
            let enabled = LoginItem.isEnabled
            await MainActor.run { [weak self] in
                if let self, self.opensAtLogin != enabled { self.opensAtLogin = enabled }
            }
        }
    }

    /// A menu of the app's is open: the right-click menu, the menu bar icon's,
    /// "+3 more". Only one tracks at a time, and each posts its own end, so a
    /// flag rather than a count: one missed end heals at the next menu.
    private var isMenuOpen = false

    /// A menu of the app's opened or closed (`NSMenu` tracking notifications).
    func menuTracking(began: Bool) {
        if !began && !isMenuOpen { DebugHooks.log("menu closed without opening") }
        isMenuOpen = began
        if began {
            // Login items can change in System Settings: asked again as a menu opens.
            refreshOpensAtLogin()
        } else {
            // Where the pointer went meanwhile (or nil, if the panel closed).
            updateHoveredItem()
        }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        LoginItem.setEnabled(enabled)
        // Shown straight away; the system's answer corrects it if it refused.
        opensAtLogin = enabled
        opensAtLoginAskedAt = -.infinity
        refreshOpensAtLogin()
    }

    /// The List item under the pointer, by its title: its Copy icon shows, and
    /// ⌘C copies it. Set from where the pointer really is (`pointerMovedInList`),
    /// so it holds when the views are rebuilt. Not published: only the
    /// items' icons show it, from their `ItemMarks`.
    private(set) var hoveredItem: String? {
        didSet {
            updateMarks()
            DebugHooks.log("hoveredItem \(hoveredItem.map { "\"\($0.prefix(40))\"" } ?? "none")")
        }
    }
    /// The items' marks, made as their rows ask for them.
    private var itemMarks: [Feed.Item: ItemMarks] = [:]
    /// List's ⌘1–⌘9 badges, shown while ⌘ is held (`showShortcutHints`).
    let shortcutHints = ListShortcutHints()
    /// Where each List item is, by its title, in the List's own coordinates.
    /// Not published: the views report it as they lay out, and only the item
    /// under the pointer changes what's drawn.
    var listItemFrames: [String: CGRect] = [:] {
        // An item opening or closing moves the ones under a resting pointer
        didSet {
            if listPointer != nil { updateHoveredItem() }
            finishStepAfterExpand()
        }
    }
    private var listPointer: CGPoint?
    /// Where each section's label starts, by heading, in the List's own
    /// coordinates. Not published, like `listItemFrames`: only ↑ and ↓ read it.
    var listLabelTops: [String: CGFloat] = [:]
    /// The List's scroll view, for ↑ and ↓ to move (`stepList`). Weak: a
    /// rebuilt List brings its own.
    weak var listScrollView: NSScrollView?
    /// Where an animated ↑ or ↓ is taking the List, until it gets there: a
    /// quick second press goes on from there, not from partway.
    private var listScrollTarget: CGFloat?
    /// A press for the next item at the end of a search page, waiting for
    /// *Show more*'s rows to lay out before carrying on to the next row (and
    /// keeping a held key from expanding twice).
    private var stepAfterExpand: (limit: Int, offset: CGFloat, animated: Bool)?
    /// Long prompts opened past their 7-line fold in List, by their text. Kept
    /// here, not in the view, as the views are rebuilt after every change.
    @Published private(set) var openListPrompts: Set<String> = [] {
        didSet { updateMarks() }
    }
    /// The story or prompt being dragged out of the notch, which stays where it
    /// is, dimmed, until the drag ends.
    @Published private(set) var draggedItem: Feed.Item? {
        didSet { updateMarks() }
    }
    /// The search over List is open, by ⌘F, / or a click on its box, which shows
    /// there either way. Closing the day, switching to
    /// Cards or going to another day ends it. Opening a result doesn't: the next
    /// pull-down still has the results, to open more.
    @Published private(set) var isSearching = false
    /// What's typed in the search field. Kept here, not in the field, as the
    /// views are rebuilt after every change.
    @Published private(set) var searchQuery = ""
    /// The section the search is narrowed to, by its heading; nil for all of them.
    @Published private(set) var searchSection: String?
    /// Bumped by ⌘F to put the caret in the field, even when it's already open.
    @Published private(set) var searchFocus = 0
    /// The field, for the keys to reach it (`NotchController`). Weak: a rebuilt
    /// List brings its own.
    weak var searchField: NSTextField?
    /// Every field there is: switching from Cards, SwiftUI makes two and drops
    /// the newer one a moment later.
    private let searchFields = NSHashTable<NSTextField>.weakObjects()
    /// Where the search looks: the feed, with older bookmarks, or in Bookmarks
    /// only what's bookmarked.
    @Published private(set) var searchScope = WeekSearch.Scope.week
    /// How many results are built at most, until Show more (`showMoreResults`):
    /// the List lays all its rows out at once, so news searches start small and
    /// Bookmarks keeps a longer page (`WeekSearch.Scope.firstPage`).
    @Published private(set) var resultLimit = WeekSearch.Scope.week.firstPage
    /// What's bookmarked. Read from its file when the day first opens.
    @Published private(set) var bookmarks = Bookmarks() {
        didSet { updateMarks() }
    }
    /// Bookmarks removed where only a bookmark shows them, in Bookmarks or an
    /// older search result: their rows stay, faded, with Undo, until the search ends.
    @Published private(set) var removedBookmarks: [Bookmark] = [] {
        didSet { updateMarks() }
    }
    private var hasReadBookmarks = false
    /// The view Bookmarks opened over, to go back to.
    private var viewBeforeBookmarks: ViewMode?
    /// The text to search, made ready once per search and dropped as it ends.
    private var searchIndex: (feed: Feed, index: WeekSearch.Index)?
    /// The last search, kept until the query, the section or the feed changes: the views ask
    /// for the results several times a keystroke.
    private var searchMemo: (query: String, section: String?, feed: Feed, results: [WeekSearch.Result]?)?
    @Published var geometry: NotchGeometry = .preview
    /// What's new, open over the day from the right-click menu. Only while the
    /// panel is pulled down: anything that closes the panel closes it too.
    @Published private(set) var whatsNew: WhatsNew.Sheet? {
        didSet {
            guard (oldValue == nil) != (whatsNew == nil) else { return }
            coverChanged()
        }
    }
    /// The Keyboard Shortcuts sheet, open over the day from ? or the right-click
    /// menu. Closes with the panel, as What's new does.
    @Published private(set) var showsShortcutsSheet = false {
        didSet {
            guard oldValue != showsShortcutsSheet else { return }
            coverChanged()
        }
    }
    /// The Update button's sheet, open over the day. Closes with the panel, as
    /// What's new does.
    @Published private(set) var showsUpdateSheet = false {
        didSet {
            guard oldValue != showsUpdateSheet else { return }
            coverChanged()
        }
    }
    /// A sheet (What's new, Keyboard Shortcuts or an update) covers the day: its keys and
    /// swipes wait, and no row under it is hovered.
    var isCovered: Bool { whatsNew != nil || showsShortcutsSheet || showsUpdateSheet }

    private func coverChanged() {
        updateHoveredItem()
        if isCovered {
            stepAfterExpand = nil
            showShortcutHints(false)
        }
    }
    /// Bumped to rebuild the views from scratch (see NotchController's occlusion handling).
    @Published var renderToken = 0
    /// Set by NotchController as the mode changes: this opening's animation is
    /// one to watch, for its safeguard rebuild.
    var watchesOpening = false
    /// How many openings have been watched, and how far the views have animated
    /// towards that count, frame by frame (`MotionProbe`): equal once the latest
    /// is fully on screen. A count, as it never comes back to where an earlier,
    /// stalled animation was left. Not published: the mode changes with it.
    private(set) var watchedOpenings = 0.0
    var shownOpenings = 0.0
    /// True once a collapse to `.hidden` in Notch mode has finished animating,
    /// so the panel clears its black shape behind the physical notch before
    /// shrinking its window frame (and stays transparent while resting).
    @Published var isHiddenSettled = false
    /// Called just before `state` mutates to a different mode so NotchController
    /// can grow the panel before SwiftUI starts animating the new mode.
    var willChangeMode: ((NotchState) -> Void)?
    /// Called just before a post opens behind the open panel (⌥ held).
    var willOpenInBackground: ((URL) -> Void)?
    /// Set once at launch; nil in snapshots.
    var updates: Updates?

    /// Whether the notch can be seen right now. False in a full-screen app's
    /// space, where a pop would go unseen, so it waits until they're back.
    var canPop: () -> Bool = { true }

    /// Whether someone has interacted with the Mac recently (within 5 minutes).
    /// Avoids playing the 12-second morning peek to an empty desk.
    private var isUserPresent: Bool { Self.idleSeconds() <= 5 * 60 }

    /// Whether the pointer is over the panel right now. The peek stays while
    /// it's being read. Set by NotchController from the real pointer position.
    var isPointerOverPanel: () -> Bool = { false }

    /// Where the panel goes along the menu bar in Menu Bar mode, as
    /// NotchController last placed it.
    @Published var menuBarSpan: NotchLayout.MenuBarSpan?

    /// In Menu Bar mode, open, how far in from the panel's right edge the shape
    /// sits. The panel fits List and Cards both, and each view goes where it
    /// would in a panel of its own size: under the icon, or kept off the
    /// screen's edge. Elsewhere, 0.
    var menuBarShapeInset: CGFloat {
        guard placement == .menuBar, mode == .expanded, let menuBarSpan else { return 0 }
        let panel = NotchLayout.panelSize(for: .expanded, model: self).width
        let shape = NotchLayout.size(for: .expanded, model: self).width
        return menuBarSpan.maxX(width: panel) - menuBarSpan.maxX(width: shape)
    }

    /// Called after every feed check (however it went) so AppDelegate can set
    /// the next timed poll.
    var didRefresh: () -> Void = {}

    /// The current time, injectable for debug hooks and tests.
    var now: () -> Date = Date.init
    /// Gregorian in the Mac's time zone, like the feed's dates. `.current` follows
    /// the calendar in System Settings, where 2026 can be 2569 (Buddhist) or
    /// 8 (Japanese), so every day looked long released or never due.
    var calendar: () -> Calendar = { Calendar(identifier: .gregorian) }

    /// The Mac's local day, "2026-12-28".
    var today: String { PopPolicy.localDayString(for: now(), calendar: calendar()) }

    private let preferences: Preferences
    private let client: FeedClient?
    private let bookmarkStore: BookmarkStore?
    /// The full unfiltered feed as fetched from disk or network (may include
    /// a future-dated day held until 9:00 AM local time).
    private var rawFeed: Feed?
    private var peekTimer: Task<Void, Never>?
    private var releaseTimer: Task<Void, Never>?
    private var idleRetryTimer: Task<Void, Never>?
    private var midnightTimer: Task<Void, Never>?
    private var copiedTimer: Task<Void, Never>?
    private var textSizeLimitTimer: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var dragOut: DragOut?

    init(preferences: Preferences, client: FeedClient?, bookmarkStore: BookmarkStore? = nil) {
        self.preferences = preferences
        self.client = client
        self.bookmarkStore = bookmarkStore
        self.viewMode = preferences.viewMode
        self.cardArrowKeys = preferences.cardArrowKeys
        self.textSize = preferences.textSize
        self.opensWithControl = preferences.opensWithControl
        self.state = NotchState(lastSeenDate: preferences.lastSeenDate, lastPeekedDate: preferences.lastPeekedDate)
    }

    var mode: NotchMode { state.mode }
    var feed: Feed? { state.feed }

    /// Top inset inside Peek and Expanded views: clears the physical notch (or
    /// top-centre menu bar strip) in Notch mode, or uses tight popover padding
    /// when anchored beneath the menu bar icon.
    var topInset: CGFloat { placement == .menuBar ? 6 : geometry.notchHeight }

    /// Menu item label for switching placement from the right-click menu.
    var movePlacementTitle: String {
        if placement == .menuBar {
            return geometry.hasNotch ? "Move to Notch" : "Move to Top Center"
        }
        return "Move to Menu Bar"
    }

    /// Hides the panel before the placement changes, then runs the change.
    /// The views read `placement` directly, so it must change only once the
    /// panel is out of sight (`NotchController.fadeOutForPlacement`). Unset,
    /// as in snapshots and tests, the change is immediate.
    var hideBeforePlacementChange: ((@escaping @MainActor () -> Void) -> Void)?
    /// The placement asked for while the panel hides, before it's applied.
    private(set) var requestedPlacement: Placement?

    /// Saves and applies an explicit user placement choice.
    func setPlacement(_ next: Placement) {
        preferences.placement = next
        guard (requestedPlacement ?? placement) != next else { return }
        DebugHooks.log("placement \((requestedPlacement ?? placement).rawValue) -> \(next.rawValue)")
        let hiding = requestedPlacement != nil
        requestedPlacement = next
        // Asked again while the panel hides: the change still to come applies the latest choice.
        guard !hiding else { return }
        let change: @MainActor () -> Void = { [weak self] in
            guard let self, let next = self.requestedPlacement else { return }
            self.requestedPlacement = nil
            if self.placement != next { self.placement = next }
        }
        if let hideBeforePlacementChange { hideBeforePlacementChange(change) } else { change() }
    }

    /// Picks the starting placement at launch: honours any saved user choice;
    /// otherwise stays in the notch unless another app already occupies it.
    func resolveInitialPlacement(hasNotch: Bool, competingNotchOwner: String?) {
        if let saved = preferences.placement {
            placement = saved
            DebugHooks.log("placement restored: \(saved.rawValue)")
            return
        }
        if hasNotch, let owner = competingNotchOwner {
            placement = .menuBar
            DebugHooks.log("detected competing notch app (\(owner)); starting in menu bar")
        }
    }

    /// How tall the peek is: its top story, up to 4 lines, plus the heading and
    /// buttons. Measured by laying out the peek once per top story and top inset,
    /// then reused, since the panel's frame is asked for on every mouse move.
    var peekHeight: CGFloat {
        peekHeight(for: feed?.latest)
    }

    func peekHeight(for day: Feed.Day?) -> CGFloat {
        guard let day else { return topInset + 190 }
        let key = PeekKey(top: (day.topStory ?? day.cards.first)?.item, count: day.count, topInset: topInset, textSize: textSize)
        if let cached = peekHeightCache, cached.key == key { return cached.height }
        let height = PeekView.height(model: self, day: day)
        peekHeightCache = (key, height)
        return height
    }

    private struct PeekKey: Equatable {
        let top: Feed.Item?
        let count: Int
        let topInset: CGFloat
        let textSize: TextSize
    }

    private var peekHeightCache: (key: PeekKey, height: CGFloat)?
    var dayIndex: Int { state.dayIndex }
    /// Today's edition isn't out yet, so the latest day says which one it shows.
    var showsWaitingLine: Bool { dayIndex == 0 && waitingStatus != nil }
    var cardIndex: Int { state.cardIndex }
    var cardStep: Int { state.cardStep }
    var isUnread: Bool { state.isUnread }
    var day: Feed.Day? { state.day }
    var cards: [Card] { state.cards }
    var isSheetOpen: Bool { state.isSheetOpen }
    var latestFetchedDay: String? { rawFeed?.latest.date }

    // MARK: Feed

    func refresh() async {
        // Deduplicate overlapping triggers (wake burst, timer, manual refresh).
        if let refreshTask {
            await refreshTask.value
            return
        }
        guard let client else { return }
        let task = Task { @MainActor [weak self] in
            defer { self?.refreshTask = nil }
            do {
                let result = try await client.fetch()
                guard let self else { return }
                DebugHooks.log("feed \(result.changed ? "changed" : "unchanged"), newest fetched \(result.feed.latest.date)")
                if result.changed || self.rawFeed == nil {
                    self.show(result.feed)
                } else {
                    self.popIfDue()
                }
                self.updates?.feedAnnounced(result.feed.appVersion)
            } catch {
                NSLog("couldn't fetch the feed: \(error)")
                DebugHooks.log("feed check failed: \(error)")
                // Offline on wake: a held edition whose 9:00 AM has passed still releases.
                self?.popIfDue()
            }
        }
        refreshTask = task
        await task.value
        didRefresh()
    }

    func show(_ new: Feed) {
        rawFeed = new
        popIfDue()
    }

    // MARK: What's new

    /// What "What's New in …" would show now: the versions since the one last
    /// read, or the latest. Nil when the app has no notes for its version.
    var whatsNewSheet: WhatsNew.Sheet? {
        WhatsNewNotes.shipped?.sheet(lastSeen: preferences.lastSeenWhatsNew, current: Product.version)
    }

    /// A Mac with nothing stored starts from the version it runs: a new install
    /// has missed nothing. Called once at launch, by an installed copy only: a
    /// build run from the repo (0.1.0, older than every release) would make the
    /// next real update list every version since.
    func startWhatsNewFromThisVersion(isInstalled: Bool) {
        guard isInstalled, preferences.lastSeenWhatsNew == nil, Version(Product.version) != nil else { return }
        preferences.lastSeenWhatsNew = Product.version
    }

    /// Counts the notes up to the running version read. Never moves back, so
    /// opening them in an older copy doesn't bring back ones already read.
    private func markWhatsNewRead() {
        guard let running = Version(Product.version) else { return }
        if let seen = preferences.lastSeenWhatsNew.flatMap(Version.init), seen >= running { return }
        preferences.lastSeenWhatsNew = Product.version
    }

    /// "What's New in …": pulls the panel down if it isn't already (keeping the
    /// day and card it's on if it is) with the notes over it, and counts them read.
    func showWhatsNew() {
        guard let sheet = whatsNewSheet else { return }
        markWhatsNewRead()
        closeSheet()
        if mode != .expanded { expand() }
        guard mode == .expanded else { return }
        closeCover()
        whatsNew = sheet
        DebugHooks.log("whatsNew open \"\(sheet.heading)\" versions=\(sheet.releases.map(\.version).joined(separator: ",")) items=\(sheet.releases.reduce(0) { $0 + $1.items.count }) more=\(sheet.more)")
    }

    /// Got it, ×, or Esc: back to the day as it was.
    func closeWhatsNew() {
        guard whatsNew != nil else { return }
        whatsNew = nil
        DebugHooks.log("whatsNew closed")
    }

    /// "Keyboard Shortcuts" and ?: pulls the panel down if it isn't already,
    /// with the sheet over the day.
    func showShortcutsSheet() {
        closeSheet()
        if mode != .expanded { expand() }
        guard mode == .expanded else { return }
        closeCover()
        showsShortcutsSheet = true
        DebugHooks.log("shortcutsSheet open")
    }

    /// ×, Esc, ? again, or a click beside it.
    func closeShortcutsSheet() {
        guard showsShortcutsSheet else { return }
        showsShortcutsSheet = false
        DebugHooks.log("shortcutsSheet closed")
    }

    /// The Update button and the menu's "Update to X": pulls the panel down if it
    /// isn't already, with what's new and the choices over the day. False when
    /// there's no day yet to show it over.
    @discardableResult
    func showUpdateSheet() -> Bool {
        guard feed != nil, updates?.offer != nil else { return false }
        closeSheet()
        if mode != .expanded { expand() }
        guard mode == .expanded else { return false }
        closeCover()
        updates?.wantsAutomatic = false
        showsUpdateSheet = true
        DebugHooks.log("updateSheet open")
        return true
    }

    func closeUpdateSheet() {
        guard showsUpdateSheet else { return }
        showsUpdateSheet = false
        DebugHooks.log("updateSheet closed")
    }

    /// Whichever sheet covers the day: back to the day as it was.
    func closeCover() {
        closeWhatsNew()
        closeShortcutsSheet()
        closeUpdateSheet()
    }

    /// Esc on whichever sheet covers the day. On an update, Esc, × and Later
    /// are the same.
    func escapeCover() {
        if showsUpdateSheet { updates?.later() }
        closeCover()
    }

    // MARK: What people do

    func expand() {
        readBookmarks()
        mutate { $0.expand() }
    }

    func hideForToday() {
        clearCopiedPrompt()
        mutate { $0.hideForToday() }
    }

    func collapse() {
        clearCopiedPrompt()
        endSearch()
        showTextSizeLimit(nil)
        showShortcutHints(false)
        pointerMovedInList(nil)
        mutate { $0.collapse() }
    }

    /// Shows or hides List's ⌘1–⌘9 badges. They show only over the List,
    /// with nothing covering it.
    func showShortcutHints(_ shown: Bool) {
        let shown = shown && mode == .expanded && viewMode == .list && !isCovered
        guard shortcutHints.shown != shown else { return }
        shortcutHints.shown = shown
        DebugHooks.log("shortcutHints \(shown)")
    }

    /// ⌘1–⌘9 in List: opens the day's item with that number, as a click on it
    /// would. With ⌥ too (`keepingPanel`), the panel and the badges stay. False
    /// when the List isn't showing.
    func openListItem(number: Int, keepingPanel: Bool) -> Bool {
        guard mode == .expanded, viewMode == .list, !isCovered else { return false }
        if !keepingPanel { showShortcutHints(false) }
        if let results = searchResults {
            guard results.indices.contains(number - 1) else { return true }
            DebugHooks.log("shortcut ⌘\(number) opens result \(number) of \(results.count)")
            open(results[number - 1].card.item.url, keepingPanel: keepingPanel)
            return true
        }
        guard let card = day?.cards.first(where: { ListShortcut.number(forItemAt: $0.id) == number }) else { return true }
        DebugHooks.log("shortcut ⌘\(number) opens item \(card.id + 1)")
        open(card.item.url, keepingPanel: keepingPanel)
        return true
    }

    /// ↑ or ↓ in List: the next or previous item to the top, as the same key
    /// moves Cards a card (`ListKeyScroll`). Animated unless it's a held key's
    /// repeat or Reduce Motion is on.
    func stepList(_ move: ScrollPager.Move, animated: Bool, canExpand: Bool = true) {
        guard mode == .expanded, viewMode == .list, !isCovered, let scroll = listScrollView, let document = scroll.documentView else { return }
        if move == .previous { stepAfterExpand = nil }
        let clip = scroll.contentView
        let viewport = clip.bounds.height
        let maxOffset = max(0, document.frame.height - viewport)
        let offset = listScrollTarget ?? clip.bounds.origin.y
        let stops = ListKeyScroll.stops(labelTops: listLabelTops.values.map(Double.init), itemTops: listItemFrames.values.map { Double($0.minY) })
        guard let target = ListKeyScroll.target(from: Double(offset), forward: move == .next, stops: stops, viewport: Double(viewport), maxOffset: Double(maxOffset)) else {
            // At the bottom of a paged search, a press for the next item loads
            // the next page and carries on to the next row once it lays out.
            if canExpand, move == .next, stepAfterExpand == nil, let results = searchResults, results.count > resultLimit {
                showMoreResults()
                stepAfterExpand = (limit: resultLimit, offset: offset, animated: animated)
            }
            return
        }
        stepAfterExpand = nil
        let origin = NSPoint(x: clip.bounds.origin.x, y: CGFloat(target))
        DebugHooks.log("list step \(move) \(Int(offset)) -> \(Int(target)) of \(Int(maxOffset))")
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            listScrollTarget = origin.y
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(origin)
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.listScrollTarget == origin.y else { return }
                    self.listScrollTarget = nil
                }
            })
        } else {
            listScrollTarget = nil
            clip.setBoundsOrigin(origin)
        }
        scroll.reflectScrolledClipView(clip)
    }

    /// Carries on to the next row once *Show more*'s rows have laid out.
    /// Runs async so label tops (reported in a separate preference callback)
    /// and the scroll document's height are up to date too.
    private func finishStepAfterExpand() {
        guard let pending = stepAfterExpand, pending.limit == resultLimit else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let pending = self.stepAfterExpand, pending.limit == self.resultLimit else { return }
            self.stepAfterExpand = nil
            let current = self.listScrollTarget ?? self.listScrollView?.contentView.bounds.origin.y
            guard let current, abs(current - pending.offset) <= 1 else { return }
            self.stepList(.next, animated: pending.animated, canExpand: false)
        }
    }

    /// ⌘+ (+1) or ⌘− (−1) in List: a size bigger or smaller, or at either end
    /// a tip that says it's already there, for 2 seconds. Pressed again, the
    /// tip stays its 2 seconds from then.
    func stepTextSize(_ step: Int) {
        if let limit = textSize.limit(stepping: step) {
            showTextSizeLimit(limit)
        } else if let next = step > 0 ? textSize.bigger : textSize.smaller {
            showTextSizeLimit(nil)
            textSize = next
        }
    }

    private func showTextSizeLimit(_ limit: TextSize.Limit?) {
        textSizeLimitTimer?.cancel()
        if textSizeLimit != limit { textSizeLimit = limit }
        guard let limit else { return }
        DebugHooks.log("textSizeLimit \(limit)")
        // VoiceOver reads it out, as the tip can't be focused
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "\(limit.message). \(limit.hint)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        textSizeLimitTimer = after(2) { $0.textSizeLimit = nil }
    }

    func hoverNotch() {
        mutate { $0.hoverNotch() }
    }

    func leavePill() {
        mutate { $0.leavePill() }
    }

    func leavePeek() {
        mutate { $0.leavePeek() }
    }

    /// A click on a post or a link: opens it and puts the panel away, or keeps
    /// the panel open with ⌥ held.
    func open(_ url: URL) {
        // The click's own modifiers, not the keyboard's a moment later.
        open(url, keepingPanel: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).isOptionAlone)
    }

    func open(_ url: URL, keepingPanel: Bool) {
        if !keepingPanel { clearCopiedPrompt() }
        mutate { $0.open(url, keepingPanel: keepingPanel) }
    }

    /// Collapses the panel before opening Sparkle's dialog so the floating
    /// notch (above the menu bar) never covers the update prompt.
    /// An update already on offer opens in the panel instead.
    func checkForUpdates() {
        if showUpdateSheet() { return }
        collapse()
        updates?.checkForUpdates()
    }

    /// Collapses the panel before opening the standard About window so the
    /// floating notch doesn't sit on top of it.
    func showAbout() {
        collapse()
        AboutAndFeedback.showAbout()
    }

    /// Collapses the panel before opening the browser for a bug report,
    /// matching `open(_:)`.
    func reportBug() {
        collapse()
        AboutAndFeedback.reportBug(hasNotch: geometry.hasNotch)
    }

    /// True if there was a card to move to.
    @discardableResult func nextCard() -> Bool { state.moveCard(by: 1) }
    @discardableResult func previousCard() -> Bool { state.moveCard(by: -1) }

    /// "‹ Sat"
    func showOlderDay() {
        clearCopiedPrompt()
        endSearch()
        state.showOlderDay()
    }

    /// "Mon ›"
    func showNewerDay() {
        clearCopiedPrompt()
        endSearch()
        state.showNewerDay()
    }

    func showToday() {
        clearCopiedPrompt()
        endSearch()
        state.showToday()
    }

    /// "Show full prompt" or "Show full story": the card's whole prompt or
    /// story in a sheet over it.
    func openSheet() {
        state.openSheet()
        DebugHooks.log("sheet open=\(state.isSheetOpen) card=\(state.cardIndex)")
    }

    /// The sheet's × or Esc. Moving to another card or day closes it too (NotchState).
    func closeSheet() {
        guard state.isSheetOpen else { return }
        state.closeSheet()
        DebugHooks.log("sheet open=false")
    }

    /// List's "Show full prompt" opens a long prompt in place; "Show less" folds it.
    func toggleListPrompt(_ prompt: String) {
        if openListPrompts.remove(prompt) == nil { openListPrompts.insert(prompt) }
        DebugHooks.log("listPrompt open=\(openListPrompts.contains(prompt)) chars=\(prompt.count)")
    }

    /// What a Copy button copied: a whole post (Copy), or just a prompt (Copy
    /// prompt), by the item's title.
    struct Copied: Equatable {
        enum What { case post, prompt }
        let title: String
        let what: What
    }

    func isCopied(_ item: Feed.Item, _ what: Copied.What) -> Bool {
        copied == Copied(title: item.title, what: what)
    }

    /// What a row shows of the model for this item. Rows read these rather than
    /// the model, which they don't watch.
    func marks(for item: Feed.Item) -> ItemMarks {
        if let marks = itemMarks[item] { return marks }
        let marks = ItemMarks(for: item, in: self)
        itemMarks[item] = marks
        return marks
    }

    /// Brings every item's marks in step with the model. Called after a change
    /// to anything `ItemMarks` is made from.
    private func updateMarks() {
        for (item, marks) in itemMarks { marks.update(to: ItemMarks(for: item, in: self)) }
    }

    /// Copy prompt: the prompt's exact text, without the quotes drawn round it
    /// or the backticks that mark code, as the blog's Copy button does.
    func copyPrompt(_ item: Feed.Item) {
        copy(item.promptText, mark: Copied(title: item.title, what: .prompt))
    }

    /// Copy: the whole post, as `Feed.Item.copyText` sets it out.
    func copyPost(_ item: Feed.Item) {
        copy(item.copyText, mark: Copied(title: item.title, what: .post))
    }

    /// Copy link: the X post's address. Only from the right-click menu, which
    /// closes as it's chosen, so nothing needs to say it worked.
    func copyLink(_ item: Feed.Item) {
        copy(item.url.absoluteString, mark: nil)
    }

    /// Space in Cards: opens the card in front, as a click on it does. List
    /// has no card in front, and ⌘1–⌘9 open its items.
    func openCardForKeyboard(keepingPanel: Bool) {
        guard mode == .expanded, viewMode == .cards, !isCovered, state.cards.indices.contains(state.cardIndex) else { return }
        DebugHooks.log("space opens card \(state.cardIndex + 1)")
        open(state.cards[state.cardIndex].item.url, keepingPanel: keepingPanel)
    }

    /// ⌘C: the whole post of the List item under the pointer, or of the card
    /// in front, as its Copy icon copies it. False when there's nothing to
    /// copy, so the key goes on.
    func copyForKeyboard() -> Bool {
        guard let item = keyboardItem else { return false }
        copyPost(item)
        return true
    }

    /// What ⌘C and ⌘D work on: the List item under the pointer, or the card in
    /// front. Nothing under a sheet that covers the day.
    private var keyboardItem: Feed.Item? {
        guard mode == .expanded, !isCovered else { return nil }
        if viewMode == .cards {
            return state.cards.indices.contains(state.cardIndex) ? state.cards[state.cardIndex].item : nil
        }
        return hoveredItem.flatMap(listItem(titled:))
    }

    /// The List item with this title: the day's, or while searching, a result's.
    private func listItem(titled title: String) -> Feed.Item? {
        if let results = searchResults { return results.first { $0.card.item.title == title }?.card.item }
        return day?.sections.lazy.flatMap(\.items).first { $0.title == title }
    }

    /// `item` as a card of its own day, for dragging it out: the day shown,
    /// or for a search result, the day it's from.
    func card(for item: Feed.Item) -> Card? {
        if let card = cards.first(where: { $0.item == item }) { return card }
        return searchResults?.first { $0.card.item == item }?.card
    }

    // MARK: Bookmarks

    /// Reads the saved bookmarks, once: the first time the day opens, not at launch.
    private func readBookmarks() {
        guard !hasReadBookmarks else { return }
        hasReadBookmarks = true
        guard let bookmarkStore else { return }
        let saved = bookmarkStore.load()
        if !saved.all.isEmpty { bookmarks = saved }
        DebugHooks.log("bookmarks read: \(saved.all.count)")
    }

    func isBookmarked(_ item: Feed.Item) -> Bool { bookmarks.contains(item) }

    /// Removed just now, its row still here with Undo.
    func isRemovedBookmark(_ item: Feed.Item) -> Bool {
        removedBookmarks.contains { $0.id == item.url }
    }

    /// The bookmark icon, ⌘D, the right-click menu, and Undo: bookmarks the
    /// item, or removes its bookmark, and saves it straight away. If it can't be
    /// saved it stays as it was, so the icon never says something that won't last.
    func toggleBookmark(_ item: Feed.Item) {
        readBookmarks()
        let before = (bookmarks, removedBookmarks)
        if let bookmark = bookmarks.remove(item) {
            if isSearching, searchScope == .bookmarks || day(of: item) == nil { removedBookmarks.append(bookmark) }
        } else if let index = removedBookmarks.firstIndex(where: { $0.id == item.url }) {
            bookmarks.add(removedBookmarks.remove(at: index))
        } else if let day = day(of: item), let card = day.cards.first(where: { $0.item.url == item.url }) {
            bookmarks.add(Bookmark(card, date: day.date, added: now()))
        } else {
            return
        }
        if let bookmarkStore, !bookmarkStore.save(bookmarks) {
            (bookmarks, removedBookmarks) = before
            NSSound.beep()
            NSLog("couldn't save the bookmarks")
        }
        DebugHooks.log("bookmarked \(isBookmarked(item)) count=\(bookmarks.all.count) removed=\(removedBookmarks.count)")
    }

    private func day(of item: Feed.Item) -> Feed.Day? {
        feed?.days.first { $0.sections.contains { $0.items.contains { $0.url == item.url } } }
    }

    /// ⌘D: bookmarks the List item under the pointer, or the card in front, or
    /// removes its bookmark. False when there's neither, so the key goes on.
    func bookmarkForKeyboard() -> Bool {
        guard let item = keyboardItem else { return false }
        toggleBookmark(item)
        return true
    }

    /// Bookmarks are what List shows.
    var isShowingBookmarks: Bool { isSearching && searchScope == .bookmarks }
    /// In Bookmarks with none kept, nor any just removed, whose rows stay for Undo.
    var hasNothingBookmarked: Bool { isShowingBookmarks && bookmarks.all.isEmpty && removedBookmarks.isEmpty }

    /// The bookmark button, B, or Bookmarks in the menu: all of them in List,
    /// from Cards too, with the caret in the field to search them.
    func showBookmarks() {
        guard feed != nil else { return }
        if mode != .expanded { expand() }
        guard mode == .expanded else { return }
        if !isShowingBookmarks {
            endSearch()
            let view = viewMode
            startSearch(in: .bookmarks)
            viewBeforeBookmarks = view
            scrollListToTop()
        } else {
            startSearch(in: .bookmarks)
        }
    }

    /// Nothing typed and no section chosen: the search is open, over the day as
    /// it was. Bookmarks always show something of their own.
    var isSearchBlank: Bool { isSearching && searchResults == nil }

    /// Esc while searching: back to the day, or if that's what List shows
    /// already, the day closes. The box is there either way, so a first Esc that
    /// only took the caret out of it looked like nothing had happened.
    func escapeSearch() {
        if isSearchBlank { collapse() } else { closeSearch() }
    }

    /// Esc in the field, "‹ Fri" and the bookmark button again: from Bookmarks,
    /// back to the day in the view it was in; from the news search, the day.
    func closeSearch() {
        // The switch to Cards ends the search once they're built, so the List
        // doesn't show the day for a moment on the way.
        if viewBeforeBookmarks == .cards { switchView(to: .cards) }
        // No switch to wait for: it was List, or hadn't left Cards yet
        if preparedView != .cards { endSearch() }
    }

    // MARK: Search the news

    /// What ⌘F finds for what's typed: every day in the feed and the older
    /// bookmarks, the closest match first. Nil until something is typed or a
    /// section chosen, when List shows the day as it is. In Bookmarks, only
    /// bookmarks, and all of them until then.
    var searchResults: [WeekSearch.Result]? {
        guard isSearching, let feed else { return nil }
        if let searchMemo, searchMemo.query == searchQuery, searchMemo.section == searchSection, searchMemo.feed == feed { return searchMemo.results }
        // Just opened: nothing to make ready yet
        if searchScope == .week, searchSection == nil, searchQuery.allSatisfy(\.isWhitespace) { return nil }
        if searchIndex?.feed != feed {
            // Ones just removed too, as their rows stay
            let shown = Bookmarks(bookmarks.all + removedBookmarks).all
            searchIndex = (feed, WeekSearch.Index(feed: feed, bookmarks: shown, scope: searchScope))
        }
        let results = searchIndex?.index.results(for: searchQuery, section: searchSection)
        searchMemo = (searchQuery, searchSection, feed, results)
        return results
    }

    /// The sections the search can be narrowed to: the feed's, or the bookmarks'.
    var searchSections: [WeekSearch.SectionChoice] {
        guard let feed else { return [] }
        return isShowingBookmarks ? WeekSearch.sections(of: bookmarks.all, in: feed) : WeekSearch.sections(in: feed)
    }

    /// The chosen section's colour, for its dot in the search field.
    var searchSectionMark: String? {
        guard let searchSection else { return nil }
        return feed?.days.lazy.flatMap(\.sections).first { $0.heading == searchSection }?.mark
            ?? bookmarks.all.first { $0.section.heading == searchSection }?.section.mark
    }

    /// Show more, at the end of a long list of results.
    func showMoreResults() {
        stepAfterExpand = nil
        resultLimit = searchScope.nextLimit(after: resultLimit)
        DebugHooks.log("showMore limit=\(resultLimit)")
    }

    /// Search the News from the menu: every day, from Bookmarks too.
    func searchTheNews() {
        if isShowingBookmarks { endSearch() }
        startSearch()
    }

    /// ⌘F, /, or a click on the search box: opens the search over List, from Cards
    /// too, with the caret in the box.
    /// Pressed again, it selects what's typed, and in Bookmarks stays there.
    func startSearch(in scope: WeekSearch.Scope = .week) {
        guard feed != nil else { return }
        if mode != .expanded { expand() }
        guard mode == .expanded else { return }
        closeCover()
        closeSheet()
        if viewMode != .list { switchView(to: .list) }
        if !isSearching {
            searchScope = scope
            resultLimit = scope.firstPage
            isSearching = true
            DebugHooks.log("search open \(scope)")
        }
        searchFocus += 1
    }

    func searchFieldMade(_ field: NSTextField) {
        searchFields.add(field)
        searchField = field
    }

    /// A field went away. If another is still up, it takes over the keys, and
    /// the caret after what's typed: without this, typing went nowhere.
    func searchFieldRemoved(_ field: NSTextField) {
        searchFields.remove(field)
        guard searchField === field else { return }
        // One still on its way into the window counts too: B in List makes the
        // Bookmarks field before the one it replaces goes
        searchField = searchFields.allObjects.first { $0.window != nil } ?? searchFields.allObjects.first
        guard isSearching, searchField != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isSearching, let field = self.searchField, let window = field.window else { return }
            field.stringValue = self.searchQuery
            window.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: (self.searchQuery as NSString).length, length: 0)
        }
    }

    /// What's typed, as it changes. The List goes back to its top for the new results.
    func setSearchQuery(_ query: String) {
        guard isSearching, query != searchQuery else { return }
        searchQuery = query
        searchChanged()
    }

    /// The search field's section menu: only this section, or nil for all of
    /// them. What's typed stays, and searches in it. Chosen before the search
    /// is open, it opens it.
    func setSearchSection(_ heading: String?) {
        if !isSearching, heading != nil { startSearch() }
        guard isSearching, heading != searchSection else { return }
        searchSection = heading
        searchChanged()
    }

    private func scrollListToTop() {
        listScrollTarget = nil
        guard let scroll = listScrollView else { return }
        scroll.contentView.setBoundsOrigin(.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func searchChanged() {
        stepAfterExpand = nil
        resultLimit = searchScope.firstPage
        scrollListToTop()
        DebugHooks.log("search \"\(searchQuery)\" section=\(searchSection ?? "all") results=\(searchResults.map { "\($0.count)" } ?? "day")")
    }

    /// Anything that leaves the search, or List: the day again.
    func endSearch() {
        guard isSearching else { return }
        isSearching = false
        searchQuery = ""
        searchSection = nil
        searchScope = .week
        stepAfterExpand = nil
        resultLimit = searchScope.firstPage
        removedBookmarks = []
        viewBeforeBookmarks = nil
        searchIndex = nil
        searchMemo = nil
        DebugHooks.log("search closed")
    }

    /// Return while searching: the result at the top of the List, where ↑ and ↓
    /// bring them, as a click on it would.
    func openSearchResultForKeyboard(keepingPanel: Bool) {
        guard mode == .expanded, viewMode == .list, !isCovered, let results = searchResults, !results.isEmpty else { return }
        let offset = (listScrollTarget ?? listScrollView?.contentView.bounds.origin.y) ?? 0
        let top = results.enumerated()
            .compactMap { index, result in listItemFrames[result.card.item.title].map { (index, $0) } }
            .filter { $0.1.maxY > offset + CGFloat(ListKeyScroll.margin) }
            .min { $0.1.minY < $1.1.minY }?.0 ?? 0
        DebugHooks.log("return opens result \(top + 1) of \(results.count)")
        open(results[top].card.item.url, keepingPanel: keepingPanel)
    }

    private func copy(_ text: String, mark: Copied?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        DebugHooks.log("copy \(mark.map { "\($0.what)" } ?? "link") chars=\(text.count)")
        guard let mark else { return }
        copied = mark
        copiedTimer?.cancel()
        copiedTimer = after(2) { $0.copied = nil }
    }

    /// Starts dragging `card` out of the notch, from the mouse drag being
    /// handled now, carrying `text`: by default the whole post, as its Copy
    /// icon copies it. Only from the pulled-down day, which stays open until the
    /// drag ends: nothing collapses it meanwhile, as no click lands outside.
    /// Returns false if no drag started.
    @discardableResult func beginDragOut(_ card: Card, text: String? = nil, from view: String) -> Bool {
        // Already on its way out, from the row under this Copy icon: carry what the icon copies.
        if let dragOut, let text, draggedItem == card.item {
            dragOut.replaceText(text)
            return true
        }
        guard mode == .expanded, dragOut == nil else { return false }
        let text = text ?? card.item.copyText
        guard let source = DragOut.begin(card, text: text,
                                         moved: { [weak self] point in self?.dragOutMoved(point) },
                                         ended: { [weak self] operation in self?.endDragOut(operation) }) else { return false }
        dragOut = source
        dragOutCount += 1
        draggedItem = card.item
        DebugHooks.log("drag-out began: card \(card.id + 1) (\(card.item.kind)) from \(view)")
        return true
    }

    private func endDragOut(_ operation: NSDragOperation) {
        DebugHooks.log("drag-out ended: \(operation.isEmpty ? "cancelled" : "dropped") (mode=\(mode))")
        dragOut = nil
        draggedItem = nil
    }

    var isDraggingOut: Bool { dragOut != nil }
    /// Where a story being dragged out is, on screen, as it moves and where it
    /// ends, for the panel to let a drop beside the shape through to what's under it.
    var dragOutMoved: (NSPoint) -> Void = { _ in }
    /// Drags out started so far, so a press can tell that one started during it
    /// (from a Copy icon inside it), even after the drag has ended.
    private(set) var dragOutCount = 0

    /// The pointer moved over the List, or the List scrolled under it: `point`
    /// in the List's own coordinates, nil once it's off the List.
    func pointerMovedInList(_ point: CGPoint?) {
        listPointer = point
        updateHoveredItem()
    }

    private func updateHoveredItem() {
        // With a menu open, the pointer is on the menu, not on the rows under
        // it: following it there redrew the panel, and with it the open menu,
        // on every row crossed. The hover catches up when the menu closes.
        guard !isMenuOpen else { return }
        // Under What's New or the shortcuts the rows are covered: none is hovered, until they close.
        let hit = isCovered ? nil : listPointer.flatMap { point in listItemFrames.first { $0.value.contains(point) }?.key }
        if hit != hoveredItem { hoveredItem = hit }
    }

    // MARK: Release schedule

    /// Applies the local 9:00 AM release gate to `rawFeed`, updates `waitingStatus`,
    /// pushes any newly released days into `state`, popping if one is due, and arms the release/midnight/idle timers.
    func popIfDue() {
        guard let rawFeed else { return }
        let currentNow = now()
        let currentCal = calendar()
        let snapshot = PopPolicy.releasedFeed(from: rawFeed, at: currentNow, calendar: currentCal)

        if waitingStatus != snapshot.waitingStatus {
            waitingStatus = snapshot.waitingStatus
            DebugHooks.log("waitingStatus=\(snapshot.waitingStatus?.label ?? "none") isYesterday=\(snapshot.waitingStatus?.isYesterday ?? false)")
        }

        let visibleCanPop = canPop() && isUserPresent
        if let visible = snapshot.visible {
            if state.feed != visible {
                mutate { $0.receive(visible, canPop: visibleCanPop) }
                // Items that have left the feed have no rows any more, unless
                // they're bookmarked, or were until just now.
                let shown = Set(visible.days.lazy.flatMap(\.sections).flatMap(\.items) + (bookmarks.all + removedBookmarks).map(\.item))
                itemMarks = itemMarks.filter { shown.contains($0.key) }
            } else {
                mutate { $0.popIfDue(canPop: visibleCanPop) }
            }
        }

        scheduleReleaseTimer(for: snapshot.nextRelease, from: currentNow)
        scheduleMidnightTimer(from: currentNow, calendar: currentCal)
    }

    private func scheduleReleaseTimer(for target: Date?, from currentNow: Date) {
        releaseTimer?.cancel()
        guard let target else { return }
        let delay = max(target.timeIntervalSince(currentNow), 0)
        DebugHooks.log("release held until \(target.formatted(.iso8601)) (\(Int(delay / 60)) min)")
        releaseTimer = after(delay) {
            $0.releaseTimer = nil
            $0.popIfDue()
        }
    }

    private func scheduleMidnightTimer(from currentNow: Date, calendar: Calendar) {
        midnightTimer?.cancel()
        guard let nextMidnight = PopPolicy.nextMidnight(after: currentNow, calendar: calendar) else { return }
        let delay = max(nextMidnight.timeIntervalSince(currentNow), 1)
        midnightTimer = after(delay) {
            $0.midnightTimer = nil
            $0.popIfDue()
        }
    }

    /// While a newly released day is waiting for an idle desk to wake up, re-check
    /// every 60 seconds (in addition to wake/unlock events) so sitting down at
    /// 9:02 AM fires promptly without burning CPU when nothing is pending.
    private func syncIdleRetry() {
        let needsIdleRetry = state.phase == .unreadPill(pendingPeek: true) && canPop() && !isUserPresent
        if !needsIdleRetry {
            idleRetryTimer?.cancel()
            idleRetryTimer = nil
            return
        }
        guard idleRetryTimer == nil else { return }
        DebugHooks.log("peek held while idle (idle=\(Int(Self.idleSeconds()))s); checking again in 60s")
        idleRetryTimer = after(60) {
            $0.idleRetryTimer = nil
            $0.popIfDue()
        }
    }

    /// Seconds since the last key press, click or pointer move. Needs no permission.
    static func idleSeconds() -> TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    // MARK: Private

    private func clearCopiedPrompt() {
        copiedTimer?.cancel()
        if copied != nil { copied = nil }
    }

    /// Runs `action` after `seconds`, unless cancelled. The continuous clock counts
    /// time asleep, so a Mac asleep past 9:00 AM catches up on wake.
    private func after(_ seconds: TimeInterval, _ action: @escaping @MainActor (NotchModel) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds), clock: .continuous)
            guard let self, !Task.isCancelled else { return }
            action(self)
        }
    }

    private func mutate(caller: String = #function, _ transition: (inout NotchState) -> [NotchState.Effect]) {
        let before = state.phase
        var next = state
        let effects = transition(&next)
        if next.mode != state.mode {
            willChangeMode?(next)
        }
        if next.mode != .hidden && isHiddenSettled {
            isHiddenSettled = false
        }
        let modeChanged = next.mode != state.mode
        state = next
        // After `state`, never before: storing it can lay the views out with the
        // old mode, and the new count would then be drawn ahead of the opening.
        if modeChanged && watchesOpening { watchedOpenings += 1 }
        if state.mode != .expanded {
            stepAfterExpand = nil
            closeCover()
        }
        if state.phase != before {
            DebugHooks.log("phase \(before) -> \(state.phase) (mode=\(state.mode)) from \(caller)")
        }
        for effect in effects {
            switch effect {
            case .markRead(let date):
                preferences.lastSeenDate = date
            case .markPeeked(let date):
                preferences.lastPeekedDate = date
            case .startPeekTimer:
                startPeekTimer()
            case .cancelPeekTimer:
                peekTimer?.cancel()
            case .openURL(let url, let inBackground):
                DebugHooks.log("open \(url.absoluteString)\(inBackground ? " in the background" : "")")
                if inBackground {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = false
                    willOpenInBackground?(url)
                    NSWorkspace.shared.open(url, configuration: configuration)
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        syncIdleRetry()
    }

    private func startPeekTimer() {
        peekTimer?.cancel()
        peekTimer = after(12) { model in
            model.peekTimer = nil
            model.mutate { $0.peekTimerFired(isPointerOverPanel: model.isPointerOverPanel()) }
        }
    }

    #if DEBUG
    /// `scripts/debug.sh whats-new-seen:<version>`
    func setLastSeenWhatsNew(_ version: String?) {
        preferences.lastSeenWhatsNew = version
        DebugHooks.log("lastSeenWhatsNew \(version ?? "none") -> \(whatsNewSheet.map { "\"\($0.heading)\"" } ?? "no notes")")
    }

    // MARK: Snapshots

    /// A model frozen in one state, for rendering snapshots.
    static func preview(
        feed: Feed,
        mode: NotchMode,
        viewMode: ViewMode,
        cardIndex: Int = 0,
        dayIndex: Int = 0,
        unread: Bool,
        copied: Bool = false,
        hovered: String? = nil,
        sheetOpen: Bool = false,
        waitingStatus: WaitingStatus? = nil,
        placement: Placement = .notch,
        draggedCard: Int? = nil,
        textSize: TextSize = .default,
        textSizeLimit: TextSize.Limit? = nil,
        whatsNew: WhatsNew.Sheet? = nil,
        shortcutsSheet: Bool = false,
        update: UpdateOffer? = nil,
        updateSheet: Bool = false,
        installStep: Updates.InstallStep? = nil,
        shortcutHints: Bool = false,
        search: String? = nil,
        searchSection: String? = nil,
        searchScope: WeekSearch.Scope = .week,
        bookmarks: [Bookmark] = [],
        removedBookmarks: [Bookmark] = []
    ) -> NotchModel {
        let defaults = UserDefaults(suiteName: "daily-preview")!
        defaults.removePersistentDomain(forName: "daily-preview")
        let preferences = Preferences(defaults: defaults)
        preferences.lastSeenDate = unread ? nil : feed.latest.date
        let model = NotchModel(preferences: preferences, client: nil)
        model.placement = placement
        model.textSize = textSize
        model.textSizeLimit = textSizeLimit
        model.state = NotchState.preview(feed: feed, mode: mode, cardIndex: cardIndex, dayIndex: dayIndex, unread: unread, sheetOpen: sheetOpen)
        model.viewMode = viewMode
        model.waitingStatus = waitingStatus
        model.hoveredItem = hovered
        if copied {
            // Cards: the card shown. List: the first prompt.
            let card = viewMode == .cards && model.cards.indices.contains(cardIndex) ? model.cards[cardIndex] : model.cards.first { $0.item.isPrompt }
            model.copied = card.map { Copied(title: $0.item.title, what: .prompt) }
        }
        if let draggedCard, model.cards.indices.contains(draggedCard) {
            model.draggedItem = model.cards[draggedCard].item
        }
        if let whatsNew { model.whatsNew = whatsNew }
        model.showsShortcutsSheet = shortcutsSheet
        if let update {
            let updates = Updates(preferences: preferences, today: { "" })
            updates.pretend(update, step: installStep)
            model.updates = updates
            model.showsUpdateSheet = updateSheet
        }
        if let search {
            model.isSearching = true
            model.searchQuery = search
            model.searchSection = searchSection
            model.searchScope = searchScope
            model.resultLimit = searchScope.firstPage
        }
        model.bookmarks = Bookmarks(bookmarks)
        model.removedBookmarks = removedBookmarks
        model.showShortcutHints(shortcutHints)
        return model
    }
    #endif
}

extension NSEvent.ModifierFlags {
    /// ⌥ and no other modifier: a click, Space or Return that opens a post then
    /// keeps the panel open. (⌘1–⌘9 take ⌥ as well as their ⌘.)
    var isOptionAlone: Bool {
        intersection([.command, .shift, .option, .control]) == .option
    }
}
