import Foundation

/// What's new in each version, shown once after Hop updates (and from the menu bar): read
/// from CHANGELOG.md, which comes with the app, so it's the same offline.
public enum WhatsNew {
    public struct Entry: Equatable, Sendable {
        public let version: String
        /// At a glance.
        public let items: [String]
        /// In more depth, by what it's about; older versions have none.
        public let sections: [Section]

        public init(version: String, items: [String], sections: [Section] = []) {
            (self.version, self.items, self.sections) = (version, items, sections)
        }
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public let name: String
        public let about: String?
        public let notes: [Note]
        public var id: String { name }

        /// Those of each kind there are, New first.
        public var groups: [(kind: Kind, notes: [String])] {
            Kind.allCases.map { kind in (kind, notes.filter { $0.kind == kind }.map(\.text)) }.filter { !$0.1.isEmpty }
        }
    }

    public enum Kind: String, CaseIterable, Sendable { case new = "New", changed = "Changed", fixed = "Fixed" }

    public struct Note: Equatable, Sendable {
        public let kind: Kind
        public let text: String
    }

    /// Reads CHANGELOG.md, whose top says how it's written.
    public static func entries(in text: String) -> [Entry] {
        var out: [Entry] = []
        var version: String?, items: [String] = [], sections: [Section] = []
        var name: String?, about = "", bullets: [String] = []
        var isBullet = false, isComment = false

        func endSection() {
            if let name {
                let notes = bullets.map { line in
                    let kind = Kind.allCases.first { line.hasPrefix($0.rawValue + ": ") }
                    return Note(kind: kind ?? .new, text: kind.map { String(line.dropFirst($0.rawValue.count + 2)) } ?? line)
                }
                sections.append(Section(name: name, about: about.isEmpty ? nil : about, notes: notes))
            } else { items = bullets }
            (name, about, bullets, isBullet) = (nil, "", [], false)
        }
        func endVersion() {
            endSection()
            if let version { out.append(Entry(version: version, items: items, sections: sections)) }
            (version, items, sections) = (nil, [], [])
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("<!--") { isComment = true }
            if isComment {
                if line.hasSuffix("-->") { isComment = false }
            } else if line.hasPrefix("### ") {
                endSection()
                name = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("## ") {
                endVersion()
                version = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                bullets.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                isBullet = true
            } else if line.isEmpty {
                isBullet = false
            } else if isBullet {
                bullets[bullets.count - 1] += " " + line
            } else if name != nil {
                about += (about.isEmpty ? "" : " ") + line
            }
        }
        endVersion()
        return out
    }

    /// The entries newer than `seen`, up to `current`, newest first. Nothing when
    /// nothing was seen before (a new install gets the welcome window instead).
    public static func entries(after seen: String?, upTo current: String, in entries: [Entry]) -> [Entry] {
        guard let seen, Updates.isNewer(current, than: seen) else { return [] }
        return entries.filter { Updates.isNewer($0.version, than: seen) && !Updates.isNewer($0.version, than: current) }
    }
}

/// Whether Spotlight still has ⌘Space, from the system's saved keyboard shortcuts
/// (com.apple.symbolichotkeys, "Show Spotlight search" is number 64). It's only saved
/// once someone changes it, so no entry means it's on, as macOS ships.
public enum SpotlightShortcut {
    public static let id = "64"

    public static func holdsCommandSpace(_ entry: [String: Any]?) -> Bool {
        guard let entry else { return true }
        if let enabled = entry["enabled"] as? Bool, !enabled { return false }
        if let enabled = entry["enabled"] as? Int, enabled == 0 { return false }
        guard let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [Int], parameters.count >= 3 else {
            return true
        }
        // Space is key code 49; 1048576 is ⌘ alone.
        return parameters[1] == 49 && parameters[2] == 1_048_576
    }
}
