import Foundation

/// ↑ and ↓ in List move it one item at a time, as they move Cards one card at
/// a time, and in the same direction (`CardArrowKeys`). Each press brings the
/// next or previous item to the top. An item that starts a section brings its
/// section's label with it. An item taller than the List pages through itself
/// first, so no text is skipped.
public enum ListKeyScroll {
    /// Room left above an item brought to the top, so it doesn't sit flush
    /// against the List's edge.
    public static let margin: Double = 12

    /// What stays in view when a press pages through a tall item: the bottom
    /// of what was showing becomes the top, as Page Down does in Mac apps.
    public static let pageOverlap: Double = 48

    /// Where a press can stop, as scroll offsets from the top, in order: the
    /// List's top, each section's label, and each item that doesn't open a
    /// section (that one stops with its label).
    /// - Parameters:
    ///   - labelTops: the top of each section's label, in the List's own coordinates.
    ///   - itemTops: the top of each item, in the same coordinates.
    public static func stops(labelTops: [Double], itemTops: [Double]) -> [Double] {
        let marks = labelTops.map { ($0, true) } + itemTops.map { ($0, false) }
        var stops: [Double] = [0]
        var afterLabel = false
        for (top, isLabel) in marks.sorted(by: { $0.0 < $1.0 }) {
            if isLabel {
                stops.append(top)
            } else if !afterLabel {
                stops.append(top - margin)
            }
            afterLabel = isLabel
        }
        return Array(Set(stops.map { max(0, $0) })).sorted()
    }

    /// The offset a press moves to from `offset`, or nil if it's already at
    /// that end of the List.
    /// - Parameters:
    ///   - forward: true to bring later items up, false to go back.
    ///   - viewport: the List's visible height.
    ///   - maxOffset: the furthest the List scrolls, its end at the bottom.
    public static func target(from offset: Double, forward: Bool, stops: [Double], viewport: Double, maxOffset: Double) -> Double? {
        let page = max(viewport - pageOverlap, viewport / 2)
        var target: Double
        if forward {
            target = stops.first { $0 > offset + 0.5 } ?? maxOffset
            // The next stop is below what's showing: page down to it instead.
            if target - offset > page { target = offset + page }
            target = min(target, maxOffset)
            guard target > offset + 0.5 else { return nil }
        } else {
            let start = min(offset, maxOffset)
            target = stops.last { $0 < start - 0.5 } ?? 0
            // The previous stop is above what's showing: page up to it instead.
            if start - target > page { target = start - page }
            target = max(target, 0)
            guard target < start - 0.5 else { return nil }
        }
        return target
    }
}
