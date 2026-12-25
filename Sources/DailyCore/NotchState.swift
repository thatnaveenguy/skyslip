import Foundation

/// What the notch is showing on screen.
public enum NotchMode: String, Equatable, Sendable {
    /// Nothing: the notch looks like a notch. (Hovering it shows the pill.)
    case hidden
    /// Small wings either side of the notch: today's sections and the count.
    case pill
    /// Once a day: today's top story, then back to the pill.
    case peek
    /// Pulled down: the whole day, as List or Cards.
    case expanded
}

/// The notch's state machine: why it is showing what it is showing, which day
/// and card are selected, and what side effects each transition requires.
///
/// Keeping this pure lets every transition (deferred full-screen peeks, hovered
/// vs. unread pills, pointer-held peeks, feed updates) be unit tested directly.
public struct NotchState: Equatable, Sendable {
    /// Why the notch is in its current visual mode.
    public enum Phase: Equatable, Sendable {
        /// No feed has been loaded yet.
        case empty
        /// Resting behind the notch.
        case hidden
        /// A read day shown transiently because the pointer is over the notch.
        case hoveredPill
        /// An unread day's sticky pill. `pendingPeek` is true when a pop was held
        /// back (e.g. full-screen space) and should fire once the notch is visible.
        case unreadPill(pendingPeek: Bool)
        /// Once-a-day top-story banner. `awaitingPointerLeave` turns true if the
        /// 12-second timer expired while the pointer was still over the panel.
        case peeking(awaitingPointerLeave: Bool)
        /// Pulled down: reading a day in List or Cards.
        case expanded
    }

    /// Side effects the host (`NotchModel`) carries out after a state transition.
    public enum Effect: Equatable, Sendable {
        case markRead(String)
        case markPeeked(String)
        case startPeekTimer
        case cancelPeekTimer
        case openURL(URL)
    }

    public private(set) var phase: Phase = .empty
    public private(set) var feed: Feed?
    public private(set) var dayIndex: Int = 0
    public private(set) var cardIndex: Int = 0
    /// A sheet over the card in front: "Show full prompt" (a long prompt's
    /// whole text) or "Show full story" (a story too long for its card, with
    /// every link). It belongs to that card: moving to another card or day, a new feed, or putting the day
    /// away closes it.
    public private(set) var isSheetOpen = false
    /// Which way the last card move went: 1 to the next card, -1 back. The next
    /// card comes up from below and the previous one back down from above.
    public private(set) var cardStep: Int = 1
    public private(set) var lastSeenDate: String?
    public private(set) var lastPeekedDate: String?

    public init(lastSeenDate: String? = nil, lastPeekedDate: String? = nil) {
        self.lastSeenDate = lastSeenDate
        self.lastPeekedDate = lastPeekedDate
    }

    public var mode: NotchMode {
        switch phase {
        case .empty, .hidden: .hidden
        case .hoveredPill, .unreadPill: .pill
        case .peeking: .peek
        case .expanded: .expanded
        }
    }

    public var isUnread: Bool {
        guard let feed else { return false }
        return PopPolicy.isUnread(feedDate: feed.latest.date, lastSeen: lastSeenDate)
    }

    /// The day being read when pulled down.
    public var day: Feed.Day? {
        guard let feed, feed.days.indices.contains(dayIndex) else { return feed?.latest }
        return feed.days[dayIndex]
    }

    public var cards: [Card] { day?.cards ?? [] }

    // MARK: Feed & visibility

    /// Applies a newly loaded feed, resetting or clamping selection, and pops if due.
    @discardableResult
    public mutating func receive(_ new: Feed, canPop: Bool) -> [Effect] {
        if new.latest.date != feed?.latest.date {
            // A new day arrived: start from it.
            dayIndex = 0
            cardIndex = 0
            cardStep = 1
        }
        if new != feed { isSheetOpen = false }
        feed = new
        clampSelection()
        if phase == .empty { phase = .hidden }
        return popIfDue(canPop: canPop)
    }

    /// Pops for a new day (once), or shows the pill while the day is unread.
    @discardableResult
    public mutating func popIfDue(canPop: Bool) -> [Effect] {
        guard let feed, phase != .expanded else { return [] }

        if PopPolicy.shouldPeek(feedDate: feed.latest.date, lastSeen: lastSeenDate, lastPeeked: lastPeekedDate) {
            guard canPop else {
                return transition(to: .unreadPill(pendingPeek: true))
            }
            lastPeekedDate = feed.latest.date
            var effects = transition(to: .peeking(awaitingPointerLeave: false))
            effects.append(.markPeeked(feed.latest.date))
            effects.append(.startPeekTimer)
            return effects
        }

        if case .peeking = phase {
            // Currently showing today's peek: let its timer or the user dismiss it.
            return []
        }

        if isUnread {
            return transition(to: .unreadPill(pendingPeek: false))
        }

        // Day is read: keep a hovered pill open, otherwise retire an unread pill to hidden.
        if case .unreadPill = phase {
            return transition(to: .hidden)
        }
        return []
    }

    // MARK: User & timer events

    @discardableResult
    public mutating func hoverNotch() -> [Effect] {
        guard phase == .hidden else { return [] }
        return transition(to: .hoveredPill)
    }

    @discardableResult
    public mutating func leavePill() -> [Effect] {
        guard phase == .hoveredPill else { return [] }
        return transition(to: .hidden)
    }

    @discardableResult
    public mutating func peekTimerFired(isPointerOverPanel: Bool) -> [Effect] {
        guard case .peeking = phase else { return [] }
        if isPointerOverPanel {
            // Still being read: collapse as soon as the pointer moves off.
            phase = .peeking(awaitingPointerLeave: true)
            return []
        }
        return collapse()
    }

