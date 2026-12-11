import Foundation

/// Scores how well a typed query matches a name, Raycast/Spotlight style:
/// "vsc" finds "Visual Studio Code", "term" finds "Terminal".
///
/// Every query character has to appear in the name, in order. Matches score
/// higher when they start the name or a word, run consecutively, or spell
/// the name's initials; shorter names win ties.
public enum FuzzyMatcher {
    /// Returns nil when the query doesn't match at all.
    public static func score(_ query: String, in candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let original = Array(candidate)
        let lower = Array(candidate.lowercased())
        guard original.count == lower.count else {
            // Lowercasing changed the length (rare: "İ"); fall back to a plain search.
            return candidate.lowercased().contains(String(q)) ? 1 : nil
        }

        var score = 0
        var qi = 0
        var previous = -2
        for i in lower.indices where qi < q.count {
            guard lower[i] == q[qi] else { continue }
            var points = 1
            if i == previous + 1 { points += 5 }
            if i == 0 {
                points += 10
            } else if isWordStart(original, i) {
                points += 8
            }
            score += points
            previous = i
            qi += 1
        }
        guard qi == q.count else { return nil }

        let lowerName = candidate.lowercased()
        let compactQuery = String(q)
        if lowerName.hasPrefix(compactQuery) { score += 25 }
        if initials(of: original).hasPrefix(compactQuery) { score += 30 }
        score -= original.count / 4
        return score
    }

    /// A near miss: "sfaari" or "safarj" for Safari, one letter swapped, wrong, extra
    /// or missing (two in longer words), at the start of the name or of one of its
    /// words. Scores far below any real match, so it only fills in when nothing
    /// matches better. Only for queries of four or more letters, where a slip is
    /// likelier than a different word.
    public static func typoScore(_ query: String, in candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard q.count >= 4, q.allSatisfy(\.isLetter) else { return nil }
        let allowed = q.count >= 8 ? 2 : 1
        let lower = candidate.lowercased()
        let words = lower.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." }).map(String.init)
        var best: Int?
        for start in [lower] + words {
            let chars = Array(start)
            // The query against the start of it, as long as the query give or take one.
            for length in max(1, q.count - 1)...(q.count + 1) where length <= chars.count {
                let d = distance(q, Array(chars.prefix(length)))
                if d <= allowed { best = min(best ?? d, d) }
            }
        }
        return best.map { 4 - $0 * 2 - candidate.count / 8 }
    }

    /// Edits to turn one into the other: a letter added, removed, changed, or two
    /// side by side swapped (optimal string alignment distance).
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }

    static func isWordStart(_ s: [Character], _ i: Int) -> Bool {
        let previous = s[i - 1]
        if previous == " " || previous == "-" || previous == "_" || previous == "." { return true }
        return previous.isLowercase && s[i].isUppercase // camelCase: "FaceTime" -> T
    }

    /// "Visual Studio Code" -> "vsc", "FaceTime" -> "ft".
    static func initials(of s: [Character]) -> String {
        var out = ""
        for i in s.indices where s[i].isLetter || s[i].isNumber {
            if i == 0 || isWordStart(s, i) { out.append(Character(s[i].lowercased())) }
        }
        return out
    }
}
