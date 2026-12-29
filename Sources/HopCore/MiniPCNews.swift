import Foundation

/// What's worth telling you about your mini PC, once each.
public struct MiniPCNews: Sendable {
    public struct Problem: Equatable, Sendable, Identifiable {
        public let id: String
        public let text: String
    }

    static let full = 0.9, hot = 90.0, again = 3600.0
    private var last: Set<String> = [], told: [String: Date] = [:], isFirst = true

    /// When it first didn't answer after it had, and whether you've been told.
    private var missing: Date?, isGone = false, name = ""

    public init() {}

    static let patience = 45.0

    /// It didn't answer. News the second time, a while after the first: one look can fail by itself.
    public mutating func missed(now: Date = .now) -> Problem? {
        // Never having answered, it may just not be set up.
        guard !name.isEmpty, !isGone else { return nil }
        guard let missing else { missing = now; return nil }
        guard now.timeIntervalSince(missing) >= Self.patience else { return nil }
        isGone = true
        return Problem(id: "offline", text: "\(name) went offline")
    }

    /// Whether it's worth asking again soon.
    public var isUnsure: Bool { missing != nil && !isGone }

    /// The Mac slept or lost its own network, so what it missed says nothing.
    public mutating func forgive() { missing = nil }

    private mutating func answered(_ pc: MiniPC) -> Problem? {
        let wasGone = isGone
        (missing, isGone, name) = (nil, false, pc.name.isEmpty ? "Your mini PC" : pc.name)
        return wasGone ? Problem(id: "back", text: "\(name) is back") : nil
    }

    public static func problems(_ pc: MiniPC) -> [Problem] {
        var found = pc.services.filter(\.hasFailed).map { Problem(id: "service:\($0.id)", text: "\($0.name) failed on \(pc.name)") }
        // One you stopped is only "stopped".
        found += pc.homebase.filter { ["crashed", "backoff"].contains($0.state) }.map { Problem(id: "homebase:\($0.name)", text: "\($0.displayName) crashed on \(pc.name)") }
        found += pc.homebase.filter { pc.backups[$0.name]?.problem != nil }.map { Problem(id: "backup:\($0.name)", text: "\($0.displayName) wasn\u{2019}t backed up on \(pc.name)") }
        if let used = pc.diskUsed, used >= full { found.append(Problem(id: "disk", text: "\(pc.name)\u{2019}s disk is almost full")) }
        if let warm = pc.temperature, warm >= hot { found.append(Problem(id: "heat", text: "\(pc.name) is running hot, at \(Int(warm.rounded()))\u{00B0}C")) }
        if pc.needsRestart { found.append(Problem(id: "restart", text: "\(pc.name) needs a restart to finish updating")) }
        return found
    }

    /// What's new since the last look. The first only learns what's already so.
    public mutating func look(at pc: MiniPC, now: Date = .now) -> [Problem] {
        let found = Self.problems(pc), ids = Set(found.map(\.id))
        var tell = [answered(pc)].compactMap(\.self)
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
