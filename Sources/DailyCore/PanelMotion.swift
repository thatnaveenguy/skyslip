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

/// How long the app goes on hearing pointer moves once the pointer is off the
/// notch. Starting to listen costs about as much as a few moves do, so a
/// pointer going in and out keeps the app listening rather than starting it
/// each time. Counted in moves, not seconds: a pointer at rest costs nothing.
public struct HoverWatch: Equatable, Sendable {
    /// The moves away from the notch, in a row, before it stops.
    public static let limit = 5

    private var movesAway = 0

    public init() {}

    /// The pointer moved. False when it's been away long enough to stop.
    public mutating func staysOn(atNotch: Bool) -> Bool {
        movesAway = atNotch ? 0 : movesAway + 1
        return movesAway < Self.limit
    }
}

/// Whether macOS tells the app when the pointer comes to the notch (the
/// trigger), which not every macOS version or display is known to do. If it
/// didn't, hovering would silently stop working. So the app goes on hearing
/// every pointer move until it has seen the pointer come in from outside and
/// the trigger say so too. If the trigger then misses a visit, it does so
/// again. A visit wrongly taken for a miss costs those moves until the next
/// one, never the hovering.
public struct HoverProof: Equatable, Sendable {
    public private(set) var isProven = false

    /// The pointer has been seen outside: only from there can it come in.
    private var seenOutside = false
    /// It came in, and is still inside.
    private var cameIn = false
    /// The trigger said so, just before that or since.
    private var reported = false
    /// The last visit ended with no word from the trigger, which may yet come.
    private var missed = false

    public init() {}

    /// The pointer moved, and is clearly inside or outside.
    public mutating func pointerMoved(inside: Bool) {
        if inside {
            // Already there when first seen, it didn't come in.
            guard seenOutside else { return }
            cameIn = true
            missed = false
            if reported { isProven = true }
        } else {
            if cameIn && !reported {
                missed = true
                isProven = false
            }
            seenOutside = true
            cameIn = false
            reported = false
        }
    }

    /// The trigger said the pointer came in: just now, just before its move is
    /// seen, or late, about the visit that has just ended.
    public mutating func triggerReported() {
        reported = true
        guard cameIn || missed else { return }
        isProven = true
        missed = false
    }
}
