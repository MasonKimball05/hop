import Foundation

/// Remembers how often each result is chosen, so the apps you actually use
/// rise to the top: after a few launches, "s" means Safari, not Shortcuts.
public struct UsageCounts: Sendable {
    public private(set) var counts: [String: Int]

    public init(_ counts: [String: Int] = [:]) {
        self.counts = counts
    }

    public mutating func record(_ key: String) {
        counts[key, default: 0] += 1
    }

    /// Grows with use but levels off (log scale), so a favorite is boosted
    /// without burying a much better text match.
    public func boost(_ key: String) -> Int {
        guard let n = counts[key], n > 0 else { return 0 }
        return Int((log2(Double(n) + 1) * 6).rounded())
    }
}

/// Fuzzy-matches named items against a query and orders them best first.
public enum Ranking {
    /// `extra` adds to a match's score: a little for what's likely wanted now.
    /// `otherNames` are ones an item is found by but never shows, for what people call it.
    public static func rank<T>(_ items: [T], query: String, name: (T) -> String, otherNames: (T) -> [String] = { _ in [] }, key: (T) -> String,
                               usage: UsageCounts, extra: [String: Int] = [:], limit: Int = 50) -> [T] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            // No query: most used first, then alphabetical.
            return Array(items.sorted {
                let (a, b) = (usage.boost(key($0)), usage.boost(key($1)))
                return a != b ? a > b : name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending
            }.prefix(limit))
        }
        var scored: [(item: T, score: Int)] = items.compactMap { item in
            let scores = [FuzzyMatcher.score(trimmed, in: name(item))] + otherNames(item).map { otherScore(trimmed, in: $0) }
            guard let s = scores.compactMap(\.self).max() else { return nil }
            return (item, s + usage.boost(key(item)) + (extra[key(item)] ?? 0))
        }
        // Nothing (or next to nothing) matched: try near misses, for a typo.
        if scored.count < 3 {
            let matched = Set(scored.map { key($0.item) })
            scored += items.compactMap { item in
                guard !matched.contains(key(item)), let s = ([name(item)] + otherNames(item)).compactMap({ FuzzyMatcher.typoScore(trimmed, in: $0) }).max() else { return nil }
                return (item, s + min(usage.boost(key(item)), 6))
            }
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : name($0.item) < name($1.item) }
            .prefix(limit)
            .map(\.item)
    }

    /// Only for the letters typed in a row (spaces and hyphens aside), not scattered
    /// through it: an item that turned up for a name it doesn't show would look like a
    /// mistake. And below the same match in a name that does show.
    private static func otherScore(_ query: String, in name: String) -> Int? {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let typed = plain(query)
        guard typed.count >= 2, plain(name).contains(typed) else { return nil }
        return FuzzyMatcher.score(typed, in: name).map { $0 - 10 }
    }
}
