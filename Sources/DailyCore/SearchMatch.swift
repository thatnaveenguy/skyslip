import Foundation

/// Text as the search compares it: lowercase, without accents or the backticks
/// that mark code, and with any run of spaces, line breaks, hyphens and dashes
/// as one space, so "open source" finds "open-source".
struct SearchText {
    var scalars: [Unicode.Scalar] = []
    /// Where each scalar came from in the text, counted in its Unicode scalars.
    /// Empty unless asked for: only tinting what matched needs it.
    var origins: [Int] = []

    init(_ text: String, keepsOrigins: Bool = false) {
        scalars.reserveCapacity(text.utf8.count)
        func add(_ scalar: Unicode.Scalar, from offset: Int) {
            scalars.append(scalar)
            if keepsOrigins { origins.append(offset) }
        }
        for (offset, scalar) in text.unicodeScalars.enumerated() {
            switch scalar {
            case "a"..."z", "0"..."9": add(scalar, from: offset)
            case "A"..."Z": add(Unicode.Scalar(UInt8(scalar.value) + 32), from: offset)
            case "`": break
            case "‘", "’": add("'", from: offset)
            case "-", "\u{2010}"..."\u{2015}": if scalars.last != " " { add(" ", from: offset) }
            case _ where scalar.properties.isWhitespace: if scalars.last != " " { add(" ", from: offset) }
            case _ where scalar.isASCII: add(scalar, from: offset)
            case _ where scalar.properties.generalCategory == .nonspacingMark: break
            default:
                for folded in String(scalar).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars {
                    add(folded, from: offset)
                }
            }
        }
    }

    static func isWord(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "0"..."9", "A"..."Z": true
        case _ where scalar.isASCII: false
        default: scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }
    }
}

/// How well a search term sits where it was found, best first.
enum SearchFit: Int, Comparable {
    /// A word of its own, or its plural: "skill" in "agent skills".
    case whole
    /// The start of a longer word, as it is while someone's still typing.
    case start
    /// Inside a word: "art" in "start".
    case inside

    static func < (a: SearchFit, b: SearchFit) -> Bool { a.rawValue < b.rawValue }
}

/// What to tint in a result: the words that matched, or the whole phrase where
/// the item has it as typed.
public struct SearchHighlight: Equatable, Sendable {
    let terms: [[Unicode.Scalar]]

    /// The places to tint in `text`, in order and apart, counted in its Unicode
    /// scalars. Inside longer words only if the text has nothing better.
    public func ranges(in text: String) -> [Range<Int>] {
        let folded = SearchText(text, keepsOrigins: true)
        var spots: [(range: Range<Int>, fit: SearchFit)] = []
        for term in terms {
            for (start, fit) in SearchMatch.spots(of: term, in: folded.scalars) {
                var end = start + term.count
                // A plural's "s" too, so the tint doesn't stop short of it
                if fit == .whole, end < folded.scalars.count, folded.scalars[end] == "s" { end += 1 }
                spots.append((folded.origins[start]..<folded.origins[end - 1] + 1, fit))
            }
        }
        if spots.contains(where: { $0.fit < .inside }) { spots.removeAll { $0.fit == .inside } }
        var ranges: [Range<Int>] = []
        for spot in spots.map(\.range).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = ranges.last, spot.lowerBound < last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, spot.upperBound)
            } else {
                ranges.append(spot)
            }
        }
        return ranges
    }
}

/// What's typed in the search, ready to compare.
struct SearchQuery {
    /// Every word, in the order typed.
    let words: [[Unicode.Scalar]]
    /// The words an item has to have: all but the small ones ("for", "the"),
    /// unless there's nothing else.
    let needed: [[Unicode.Scalar]]

    private static let small = Set("a an and are as at by for from in is it of on or that the to with"
        .split(separator: " ").map { Array($0.unicodeScalars) })

    init(_ query: String) {
        words = query.split(whereSeparator: \.isWhitespace).map { word in
            var scalars = SearchText(String(word)).scalars[...]
            while scalars.first == " " { scalars.removeFirst() }
            while scalars.last == " " { scalars.removeLast() }
            return Array(scalars)
        }.filter { !$0.isEmpty }
        let big = words.filter { !Self.small.contains($0) }
        needed = big.isEmpty ? words : big
    }

    var isEmpty: Bool { words.isEmpty }

    static func isSmall(_ word: [Unicode.Scalar]) -> Bool { small.contains(word) }
}

