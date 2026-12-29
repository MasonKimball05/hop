import Foundation

/// A notification seen on this Mac: one of macOS's banners as it came up, or one of Hop's
/// own. Kept only while Hop runs, never written down.
public struct RecentNotification: Equatable, Identifiable, Sendable {
    /// Where it came from: Hop's own say what they were about.
    public enum Source: Equatable, Sendable {
        case app(String)
        case claudeCode, askClaude, github, download, focus, battery, miniPC, umbra
    }

    /// What more is known about one of Hop's own, for what can be done with it.
    public enum About: Equatable, Sendable {
        case github(GitHubActivity.News.Kind, URL, GitHubActivity.Subject? = nil)
        case session(id: String, needsYou: Bool, folder: URL)
        /// One of Umbra's alerts, by its id.
        case terminal(id: String)
    }

    public let id: String
    public let source: Source
    public let about: About?
    /// A newer one about the same thing takes this one's place.
    public let thread: String?
    public var title: String
    public var subtitle: String?
    public var body: String?
    public let at: Date

    public init(id: String = UUID().uuidString, source: Source, title: String, subtitle: String? = nil, body: String? = nil, about: About? = nil, thread: String? = nil, at: Date = .now) {
        self.id = id
        self.source = source
        self.about = about
        self.thread = thread
        self.title = title
        self.subtitle = Self.text(subtitle)
        self.body = Self.text(body)
        self.at = at
    }

    /// From a banner as Accessibility reads it: its description starts with the app's
    /// name, then the title ("Messages, Sam, See you at 6"). Nil for one without words.
    public init?(banner id: String, description: String, title: String?, subtitle: String?, body: String?, at: Date = .now) {
        let title = Self.text(title), subtitle = Self.text(subtitle), body = Self.text(body)
        // The first of its parts that's there follows the app's name.
        let first = [title, subtitle, body].compactMap(\.self).first
        let app: String
        if let first, let range = description.range(of: ", " + first) {
            app = String(description[..<range.lowerBound])
        } else {
            app = description.components(separatedBy: ", ").first ?? ""
        }
        guard let heading = title ?? subtitle ?? body, !id.isEmpty else { return nil }
        let name = app.trimmingCharacters(in: .whitespaces)
        // Whatever leads becomes the title; the rest stays where it was.
        self.init(id: id, source: .app(name.isEmpty ? "Notification" : name), title: heading,
                  subtitle: title == nil ? nil : subtitle, body: title == nil && subtitle == nil ? nil : body, at: at)
    }

    /// Who sent it, for its row.
    public var sender: String {
        switch source {
        case .app(let name): name
        case .claudeCode: "Claude Code"
        case .askClaude: "Ask Claude"
        case .github: "GitHub"
        case .download: "Downloads"
        case .focus: "Focus"
        case .battery: "Battery"
        case .miniPC: "Mini PC"
        case .umbra: "Umbra"
        }
    }

    /// Every one from its sender.
    public var fromSender: NotificationRule {
        switch source {
        case .app(let name): .app(name)
        case .claudeCode: .claudeCode
        case .askClaude: .askClaude
        case .github: .github
        case .download: .download
        case .focus: .focus
        case .battery: .battery
        case .miniPC: .miniPC
        case .umbra: .umbra
        }
    }

    /// Only those like it, where its sender has more than one kind.
    public var ofItsKind: NotificationRule? {
        switch about {
        case .github(let kind, _, _): .githubKind(kind)
        case .session(_, let needsYou, _): needsYou ? .needsYou : .finished
        case .terminal, nil: nil
        }
    }

    public var isHops: Bool { if case .app = source { false } else { true } }

    /// Everything it said, for copying.
    public var text: String { [title, subtitle, body].compactMap(\.self).joined(separator: "\n") }

    /// "Now", "5 min", "2 hr", "Yesterday", then the date.
    public func age(now: Date = .now, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(at))
        if seconds < 60 { return "Now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min" }
        if calendar.isDate(at, inSameDayAs: now) { return "\(Int(seconds / 3600)) hr" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(at, inSameDayAs: yesterday) { return "Yesterday" }
        return at.formatted(.dateTime.month(.abbreviated).day())
    }

