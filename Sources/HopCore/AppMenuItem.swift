import Foundation

/// A menu item in the app you're using, for Search Menus.
public struct AppMenuItem: Equatable, Sendable, Identifiable {
    /// Where it is: ["File", "Export As", "PDF…"].
    public let path: [String]
    public let isEnabled: Bool
    public let isChecked: Bool
    /// "⇧⌘S"
    public let shortcut: String?
    /// Its place in what was read, to find it again.
    public let id: Int

    public init(path: [String], isEnabled: Bool = true, isChecked: Bool = false, shortcut: String? = nil, id: Int) {
        self.path = path
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.shortcut = shortcut
        self.id = id
    }

    public var title: String { path.last ?? "" }
    public var place: String { path.dropLast().joined(separator: " \u{25B8} ") }

    /// Best first. Every word typed has to be in the item or the menus it's in, so
    /// "file export" works; a match in its own name comes before one in its menus.
    public static func matches(_ query: String, in items: [AppMenuItem], limit: Int = 60) -> [AppMenuItem] {
        let words = plain(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Array(items.filter(\.isEnabled).prefix(limit)) }
        let scored: [(item: AppMenuItem, score: Int)] = items.compactMap { item in
            let title = plain(item.title), whole = plain(item.path.joined(separator: " "))
            guard words.allSatisfy(whole.contains) else { return nil }
            var score = title == words.joined(separator: " ") ? 50 : 0
            for word in words {
                if title.hasPrefix(word) { score += 12 } else if title.contains(" " + word) { score += 8 } else if title.contains(word) { score += 4 }
            }
            return (item, score - item.path.count - (item.isEnabled ? 0 : 20))
        }
        return scored.sorted { ($0.score, $1.item.id) > ($1.score, $0.item.id) }.prefix(limit).map(\.item)
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "\u{2026}", with: "")
    }

    /// "⇧⌘S" from what Accessibility gives: the key, and flags where ⌘ is the one left
    /// out when it isn't used (1 shift, 2 option, 4 control, 8 no command).
    public static func shortcut(key: String?, flags: Int) -> String? {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty, key.unicodeScalars.allSatisfy({ $0.value >= 32 }) else { return nil }
        return (flags & 4 != 0 ? "\u{2303}" : "") + (flags & 2 != 0 ? "\u{2325}" : "") + (flags & 1 != 0 ? "\u{21E7}" : "")
            + (flags & 8 == 0 ? "\u{2318}" : "") + key.uppercased()
    }
}
