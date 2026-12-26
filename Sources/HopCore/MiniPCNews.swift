import Foundation

/// What's worth telling you about your mini PC, once each.
public struct MiniPCNews: Sendable {
    public struct Problem: Equatable, Sendable, Identifiable {
        public let id: String
        public let text: String
    }

    static let full = 0.9, hot = 90.0, again = 3600.0
    private var last: Set<String> = [], told: [String: Date] = [:], isFirst = true

    public init() {}

    public static func problems(_ pc: MiniPC) -> [Problem] {
        var found = pc.services.filter(\.hasFailed).map { Problem(id: "service:\($0.id)", text: "\($0.name) failed on \(pc.name)") }
        // One you stopped is only "stopped".
        found += pc.homebase.filter { ["crashed", "backoff"].contains($0.state) }.map { Problem(id: "homebase:\($0.name)", text: "\($0.displayName) crashed on \(pc.name)") }
        if let used = pc.diskUsed, used >= full { found.append(Problem(id: "disk", text: "\(pc.name)\u{2019}s disk is almost full")) }
        if let warm = pc.temperature, warm >= hot { found.append(Problem(id: "heat", text: "\(pc.name) is running hot, at \(Int(warm.rounded()))\u{00B0}C")) }
        if pc.needsRestart { found.append(Problem(id: "restart", text: "\(pc.name) needs a restart to finish updating")) }
        return found
    }

    /// What's new since the last look. The first only learns what's already so.
    public mutating func look(at pc: MiniPC, now: Date = .now) -> [Problem] {
        let found = Self.problems(pc), ids = Set(found.map(\.id))
        var tell: [Problem] = []
        for one in found where told[one.id] == nil {
            // A moment's heat isn't news: it has to be so twice in a row.
            if !isFirst, one.id == "heat", !last.contains(one.id) { continue }
            told[one.id] = now
            if !isFirst { tell.append(one) }
        }
        // One that comes and goes is told again only after a while.
        told = told.filter { ids.contains($0.key) || now.timeIntervalSince($0.value) < Self.again }
        (last, isFirst) = (ids, false)
        return tell
    }
}