    private static func text(_ words: String?) -> String? {
        let trimmed = words?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Some of the notifications, by who sent them or what kind they are: which to clear, or
/// not to keep. `key` is what's saved: a name and a kind, never what one said.
public struct NotificationRule: Hashable, Identifiable, Sendable {
    public let key: String
    public var id: String { key }

    private init(_ key: String) { self.key = key }

    /// Nil for a key that isn't one, such as one from a later version of Hop.
    public init?(key: String) {
        guard key.hasPrefix(Self.appPrefix) ? key.count > Self.appPrefix.count : Self.names[key] != nil else { return nil }
        self.key = key
    }

    private static let appPrefix = "app:"
    public static func app(_ name: String) -> Self { Self(appPrefix + name) }
    public static let claudeCode = Self("claudeCode"), finished = Self("claudeCode.finished"), needsYou = Self("claudeCode.needsYou")
    public static let askClaude = Self("askClaude"), github = Self("github"), download = Self("download"), focus = Self("focus"), battery = Self("battery"), miniPC = Self("miniPC"), umbra = Self("umbra")
    public static func githubKind(_ kind: GitHubActivity.News.Kind) -> Self {
        switch kind {
        case .failed: Self("github.failed")
        case .asked: Self("github.asked")
        case .released: Self("github.released")
        case .passed: Self("github.passed")
        }
    }

    private static let names = [
        "claudeCode": "Claude Code", "claudeCode.finished": "Finished Sessions", "claudeCode.needsYou": "Sessions That Need You",
        "askClaude": "Ask Claude", "github": "GitHub", "github.failed": "Failed Checks", "github.asked": "Review Requests",
        "github.released": "Releases", "github.passed": "Passed Checks", "download": "Downloads", "focus": "Focus", "battery": "Battery", "miniPC": "Mini PC", "umbra": "Umbra",
    ]

    /// "Slack", "GitHub" or "Passed Checks"
    public var name: String { key.hasPrefix(Self.appPrefix) ? String(key.dropFirst(Self.appPrefix.count)) : Self.names[key] ?? key }

    /// Away from its sender: "GitHub: Passed Checks"
    public var fullName: String {
        guard !key.hasPrefix(Self.appPrefix), let dot = key.firstIndex(of: "."), let sender = Self.names[String(key[..<dot])] else { return name }
        return "\(sender): \(name)"
    }

    public func covers(_ item: RecentNotification) -> Bool { item.fromSender == self || item.ofItsKind == self }
}

/// The last notifications, newest first.
public struct NotificationLog: Equatable, Sendable {
    public static let most = 50
    /// Older than this goes.
    public static let keep: TimeInterval = 2 * 24 * 3600

    public private(set) var items: [RecentNotification] = []

    public init(_ items: [RecentNotification] = []) { self.items = items }

    /// False when it's one already here: a banner is seen again each time it changes, and
    /// again in Notification Center's list. One about the same thing as an older one, such as
    /// a pull request's next checks, takes its place. One that says the same as the last from the same
    /// sender within a few seconds counts as the same too.
    @discardableResult
    public mutating func add(_ new: RecentNotification) -> Bool {
        guard !items.contains(where: { $0.id == new.id }) else { return false }
        if let same = items.first(where: { $0.source == new.source && $0.text == new.text }), abs(same.at.timeIntervalSince(new.at)) < 10 { return false }
        if let thread = new.thread { items.removeAll { $0.source == new.source && $0.thread == thread } }
        items.insert(new, at: 0)
        items.sort { $0.at > $1.at }
        if items.count > Self.most { items.removeLast(items.count - Self.most) }
        return true
    }

    public mutating func remove(_ id: String) { items.removeAll { $0.id == id } }
    public mutating func remove(_ rule: NotificationRule) { items.removeAll(where: rule.covers) }
    public mutating func clear() { items = [] }

    /// Takes out what said a Claude Code session needs you, once it doesn't: you've answered,
    /// or it's closed. False when there was none.
    public mutating func settle(waiting sessions: Set<String>) -> Bool {
        let before = items.count
        items.removeAll { if case .session(let id, true, _) = $0.about { !sessions.contains(id) } else { false } }
        return items.count != before
    }

    /// Takes out Umbra's alerts you've since looked at. False when there was none.
    public mutating func settle(terminals ids: Set<String>) -> Bool {
        let before = items.count
        items.removeAll { if case .terminal(let id) = $0.about { ids.contains(id) } else { false } }
        return items.count != before
    }

    /// Drops what's too old to be recent.
    public mutating func prune(now: Date = .now) { items.removeAll { now.timeIntervalSince($0.at) > Self.keep } }
}
