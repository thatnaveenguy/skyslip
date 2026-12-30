import Foundation

/// A search that found nothing, spelled as the news spells it: "poteta" is
/// one letter away from "poteto". One wrong, missing, extra or swapped letter in
/// a word is forgiven. Words under four letters aren't guessed, as too many are
/// that close, nor are ones with digits: "Opus 4" isn't a typo of "Opus 5".
///
/// It knows nothing of ranking, sections or views (`WeekSearch` runs the search
/// again with what this returns), so another matcher could take its place.
enum TypoMatch {
    private static let shortest = 4
    /// The most spellings tried for one search.
    private static let limit = 3

    /// What `query` may have meant, the likeliest first, with the words that are
    /// spelled right as typed. Empty if every word is somewhere in `known`, or
    /// one that isn't has nothing close to it in `searched`.
    static func corrections(of query: SearchQuery, known: [[Unicode.Scalar]], searched: [[Unicode.Scalar]]) -> [String] {
        // "open-suorce" is two words here, to mend only the wrong one
        let words = query.words.flatMap { $0.split(separator: " ").map(Array.init) }
        var spellings: [(rank: Int, words: [[Unicode.Scalar]])] = [(0, [])]
        var isMended = false
        for word in words {
            var choices = [word]
            if !SearchQuery.isSmall(word), !known.contains(where: { !SearchMatch.spots(of: word, in: $0).isEmpty }) {
                choices = closest(to: word, in: searched)
                isMended = true
            }
            // In order of how unlikely the choices are together. Sorted by place
            // too, as `sort` can reorder equals.
            let next = spellings.flatMap { spelling in
                choices.enumerated().map { (rank: spelling.rank + $0.offset, words: spelling.words + [$0.element]) }
            }
            spellings = next.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.prefix(limit).map(\.element)
        }
        guard isMended else { return [] }
        return spellings.map { $0.words.map { String(String.UnicodeScalarView($0)) }.joined(separator: " ") }
    }

    /// The words in `texts` one typo from `typed`: those with the same first
    /// letter first, as people rarely miss that one; then a letter missed,
    /// doubled or swapped before a wrong one ("codx" is "codex" before "code");
    /// then the one the news has most.
    private static func closest(to typed: [Unicode.Scalar], in texts: [[Unicode.Scalar]]) -> [[Unicode.Scalar]] {
        // "@poteta" is "@poteto"
        guard let start = typed.firstIndex(where: isLetter), let end = typed.lastIndex(where: isLetter) else { return [] }
        let core = typed[start...end]
        guard core.count >= shortest, !core.contains(where: isDigit) else { return [] }
        var found: [ArraySlice<Unicode.Scalar>: (typo: Typo, count: Int)] = [:]
        for text in texts {
            for word in text.split(whereSeparator: { !isLetter($0) }) where word.count >= shortest {
                guard let typo = typo(from: core, to: word), !word.contains(where: isDigit) else { continue }
                found[word, default: (typo, 0)].count += 1
            }
        }
        func order(_ word: ArraySlice<Unicode.Scalar>, _ found: (typo: Typo, count: Int)) -> (Int, Int, Int, String) {
            (word.first == core.first ? 0 : 1, found.typo.rawValue, -found.count, String(String.UnicodeScalarView(word)))
        }
        return found.sorted { order($0.key, $0.value) < order($1.key, $1.value) }
            .prefix(limit).map { Array(typed[..<start]) + $0.key + typed[(end + 1)...] }
    }

    private enum Typo: Int { case slip, wrongLetter }

    /// The one typo that makes `a` of `b`, or nil if it takes more. What they
    /// share at the start and at the end has to be all but the typo.
    private static func typo(from a: ArraySlice<Unicode.Scalar>, to b: ArraySlice<Unicode.Scalar>) -> Typo? {
        guard abs(a.count - b.count) <= 1 else { return nil }
        let shorter = min(a.count, b.count)
        var head = 0, tail = 0
        while head < shorter, a[a.startIndex + head] == b[b.startIndex + head] { head += 1 }
        while tail < shorter - head, a[a.endIndex - 1 - tail] == b[b.endIndex - 1 - tail] { tail += 1 }
        if a.count != b.count { return head + tail == shorter ? .slip : nil }
        let i = a.startIndex + head, j = b.startIndex + head
        switch shorter - head - tail {
        case 1: return .wrongLetter
        case 2 where a[i] == b[j + 1] && a[i + 1] == b[j]: return .slip
        default: return nil
        }
    }

    /// Part of a word, or of an @handle such as "kevin_t_ngo".
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool { scalar == "_" || SearchText.isWord(scalar) }
    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.numericType != nil }
}
