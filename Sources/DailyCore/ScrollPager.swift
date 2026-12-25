import Foundation

/// Turns scroll events into page moves: one card per up-or-down swipe, like the
/// blog's snapping feed, and one day per sideways swipe, like ← and →.
///
/// A trackpad (or Magic Mouse) swipe is one gesture: it begins, changes while
/// the fingers move, ends when they lift, and then momentum keeps sending
/// events for a second or more. However long or hard the swipe, it moves one
/// card or one day. Momentum counts only for a quick flick that hadn't moved
/// before the fingers lifted. A swipe keeps to the direction it first moved in,
/// so a slightly diagonal swipe up never changes the day, and a sideways one
/// never flips a card.
///
/// A mouse wheel has no gestures: each turn moves one card (or one day, for a
/// sideways wheel or Shift-scroll), a short pause apart, so spinning it doesn't
/// fly through the day.
public struct ScrollPager: Sendable {
    public enum Move: Equatable, Sendable { case next, previous }
    public enum DayMove: Equatable, Sendable { case older, newer }

    public enum Page: Equatable, Sendable {
        case card(Move)
        case day(DayMove)
    }

    private enum Axis: Equatable, Sendable { case vertical, horizontal }

    public enum Phase: Equatable, Sendable {
        /// The fingers touched down: a new swipe.
        case began
        /// The fingers are moving.
        case changed
        /// The fingers lifted, or the swipe was cancelled.
        case ended
        /// Coasting after the fingers lifted.
        case momentum
        /// A mouse wheel, which has no phases.
        case wheel
    }

    /// How far a swipe goes before it moves a card, in points.
    public static let swipeDistance: Double = 28
    /// How far a sideways swipe goes before it changes the day, in points. A
    /// little further than a card: a new day is a bigger jump.
    public static let daySwipeDistance: Double = 40
    /// The pause between wheel moves, in seconds.
    public static let wheelPause: TimeInterval = 0.3

    private enum SwipeState: Equatable, Sendable {
        /// No active trackpad swipe.
        case idle
        /// Accumulating movement (or coasting from a quick flick) before the
        /// threshold. `axis` is nil until the swipe first moves.
        case tracking(axis: Axis?, distance: Double)
        /// This swipe already moved; ignore remaining movement and momentum.
        case moved
    }

    private var swipe: SwipeState = .idle
    private var lastWheelMove: TimeInterval = -.infinity

    public init() {}

    /// Clears any in-progress swipe or wheel cooldown (e.g. when leaving Cards).
    public mutating func reset() {
        swipe = .idle
        lastWheelMove = -.infinity
    }

    /// `deltaX` and `deltaY` are the scroll's movement as macOS reports it
    /// (`scrollingDeltaX/Y`): negative `deltaY` scrolls the content up, which
    /// brings the next card; positive `deltaX` pushes the content right, which
    /// brings the older day in from the left, as "‹ Sat" sits on the left.
    /// `time` is when it arrived, in seconds (any steady clock).
    public mutating func handle(phase: Phase, deltaX: Double, deltaY: Double, time: TimeInterval) -> Page? {
        switch phase {
        case .wheel:
            guard deltaX != 0 || deltaY != 0, time - lastWheelMove >= Self.wheelPause else { return nil }
            lastWheelMove = time
            return Self.page(axis: Self.axis(deltaX: deltaX, deltaY: deltaY), distance: abs(deltaX) > abs(deltaY) ? deltaX : deltaY)
        case .began:
            swipe = .tracking(axis: nil, distance: 0)
        case .changed, .ended, .momentum:
            break
        }
        guard case .tracking(var axis, let accumulated) = swipe else { return nil }
        if axis == nil, deltaX != 0 || deltaY != 0 { axis = Self.axis(deltaX: deltaX, deltaY: deltaY) }
        guard let axis else { return nil }
        let distance = accumulated + (axis == .horizontal ? deltaX : deltaY)
        let threshold = axis == .horizontal ? Self.daySwipeDistance : Self.swipeDistance
        guard abs(distance) > threshold else {
            swipe = .tracking(axis: axis, distance: distance)
            return nil
        }
        swipe = .moved
        return Self.page(axis: axis, distance: distance)
    }

    private static func axis(deltaX: Double, deltaY: Double) -> Axis {
        abs(deltaX) > abs(deltaY) ? .horizontal : .vertical
    }

    private static func page(axis: Axis, distance: Double) -> Page {
        switch axis {
        case .vertical: return .card(distance < 0 ? .next : .previous)
        case .horizontal: return .day(distance > 0 ? .older : .newer)
        }
    }
}
