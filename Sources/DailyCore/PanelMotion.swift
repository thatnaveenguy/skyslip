/// The parts of how the panel moves that are plain arithmetic, kept here so
/// they can be tested. The animations themselves live with the views.
public enum PanelMotion {
    /// How far a card follows a drag past the first or last card, where there's
    /// nowhere to go: Apple's scroll-view rubber band. It follows a little over
    /// half the drag at first, then stiffens, and never goes past `limit`.
    public static func rubberBand(_ offset: Double, limit: Double = 120, stiffness: Double = 0.55) -> Double {
        let pulled = abs(offset)
        let travel = (1 - 1 / (pulled * stiffness / limit + 1)) * limit
        return offset < 0 ? -travel : travel
    }

    /// True when going from `old` to `new` makes the panel smaller: back to the
    /// pill or the notch. Closing uses a quicker spring than opening.
    public static func isClosing(from old: NotchMode?, to new: NotchMode) -> Bool {
        guard let old else { return false }
        return rank(new) < rank(old)
    }

    private static func rank(_ mode: NotchMode) -> Int {
        switch mode {
        case .hidden: 0
        case .pill: 1
        case .peek: 2
        case .expanded: 3
        }
    }
}

/// Whether the panel's animation finished, from looks at how far it has got.
/// SwiftUI's animation clock can fail to run, which leaves the views on the
/// animation's first frame, or part-way. Only two looks in a row with no
/// movement between them count as stalled: right after the views took long to
/// build, one look can come before the first frame.
public struct MotionWatch: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable { case arrived, unsure, stalled }

    /// The wait between looks: several frames, even at 30 a second.
    public static let interval: Double = 0.1
    /// Close enough to have finished: under a point of the panel's size.
    static let tolerance: Double = 0.001

    private var last: Double?

    public init() {}

    public mutating func look(at progress: Double, target: Double) -> Verdict {
        if abs(progress - target) < Self.tolerance { return .arrived }
        defer { last = progress }
        return progress == last ? .stalled : .unsure
    }
}

/// How long the pointer rests on the notch before the pill shows. A short
/// wait means sweeping the pointer along the menu bar past the notch doesn't
/// flash the pill; once it has shown, coming back soon after shows it at once,
/// as tooltips do.
public struct HoverDwell: Equatable, Sendable {
    /// The wait before the pill shows.
    public static let delay: Double = 0.15
    /// How long after the pointer leaves the pill it shows again at once.
    public static let grace: Double = 1

    /// When the pointer last left the pill, in seconds on any clock.
    public private(set) var leftAt: Double?

    public init() {}

    /// The wait before the pill shows for a pointer arriving at `now`.
    public func wait(at now: Double) -> Double {
        if let leftAt, now - leftAt < Self.grace { return 0 }
        return Self.delay
    }

    public mutating func pointerLeft(at now: Double) {
        leftAt = now
    }
}