/// How closely an item matches a search, closest first. The words together
/// come before some of them side by side, and that before the words apart; then
/// whole words before parts of words; then the headline and @handle before the
/// gist; then, for words apart, the nearer they are.
struct SearchMatch: Comparable {
    private enum Closeness: Int { case phrase, run, apart }
    private let closeness: Closeness
    private let fit: SearchFit
    /// 0 for the headline and @handle, 1 for the rest.
    private let field: Int
    /// Smaller is closer: how many words short of the phrase a run is, or how
    /// far apart the words are.
    private let spread: Int

    var isPhrase: Bool { closeness == .phrase }

    static func < (a: SearchMatch, b: SearchMatch) -> Bool {
        (a.closeness.rawValue, a.spreadOfRun, a.fit.rawValue, a.field, a.spread) < (b.closeness.rawValue, b.spreadOfRun, b.fit.rawValue, b.field, b.spread)
    }

    /// A longer run beats a shorter one before anything else is compared.
    private var spreadOfRun: Int { closeness == .run ? spread : 0 }

    /// Nil unless every needed word is in `head` or `rest`.
    init?(_ query: SearchQuery, head: [Unicode.Scalar], rest: [Unicode.Scalar]) {
        guard !query.isEmpty else { return nil }
        // Every word first: most items stop here
        var places: [(at: Int, word: Int)] = []
        var worst = SearchFit.whole
        var isAllInHead = true
        for (index, word) in query.needed.enumerated() {
            let inHead = Self.spots(of: word, in: head), inRest = Self.spots(of: word, in: rest)
            guard let best = (inHead + inRest).map(\.fit).min() else { return nil }
            worst = max(worst, best)
            if inHead.isEmpty { isAllInHead = false }
            places += inHead.map { ($0.at, index) } + inRest.map { ($0.at + head.count + 1, index) }
        }

        func find(_ words: ArraySlice<[Unicode.Scalar]>) -> (fit: SearchFit, field: Int)? {
            let phrase = Array(words.joined(separator: [" "]))
            let fits = [head, rest].map { Self.spots(of: phrase, in: $0).map(\.fit).min() }
            return fits.enumerated().compactMap { field, fit in fit.map { ($0, field) } }.min { ($0.0, $0.1) < ($1.0, $1.1) }
        }

        if let found = find(query.words[...]) {
            (closeness, fit, field, spread) = (.phrase, found.fit, found.field, 0)
            return
        }
        let count = query.words.count
        for length in stride(from: count - 1, to: 1, by: -1) {
            let runs = (0...(count - length)).map { query.words[$0..<($0 + length)] }
                .filter { !$0.allSatisfy(SearchQuery.isSmall) }
            if let found = runs.compactMap(find).min(by: { ($0.fit, $0.field) < ($1.fit, $1.field) }) {
                (closeness, fit, field, spread) = (.run, found.fit, found.field, count - length)
                return
            }
        }
        (closeness, fit, field, spread) = (.apart, worst, isAllInHead ? 0 : 1, Self.span(of: places, words: query.needed.count))
    }

    /// The fewest scalars from the first to the last of a set of places that has every word.
    private static func span(of places: [(at: Int, word: Int)], words: Int) -> Int {
        let places = places.sorted { $0.at < $1.at }
        var counts = Array(repeating: 0, count: words)
        var missing = words, first = 0, best = Int.max
        for place in places {
            if counts[place.word] == 0 { missing -= 1 }
            counts[place.word] += 1
            while missing == 0 {
                best = min(best, place.at - places[first].at)
                counts[places[first].word] -= 1
                if counts[places[first].word] == 0 { missing += 1 }
                first += 1
            }
        }
        return best
    }

    /// Every place `term` is in `text`, and how well it sits there.
    static func spots(of term: [Unicode.Scalar], in text: [Unicode.Scalar]) -> [(at: Int, fit: SearchFit)] {
        guard let first = term.first, let last = term.last, text.count >= term.count else { return [] }
        let startsWord = SearchText.isWord(first), endsWord = SearchText.isWord(last)
        func isWord(at index: Int) -> Bool { index >= 0 && index < text.count && SearchText.isWord(text[index]) }
        var spots: [(at: Int, fit: SearchFit)] = []
        for at in 0...(text.count - term.count) where text[at] == first {
            guard (1..<term.count).allSatisfy({ text[at + $0] == term[$0] }) else { continue }
            let end = at + term.count
            if startsWord, isWord(at: at - 1) {
                spots.append((at, .inside))
            } else if !endsWord || !isWord(at: end) || (text[end] == "s" && !isWord(at: end + 1)) {
                spots.append((at, .whole))
            } else {
                spots.append((at, .start))
            }
        }
        return spots
    }
}
