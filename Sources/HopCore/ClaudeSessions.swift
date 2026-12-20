import Foundation

/// The Claude Code sessions open on this Mac, from the small status file it keeps for each
/// (~/.claude/sessions/<process>.json). Hop never opens the conversations, or the .key files
/// next to these. It isn't a documented format, so anything unexpected is just left out.
public struct ClaudeSession: Equatable, Identifiable, Sendable {
    public enum State: Sendable { case working, waiting, idle }

    public let process: Int32
    public let id: String
    public let title: String
    /// The folder it's in.
    public let folder: String
    public let location: URL
    public let state: State
    /// Opens this one in the Claude app, for those running in it.
    public let link: URL?
    /// Since when.
    public private(set) var since: Date

    public init?(json data: Data) {
        guard let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let process = (info["pid"] as? NSNumber)?.int32Value, process > 0,
              let id = info["sessionId"] as? String, let cwd = info["cwd"] as? String,
              // One started by a script has no status: nobody's waiting on it.
              let status = info["status"] as? String else { return nil }
        self.process = process
        self.id = id
        // The link Claude's own entries in Spotlight use. Only an id goes in it.
        link = (info["hostSessionId"] as? String).flatMap { host in
            let parts = host.split(separator: "_", maxSplits: 1)
            guard info["entrypoint"] as? String == "claude-desktop", parts.count == 2, parts[0] == "local", UUID(uuidString: String(parts[1])) != nil else { return nil }
            return URL(string: "claude://code/continue?session=\(host)")
        }
        location = URL(filePath: cwd, directoryHint: .isDirectory)
        folder = location.lastPathComponent
        title = (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder
        // Waiting has been read in Claude Code rather than seen: its file then says for what.
        state = status == "busy" ? .working : status == "waiting" || info["waitingFor"] is String ? .waiting : .idle
        let stamp = (info["statusUpdatedAt"] as? NSNumber ?? info["updatedAt"] as? NSNumber)?.doubleValue
        since = stamp.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast
    }

    /// "Working, 6 min", "Needs you", "Finished 2 h ago"; under a heading that says the
    /// first part, "6 min" and "2 h ago".
    public func words(now: Date, isUnderHeading: Bool = false) -> String {
        let minutes = max(Int(now.timeIntervalSince(since) / 60), 0)
        let length = minutes < 60 ? "\(minutes) min" : minutes < 60 * 24 ? "\(minutes / 60) h" : "\(minutes / 60 / 24) d"
        if isUnderHeading { return minutes < 1 ? "Just now" : state == .idle ? "\(length) ago" : length }
        return switch state {
        case .working: minutes < 1 ? "Working" : "Working, \(length)"
        case .waiting: "Needs you"
        case .idle: minutes < 1 ? "Finished just now" : "Finished \(length) ago"
        }
    }

    /// Those that need you first, then the working ones, then whichever changed last.
    public static func sorted(_ all: [ClaudeSession]) -> [ClaudeSession] {
        func rank(_ session: ClaudeSession) -> Int { session.state == .waiting ? 0 : session.state == .working ? 1 : 2 }
        return all.sorted { (rank($0), $1.since, $0.id) < (rank($1), $0.since, $1.id) }
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let state: State
        public let sessions: [ClaudeSession]
        public var id: State { state }
        public var name: String {
            switch state {
            case .waiting: "Needs you"
            case .working: "Working"
            case .idle: "Finished"
            }
        }
    }

    /// `all` by what they're doing, in the order they're sorted.
    public static func groups(_ all: [ClaudeSession]) -> [Group] {
        [State.waiting, .working, .idle].compactMap { state in
            let theirs = sorted(all).filter { $0.state == state }
            return theirs.isEmpty ? nil : Group(state: state, sessions: theirs)
        }
    }

    /// How many headings they're listed under: none when they're all doing the same.
    public static func headings(_ all: [ClaudeSession]) -> Int {
        let count = groups(all).count
        return count > 1 ? count : 0
    }

    /// `now`, with one that's still working since it started, should its file be written again.
    public static func carried(_ now: [ClaudeSession], from before: [ClaudeSession]) -> [ClaudeSession] {
        now.map { session in
            guard session.state == .working, let was = before.first(where: { $0.id == session.id }), was.state == .working else { return session }
            var session = session
            session.since = min(was.since, session.since)
            return session
        }
    }

    /// A turn shorter than this is one you were watching.
    public static let longTurn = 30.0

    /// Those that finished something, or now need you, since `before`.
    public static func news(from before: [ClaudeSession], to now: [ClaudeSession]) -> [ClaudeSession] {
        now.filter { session in
            guard session.state != .working, let was = before.first(where: { $0.id == session.id }), was.state == .working else { return false }
            return session.state == .waiting || session.since.timeIntervalSince(was.since) >= longTurn
        }
    }
}
