import Foundation

/// The focus sessions finished on this Mac, for adding up where the time went. Breaks,
/// cancelled sessions and ones under five minutes aren't in it.
public struct FocusLog: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let label: String?
        public let start: Date
        public let end: Date

        public init(label: String?, start: Date, end: Date) {
            self.label = label
            self.start = start
            self.end = end
        }

        /// Sessions are added up by this: "Calc" and "calc" are the same.
        var key: String { (label ?? "").lowercased() }
    }

    /// One label's time in a period.
    public struct Total: Equatable, Sendable {
        public let label: String?
        public let minutes: Int
        public let sessions: Int
    }

    public enum Period: CaseIterable, Sendable {
        case today, thisWeek, lastWeek

        public var title: String {
            switch self {
            case .today: "Today"
            case .thisWeek: "This week"
            case .lastWeek: "Last week"
            }
        }

        func dates(at now: Date, _ calendar: Calendar) -> DateInterval? {
            switch self {
            case .today: return calendar.dateInterval(of: .day, for: now)
            case .thisWeek: return calendar.dateInterval(of: .weekOfYear, for: now)
            case .lastWeek:
                return calendar.date(byAdding: .weekOfYear, value: -1, to: now).flatMap { calendar.dateInterval(of: .weekOfYear, for: $0) }
            }
        }
    }

    /// Kept this long.
    static let kept: TimeInterval = 366 * 86400

    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func add(_ entry: Entry) {
        guard entry.end.timeIntervalSince(entry.start) >= Focus.minimumLogged else { return }
        entries.removeAll { entry.end.timeIntervalSince($0.end) > Self.kept }
        entries.append(entry)
    }

    /// Each label's time in sessions that started in the period, the most first.
    public func totals(_ period: Period, at now: Date = .now, calendar: Calendar = .current) -> [Total] {
        Dictionary(grouping: entries(in: period, at: now, calendar), by: \.key).values.map { group in
            Total(label: group.last?.label, minutes: Int((group.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60).rounded()), sessions: group.count)
        }.sorted { ($1.minutes, $0.label ?? "") < ($0.minutes, $1.label ?? "") }
    }

    /// Takes out one label's sessions in a period, and gives them back for undo.
    public mutating func remove(_ label: String?, in period: Period, at now: Date = .now, calendar: Calendar = .current) -> [Entry] {
        let gone = entries(in: period, at: now, calendar).filter { $0.key == (label ?? "").lowercased() }
        entries.removeAll { gone.contains($0) }
        return gone
    }

    public mutating func putBack(_ gone: [Entry]) { entries = (entries + gone).sorted { $0.start < $1.start } }

    private func entries(in period: Period, at now: Date, _ calendar: Calendar) -> [Entry] {
        guard let dates = period.dates(at: now, calendar) else { return [] }
        // Not contains(), which counts the first moment of the next period too.
        return entries.filter { $0.start >= dates.start && $0.start < dates.end }
    }
}
