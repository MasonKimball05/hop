import Foundation

/// Your own ways to reach a launcher result, by the same key pins use ("app:…",
/// "sys:Left Half"): an alias to type ("ff"), a shortcut that works anywhere (⌃⌥←),
/// and a quick key, ⌥ and a letter while the launcher is open.
public struct Bindings: Codable, Equatable, Sendable {
    public static let defaultsKey = "bindings"

    /// alias → result key. One alias per result.
    public private(set) var aliases: [String: String] = [:]
    /// result key → shortcut that works anywhere.
    public private(set) var shortcuts: [String: Shortcut] = [:]
    /// letter or digit → result key.
    public private(set) var quickKeys: [String: String] = [:]

    public init() {}

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case notAllowed(String)
        case taken(by: String)

        public var description: String {
            switch self {
            case .notAllowed(let why): why
            case .taken(let key): "Already used for \(key)"
            }
        }
    }

    // MARK: Aliases

    /// Words the launcher already reads specially; an alias can't be one of them.
    public static let reservedWords: Set<String> = ["f", "ask", "task", "focus", "check", "port", "ports", "repo", "repos", "g"]

    /// Lowercased, without spaces around it; nil if it isn't usable as an alias.
    public static func normalizedAlias(_ text: String) -> String? {
        let alias = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard (1...24).contains(alias.count), !alias.contains(where: \.isWhitespace) else { return nil }
        return alias
    }

    public func alias(for key: String) -> String? { aliases.first { $0.value == key }?.key }

    public func key(forAlias text: String) -> String? {
        Self.normalizedAlias(text).flatMap { aliases[$0] }
    }

    /// Sets (or with nil, removes) the result's alias. `otherKeywords` are the
    /// quicklink and extension keywords, which would otherwise be shadowed.
    public mutating func setAlias(_ text: String?, for key: String, otherKeywords: Set<String> = []) throws(Problem) {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            aliases = aliases.filter { $0.value != key }
            return
        }
        guard let alias = Self.normalizedAlias(text) else { throw .notAllowed("An alias is one word, up to 24 characters") }
        guard !Self.reservedWords.contains(alias), !otherKeywords.contains(alias) else {
            throw .notAllowed("\u{201C}\(alias)\u{201D} already means something in Hop")
        }
        if let other = aliases[alias], other != key { throw .taken(by: other) }
        aliases = aliases.filter { $0.value != key }
        aliases[alias] = key
    }

    // MARK: Shortcuts

    public func shortcut(for key: String) -> Shortcut? { shortcuts[key] }

    /// Sets (or with nil, removes) the shortcut. `hopShortcuts` are Hop's own (Open
    /// Hop, Ask Claude…), which it can't share.
    public mutating func setShortcut(_ shortcut: Shortcut?, for key: String, hopShortcuts: [Shortcut] = []) throws(Problem) {
        guard let shortcut else {
            shortcuts[key] = nil
            return
        }
        guard shortcut.modifiers & (Shortcut.control | Shortcut.option | Shortcut.command) != 0 || shortcut.isFunctionKey else {
            throw .notAllowed("Include \u{2303}, \u{2325} or \u{2318} (or use a function key)")
        }
        if hopShortcuts.contains(shortcut) { throw .notAllowed("\(shortcut.display) is one of Hop\u{2019}s own shortcuts") }
        if let other = shortcuts.first(where: { $0.value == shortcut && $0.key != key })?.key { throw .taken(by: other) }
        shortcuts[key] = shortcut
    }

    // MARK: Quick keys

    public func quickKey(for key: String) -> String? { quickKeys.first { $0.value == key }?.key }

    public func key(forQuickKey letter: String) -> String? { quickKeys[letter.lowercased()] }

    public mutating func setQuickKey(_ letter: String?, for key: String) throws(Problem) {
        guard let letter else {
            quickKeys = quickKeys.filter { $0.value != key }
            return
        }
        let lower = letter.lowercased()
        guard lower.count == 1, let char = lower.first, char.isASCII, char.isLetter || char.isNumber else {
            throw .notAllowed("A quick key is one letter or digit")
        }
        if let other = quickKeys[lower], other != key { throw .taken(by: other) }
        quickKeys = quickKeys.filter { $0.value != key }
        quickKeys[lower] = key
    }

    // MARK: All of them

    /// Every result with an alias, shortcut or quick key.
    public var keys: Set<String> { Set(aliases.values).union(shortcuts.keys).union(quickKeys.values) }

    public mutating func removeAll(for key: String) {
        aliases = aliases.filter { $0.value != key }
        shortcuts[key] = nil
        quickKeys = quickKeys.filter { $0.value != key }
    }

    public static func load(from defaults: UserDefaults = .standard) -> Bindings {
        guard let data = defaults.data(forKey: defaultsKey), let bindings = try? JSONDecoder().decode(Bindings.self, from: data) else {
            return Bindings()
        }
        return bindings
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

extension Pins {
    /// Moves a pin up (-1) or down (+1) in the menu.
    public mutating func move(_ key: String, by offset: Int) {
        guard let from = keys.firstIndex(of: key) else { return }
        let to = min(max(from + offset, 0), keys.count - 1)
        guard to != from else { return }
        keys.remove(at: from)
        keys.insert(key, at: to)
    }
}

extension Shortcut {
    static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    static let namedKeys: [Int: String] = [
        49: "Space", 36: "\u{21A9}", 48: "\u{21E5}", 123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
    ]

    /// The shortcut for a key pressed: its code, Carbon modifiers, and the character
    /// it types without them (for the name shown).
    public static func pressed(keyCode: Int, modifiers: Int, characters: String?) -> Shortcut {
        let key = functionKeys[keyCode] ?? namedKeys[keyCode] ?? (characters ?? "?").uppercased()
        return Shortcut(keyCode: keyCode, modifiers: modifiers, key: key)
    }

    public var isFunctionKey: Bool { Self.functionKeys[keyCode] != nil }
}
