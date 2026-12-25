import Foundation

/// How far down List's rows are built when there are many of them (a search of
/// the whole week), as heights from the top. Building one takes a few
/// milliseconds, so they're built as the List nears them.
public enum ListGrowth {
    /// The results built together, with the count over them: about a screen
    /// and a half. The rest come one by one.
    public static let first = 6

    /// Rows are always built this far, however fast the List is scrolling:
    /// half a screen below what shows, or further than its next frame goes at
    /// this speed (`step`, what the last one moved), so its end is never a
    /// missing row.
    public static func mustReach(visibleBottom: Double, viewport: Double, step: Double) -> Double {
        visibleBottom + max(viewport / 2, step * 1.25)
    }

    /// How long after the last keystroke the rows ahead start to be built:
    /// longer than between two keys, so typing on never pays for them.
    public static let pause: Double = 0.25

    /// Between one row ahead and the next, a frame: time for it to be drawn.
    public static let between: Double = 1 / 60

    /// Once typing pauses, and while scrolling, rows are built one by one until
    /// they reach this far: two screens below what shows.
    public static func shouldReach(visibleBottom: Double, viewport: Double) -> Double {
        visibleBottom + viewport * 2
    }

    /// How far a ↓ from `offset` needs rows: a screen below where it lands.
    /// Just that, so a held ↓ builds a row at a time.
    /// - Parameter stops: `ListKeyScroll.stops` with rows built down to the
    ///   bottom of what shows. A press goes no further than those.
    public static func keyReach(offset: Double, viewport: Double, stops: [Double]) -> Double {
        let landing = ListKeyScroll.target(from: offset, forward: true, stops: stops, viewport: viewport, maxOffset: .infinity)
        return (landing ?? offset) + viewport
    }
}
