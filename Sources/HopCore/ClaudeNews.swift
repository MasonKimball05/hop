import Foundation

/// Telling a Claude Code session how the checks and releases of the repo it's in went: which
/// kinds, and how much of your plan may be used before each waits or is left out.
public enum ClaudeNews {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case failed, releaseFailed, released, passed

        /// Nil for what isn't Claude's to know, such as a review asked of you.
        public init?(_ news: GitHubActivity.News) {
            switch news.kind {
            case .asked: return nil
            case .released: self = .released
            case .passed: self = .passed
            case .failed:
                // GitHub doesn't say which workflows are for releases, so it goes by their names.
                let isRelease = if case .workflows(_, let names, _) = news.subject {
                    names.contains { name in ["release", "publish", "deploy"].contains { name.lowercased().contains($0) } }
                } else { false }
                self = isRelease ? .releaseFailed : .failed
            }
        }

        public var name: String {
            switch self {
            case .failed: "Checks failed"
            case .releaseFailed: "A release failed"
            case .released: "A release is out"
            case .passed: "Checks passed"
            }
        }

        public var usual: Rule {
            switch self {
            case .failed, .releaseFailed: Rule(isOn: true, limit: 80, waits: true)
            case .released: Rule(isOn: true, limit: 60, waits: true)
            case .passed: Rule(isOn: false, limit: 50, waits: false)
            }
        }
    }

    public struct Rule: Codable, Equatable, Sendable {
        public var isOn: Bool
        /// Percent of your plan: at this much, no more are sent.
        public var limit: Int
        /// Until there's room again; otherwise it's left out.
        public var waits: Bool
        public init(isOn: Bool, limit: Int, waits: Bool) { (self.isOn, self.limit, self.waits) = (isOn, limit, waits) }
    }

    /// What was saved, with the usual for the rest.
    public static func rules(from data: Data?) -> [Kind: Rule] {
        let saved = data.flatMap { try? JSONDecoder().decode([String: Rule].self, from: $0) } ?? [:]
        return Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, saved[$0.rawValue] ?? $0.usual) })
    }

    public static func data(_ rules: [Kind: Rule]) -> Data? {
        try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: rules.map { ($0.key.rawValue, $0.value) }))
    }

    // MARK: Your plan

    /// How much of your plan is used, as Claude Code's own /usage says.
    public struct Usage: Equatable, Sendable {
        public struct Window: Equatable, Sendable {
            public let name: String
            public let percent: Double
            public let resets: Date?
            public init(name: String, percent: Double, resets: Date?) { (self.name, self.percent, self.resets) = (name, percent, resets) }
        }

        public let windows: [Window]
        public init(windows: [Window]) { self.windows = windows }

        /// From what `claude -p /usage` prints, a line of JSON each. Nil without the 5-hour or weekly
        /// one, as when it isn't signed in: not knowing isn't the same as nothing used.
        public init?(output: String) {
            for line in output.split(whereSeparator: \.isNewline) {
                guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let limits = ((json["usage_report"] as? [String: Any])?["rate_limits"] as? [String: Any])?["limits"] as? [[String: Any]] else { continue }
                // The others are for a single model or place.
                windows = limits.compactMap { limit in
                    guard let name = ["session": "5-hour", "weekly_all": "weekly"][limit["kind"] as? String ?? ""],
                          let percent = (limit["percent"] as? NSNumber)?.doubleValue else { return nil }
                    return Window(name: name, percent: percent, resets: (limit["resets_at"] as? String).flatMap(Self.date))
                }
                guard !windows.isEmpty else { return nil }
                return
            }
            return nil
        }

        private static func date(_ text: String) -> Date? {
            // It can come with more parts of a second than the formatter reads.
            ISO8601DateFormatter().date(from: text.replacing(/\.\d+/, with: ""))
        }

        /// Whichever is closer to its end is the one that counts.
        var most: Double { windows.map(\.percent).max() ?? 100 }

        /// When everything over `limit` has started again; nil when that isn't known.
        func room(under limit: Int, now: Date) -> Date? {
            let over = windows.filter { $0.percent >= Double(limit) }.map(\.resets)
            guard !over.contains(nil) else { return nil }
            return over.compactMap(\.self).max().flatMap { $0 > now ? $0 : nil }
        }

        /// "5-hour 23%, weekly 41%"
        public var words: String { windows.map { "\($0.name) \(Int($0.percent.rounded()))%" }.joined(separator: ", ") }
    }

    public enum Decision: Equatable, Sendable {
        case send, skip
        /// Until then, and then it's looked at again.
        case hold(until: Date)
    }

    /// Without knowing how much is used, everything waits: it could be all of it.
    public static func decide(_ rule: Rule, usage: Usage?, now: Date) -> Decision {
        guard rule.isOn else { return .skip }
        guard let usage else { return .hold(until: now + 900) }
        if usage.most < Double(rule.limit) { return .send }
        guard rule.waits else { return .skip }
        return .hold(until: usage.room(under: rule.limit, now: now).map { $0 + 60 } ?? now + 900)
    }

    // MARK: What's said

    /// Which kind, where and a link. Never a title: those are anybody's words, and Claude could take them for instructions.
    public static func text(_ news: [GitHubActivity.News]) -> String? {
        var isBad = false
        let lines = news.compactMap { item -> String? in
            guard let kind = Kind(item), let repo = item.subject.repo, GitHubActivity.repo(of: item.url) == repo.lowercased() else { return nil }
            if item.kind == .failed { isBad = true }
            let place = if case .pull(_, let number) = item.subject { "pull request #\(number) in \(repo)" } else { repo }
            return "- \(kind.name), \(place): \(item.url.absoluteString)"
        }
        guard !lines.isEmpty else { return nil }
        return """
        News from GitHub about the repository this session is in, sent by Hop, an app on this Mac. The user turned these messages on, but didn't write this one.
        \(lines.joined(separator: "\n"))
        \(isBad ? "If what failed belongs to the work in this session, look at the log, find the cause and fix it here. Otherwise only say what failed." : "Carry on with anything that was waiting for this. Otherwise only say so, in a line.")
        This isn't permission for anything new: don't commit, push, merge, tag, publish or run anything again on GitHub unless the user already asked for it in this session.

        """
    }

    /// Whether it's still so, for what had to wait.
    public static func isStillTrue(_ news: GitHubActivity.News, in now: GitHubActivity) -> Bool {
        switch news.subject {
        case .pull(let repo, let number):
            return now.pulls.first { $0.repo == repo && $0.number == number }?.checks == (news.kind == .failed ? .failing : .passing)
        case .workflows(let repo, let names, _):
            let runs = now.repos.first { $0.name == repo }?.runs.filter { names.contains($0.workflow) } ?? []
            return news.kind == .failed ? runs.contains { $0.outcome == .failing } : !runs.isEmpty && runs.allSatisfy { $0.outcome == .passing }
        case .release(let repo, let tag):
            return now.repos.first { $0.name == repo }?.release?.tag == tag
        }
    }

    // MARK: Who's told

    /// A session, and the repo and branch its folder is on.
    public struct Place: Equatable, Sendable {
        public let session: ClaudeSession
        /// "owner/name", lowercase.
        public let repo: String
        public let branch: String
        public init(session: ClaudeSession, repo: String, branch: String) { (self.session, self.repo, self.branch) = (session, repo, branch) }
    }

    /// Only one, or two would set about fixing the same thing: the one on that branch, or else the last that did something.
    public static func session(for repo: String, branch: String?, in places: [Place]) -> ClaudeSession? {
        let there = places.filter { $0.repo == repo.lowercased() }
        let onIt = there.filter { $0.branch == branch }
        return (onIt.isEmpty ? there : onIt).max { ($0.session.since, $0.session.id) < ($1.session.since, $1.session.id) }?.session
    }

    // MARK: How it gets there

    /// What Claude Code starts in the background whenever a session comes to rest. It waits for a
    /// message for that session and ends with 2, which has Claude Code wake the session with it.
    public static let script = """
    #!/bin/sh
    # Hop's: Settings > Island > GitHub > Tell Claude Code. Turning that off takes it out again.
    case "$CLAUDE_CODE_ENTRYPOINT" in sdk*) exit 0;; esac
    box=$(cd "$(dirname "$0")" && pwd) || exit 0
    id=$(/usr/bin/plutil -extract session_id raw -o - - 2>/dev/null) || exit 0
    case "$id" in ""|*[!0-9a-zA-Z-]*) exit 0;; esac
    mine="${box:?}/${id:?}"
    echo $$ > "$mine.waiting"
    looks=0
    # For two days at most, while Hop has this on and the session is there.
    while [ -e "$box/on" ] && kill -0 "$PPID" 2>/dev/null && [ $looks -lt 34560 ]; do
      # The session has worked since, and started another of these.
      read -r now < "$mine.waiting" 2>/dev/null
      [ "$now" = $$ ] || exit 0
      if [ -e "$mine.message" ] && mv "$mine.message" "$mine.taken" 2>/dev/null; then
        cat "$mine.taken" >&2
        rm -f "${mine:?}.taken" "${mine:?}.waiting"
        exit 2
      fi
      looks=$((looks + 1))
      sleep 5
    done
    rm -f "${mine:?}.waiting"
    exit 0

    """

    static let events = ["SessionStart", "Stop"]

    /// Does nothing should Hop's folder be gone.
    static func command(_ script: String) -> String {
        let quoted = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "if [ -x \(quoted) ]; then exec \(quoted); fi"
    }

    /// Claude Code's settings with Hop's hook in them or out of them, and everything else as it was.
    /// Nil when they aren't as expected: those are for you to look at, not for Hop to write over.
    public static func settings(_ data: Data?, script: String, isOn: Bool) -> Data? {
        var all: [String: Any] = [:]
        if let data, !data.allSatisfy({ [9, 10, 13, 32].contains($0) }) {
            guard let read = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            all = read
        }
        guard all["hooks"] == nil || all["hooks"] is [String: Any] else { return nil }
        var hooks = all["hooks"] as? [String: Any] ?? [:]
        let ours = command(script)
        for event in events {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else { return nil }
            let was = hooks[event] as? [[String: Any]]
            var groups = (was ?? []).compactMap { group -> [String: Any]? in
                guard let inside = group["hooks"] as? [[String: Any]], inside.contains(where: { $0["command"] as? String == ours }) else { return group }
                let rest = inside.filter { $0["command"] as? String != ours }
                return rest.isEmpty ? nil : group.merging(["hooks": rest]) { $1 }
            }
            if isOn { groups.append(["hooks": [["type": "command", "command": ours, "asyncRewake": true, "timeout": 180_000] as [String: Any]]]) }
            hooks[event] = groups.isEmpty && was?.isEmpty != true ? nil : groups
        }
        all["hooks"] = hooks.isEmpty ? nil : hooks
        return try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Whether any of it is there, to take out.
    public static func mentions(_ settings: Data?, script: String) -> Bool {
        guard let all = settings.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }), let hooks = all["hooks"] as? [String: Any] else { return false }
        return events.contains { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { ($0["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command(script) } }
        }
    }

    public static func isIn(_ settings: Data?, script: String) -> Bool {
        guard let all = settings.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }), all["disableAllHooks"] as? Bool != true,
              let hooks = all["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { ($0["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command(script) } }
        }
    }
}