    @discardableResult
    public mutating func leavePeek() -> [Effect] {
        guard phase == .peeking(awaitingPointerLeave: true) else { return [] }
        return collapse()
    }

    /// Pulls the day down. The notch is about today, so reopening starts there,
    /// wherever they'd paged back to, unless `day` says otherwise (the day being
    /// read aloud).
    @discardableResult
    public mutating func expand(day: Int = 0) -> [Effect] {
        guard let feed else { return [] }
        let day = feed.days.indices.contains(day) ? day : 0
        if dayIndex != day { show(day: day) }
        var effects = markRead()
        effects += transition(to: .expanded)
        return effects
    }

    @discardableResult
    public mutating func hideForToday() -> [Effect] {
        guard feed != nil else { return [] }
        var effects = markRead()
        effects += transition(to: .hidden)
        return effects
    }

    @discardableResult
    public mutating func collapse() -> [Effect] {
        guard let feed else { return [] }
        if isUnread {
            let pending = PopPolicy.shouldPeek(feedDate: feed.latest.date, lastSeen: lastSeenDate, lastPeeked: lastPeekedDate)
            return transition(to: .unreadPill(pendingPeek: pending))
        }
        return transition(to: .hidden)
    }

    @discardableResult
    public mutating func open(_ url: URL) -> [Effect] {
        guard url.isSafeHTTPS else { return [] }
        var effects = markRead()
        effects.append(.openURL(url))
        effects += transition(to: feed == nil ? .empty : .hidden)
        return effects
    }

    // MARK: Navigation

    /// Whether there's a next (1) or previous (-1) card to move to, for dimming the key hint.
    public func canMoveCard(by step: Int) -> Bool {
        cards.indices.contains(cardIndex + step)
    }

    /// Whether ← has an older day to show.
    public var hasOlderDay: Bool {
        feed?.older(than: dayIndex) != nil
    }

    /// Whether → has a newer day to show.
    public var hasNewerDay: Bool {
        feed?.newer(than: dayIndex) != nil
    }

    /// True if there was a card to move to.
    @discardableResult
    public mutating func moveCard(by step: Int) -> Bool {
        let next = cardIndex + step
        guard cards.indices.contains(next) else { return false }
        cardStep = step
        cardIndex = next
        isSheetOpen = false
        return true
    }

    /// Shows the card at `index` (the one being read aloud), coming from the
    /// direction it's in, as a move would.
    public mutating func showCard(_ index: Int) {
        guard cards.indices.contains(index), index != cardIndex else { return }
        cardStep = index > cardIndex ? 1 : -1
        cardIndex = index
        isSheetOpen = false
    }

    /// "Show full prompt" or "Show full story": only on the expanded day.
    public mutating func openSheet() {
        guard phase == .expanded, cards.indices.contains(cardIndex) else { return }
        isSheetOpen = true
    }

    /// The sheet's ×, or Esc.
    public mutating func closeSheet() {
        isSheetOpen = false
    }

    /// "‹ Sat"
    public mutating func showOlderDay() {
        if let index = feed?.older(than: dayIndex) { show(day: index) }
    }

    /// "Mon ›"
    public mutating func showNewerDay() {
        if let index = feed?.newer(than: dayIndex) { show(day: index) }
    }

    public mutating func showToday() {
        show(day: 0)
    }

    public mutating func show(day index: Int) {
        guard index != dayIndex else { return }
        dayIndex = index
        cardStep = 1
        cardIndex = 0
        isSheetOpen = false
        clampSelection()
    }

    // MARK: Snapshots

    /// A state frozen in one mode, for rendering snapshots.
    public static func preview(feed: Feed, mode: NotchMode, cardIndex: Int = 0, dayIndex: Int = 0, unread: Bool, sheetOpen: Bool = false) -> NotchState {
        let seen = unread ? nil : feed.latest.date
        var state = NotchState(lastSeenDate: seen, lastPeekedDate: seen)
        state.feed = feed
        state.dayIndex = dayIndex
        state.cardIndex = cardIndex
        state.clampSelection()
        switch mode {
        case .hidden: state.phase = .hidden
        case .pill: state.phase = unread ? .unreadPill(pendingPeek: false) : .hoveredPill
        case .peek: state.phase = .peeking(awaitingPointerLeave: false)
        case .expanded: state.phase = .expanded
        }
        if sheetOpen { state.openSheet() }
        return state
    }

    // MARK: Private

    private mutating func clampSelection() {
        guard let feed else {
            dayIndex = 0
            cardIndex = 0
            return
        }
        if !feed.days.indices.contains(dayIndex) {
            dayIndex = 0
            cardIndex = 0
            cardStep = 1
            return
        }
        let count = feed.days[dayIndex].cards.count
        cardIndex = count > 0 ? min(max(cardIndex, 0), count - 1) : 0
    }

    private mutating func markRead() -> [Effect] {
        guard let feed else { return [] }
        if (lastSeenDate ?? "") < feed.latest.date {
            lastSeenDate = feed.latest.date
            return [.markRead(feed.latest.date)]
        }
        return []
    }

    private mutating func transition(to next: Phase) -> [Effect] {
        let wasPeeking: Bool
        if case .peeking = phase { wasPeeking = true } else { wasPeeking = false }
        let isPeeking: Bool
        if case .peeking = next { isPeeking = true } else { isPeeking = false }
        phase = next
        if next != .expanded { isSheetOpen = false }
        return wasPeeking && !isPeeking ? [.cancelPeekTimer] : []
    }
}
