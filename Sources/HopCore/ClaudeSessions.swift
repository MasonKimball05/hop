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
    public let state: State
    /// Since when.
    public private(set) var since: Date

    public init?(json data: Data) {
        guard let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let process = (info["pid"] as? NSNumber)?.int32Value, process > 0,
              let id = info["sessionId"] as? String, let cwd = info["cwd"] as? String,
              // One started by a script has no status: nobody's waiting on it.
              let status = info["status"] as? String else { return nil }
        self.process = process
        self.id = id
        folder = URL(filePath: cwd).lastPathComponent
        title = (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder
        // Waiting has been read in Claude Code rather than seen: its file then says for what.
        state = status == "busy" ? .working : status == "waiting" || info["waitingFor"] is String ? .waiting : .idle
        let stamp = (info["statusUpdatedAt"] as? NSNumber ?? info["updatedAt"] as? NSNumber)?.doubleValue
        since = stamp.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast
    }

    /// "Working, 6 min", "Needs you", "Finished 2 h ago"
    public func words(now: Date) -> String {
        let minutes = max(Int(now.timeIntervalSince(since) / 60), 0)
        let length = minutes < 60 ? "\(minutes) min" : minutes < 60 * 24 ? "\(minutes / 60) h" : "\(minutes / 60 / 24) d"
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
