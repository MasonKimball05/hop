import Foundation

/// What Hop has learned about when you use each app, and what you use together, to put
/// the likely ones first. It holds counts by hour and by pair, never a list of what was
/// opened when, and they fade, so it follows what you do now.
public struct Habits: Codable, Equatable, Sendable {
    /// Times each result was used, by slot: the hour, plus 24 at weekends.
    public private(set) var times: [String: [Int: Double]] = [:]
    /// What's used alongside what: an app, then each result used with it.
    public private(set) var together: [String: [String: Double]] = [:]
    /// How far each clue is trusted, adding up to 1; learned from how well each has
    /// foreseen what was opened.
    public private(set) var trust: [Clue: Double] = Clue.startingTrust
    /// What's used during focus sessions, by the session's name.
    public private(set) var focused: [String: [String: Double]] = [:]
    /// During a session, how far what's used in sessions is trusted over the other clues
    /// together, 0 to 1; learned the same way.
    public private(set) var focusTrust = Self.startingFocusTrust
    static let startingFocusTrust = 0.4
    private var fadedAt: Date?

    /// Apps used lately and when each was last counted, so switching back and forth
    /// counts once. Not saved.
    private var lastUsed: [String: Date] = [:]
    private var countedTime: [String: Date] = [:]
    private var countedPair: [Pair: Date] = [:]

    private struct Pair: Hashable { let a: String, b: String }
    private enum CodingKeys: String, CodingKey { case times, together, trust, focused, focusTrust, fadedAt }

    /// Apps used within this long of each other are used together.
    static let stretch: TimeInterval = 15 * 60
    /// Counts halve over this long.
    static let halfLife: TimeInterval = 30 * 86400

    public init() {}

    /// Files from before 1.2 have nothing about focus sessions.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        times = try saved.decode([String: [Int: Double]].self, forKey: .times)
        together = try saved.decode([String: [String: Double]].self, forKey: .together)
        trust = try saved.decode([Clue: Double].self, forKey: .trust)
        focused = try saved.decodeIfPresent([String: [String: Double]].self, forKey: .focused) ?? [:]
        focusTrust = try saved.decodeIfPresent(Double.self, forKey: .focusTrust) ?? Self.startingFocusTrust
        fadedAt = try saved.decodeIfPresent(Date.self, forKey: .fadedAt)
    }

    public var isEmpty: Bool { times.isEmpty && together.isEmpty }

    /// Everything counted for each result, at any hour.
    var totals: [String: Double] { times.mapValues { $0.values.reduce(0, +) } }

    // MARK: Learning

    /// An app was in front long enough to count as used. `focus` is the name of the focus
    /// session going on, if there is one.
    public mutating func used(_ app: String, at date: Date, focus: String? = nil, calendar: Calendar = .current) {
        fade(to: date)
        lastUsed = lastUsed.filter { date.timeIntervalSince($0.value) < Self.stretch }
        countedPair = countedPair.filter { date.timeIntervalSince($0.value) < Self.stretch }
        let before = recent(at: date).filter { $0 != app }
        if isNew(app, at: date) {
            learnTrust(from: app, at: Moment(date: date, front: before.first, recent: Array(before.dropFirst()), focus: focus), calendar)
        }
        count(app, at: date, focus, calendar)
        for other in lastUsed.keys where other != app {
            let pair = other < app ? Pair(a: other, b: app) : Pair(a: app, b: other)
            guard countedPair[pair] == nil else { continue }
            countedPair[pair] = date
            together[app, default: [:]][other, default: 0] += 1
            together[other, default: [:]][app, default: 0] += 1
        }
        lastUsed[app] = date
    }

    /// A result was chosen in Hop while `app` was in front: a stronger sign than two
    /// apps merely being used in the same stretch.
    public mutating func chose(_ key: String, with app: String?, at date: Date, focus: String? = nil, calendar: Calendar = .current) {
        fade(to: date)
        if isNew(key, at: date) { learnTrust(from: key, at: Moment(date: date, front: app, recent: recent(at: date), focus: focus), calendar) }
        count(key, at: date, focus, calendar)
        if let app, app != key { together[app, default: [:]][key, default: 0] += 2 }
    }

    /// Not counted in the last ten minutes.
    private func isNew(_ key: String, at date: Date) -> Bool {
        countedTime[key].map { abs(date.timeIntervalSince($0)) >= 10 * 60 } ?? true
    }

    /// Bayes' rule on the clues themselves: each one's trust is multiplied by the chance
    /// it gave to what really happened, then they're scaled back to add up to 1. A little
    /// is shared out evenly each time, so a clue that's been wrong can win trust back.
    private mutating func learnTrust(from key: String, at moment: Moment, _ calendar: Calendar) {
        let prediction = Prediction(habits: self, moment: moment, calendar: calendar)
        let chances = prediction.chances(of: key)
        guard chances.values.contains(where: { $0 > 0 }) else { return } // new to all of them
        let scaled = Dictionary(uniqueKeysWithValues: Clue.allCases.map { ($0, (trust[$0] ?? 0) * max(chances[$0] ?? 0, 0.001)) })
        let sum = scaled.values.reduce(0, +), share = 0.03
        // The same between the session and the four together, before they change.
        if moment.focus != nil {
            let session = focusTrust * max(prediction.focusChance(of: key), 0.001), others = (1 - focusTrust) * sum
            focusTrust = (1 - share) * session / (session + others) + share / 2
        }
        trust = scaled.mapValues { (1 - share) * $0 / sum + share / Double(Clue.allCases.count) }
    }

    private mutating func count(_ key: String, at date: Date, _ focus: String?, _ calendar: Calendar) {
        guard isNew(key, at: date) else { return }
        countedTime[key] = date
        times[key, default: [:]][Self.slot(date, calendar), default: 0] += 1
        if let focus { focused[focus, default: [:]][key, default: 0] += 1 }
    }

    /// Apps used in the last 15 minutes, latest first.
    public func recent(at date: Date) -> [String] {
        lastUsed.filter { (0..<Self.stretch).contains(date.timeIntervalSince($0.value)) }.sorted { $0.value > $1.value }.map(\.key)
    }

    static func slot(_ date: Date, _ calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) + (calendar.isDateInWeekend(date) ? 24 : 0)
    }

    /// Once a day at most, shrinks every count for the time passed and drops the ones
    /// that have all but gone.
    mutating func fade(to date: Date) {
        guard let last = fadedAt else { fadedAt = date; return }
        let passed = date.timeIntervalSince(last)
        guard passed >= 86400 else { return }
        fadedAt = date
        let keep = pow(0.5, passed / Self.halfLife)
        times = times.compactMapValues { Self.shrink($0, by: keep) }
        together = together.compactMapValues { Self.shrink($0, by: keep) }
        focused = focused.compactMapValues { Self.shrink($0, by: keep) }
    }

    private static func shrink<K>(_ counts: [K: Double], by keep: Double) -> [K: Double]? {
        let left = counts.mapValues { $0 * keep }.filter { $0.value >= 0.1 }
        return left.isEmpty ? nil : left
    }

    // MARK: Reading

    /// What's used in sessions with this name; other sessions count a quarter.
    func during(_ focus: String) -> [String: Double] {
        focused.reduce(into: [:]) { out, session in
            out.merge(session.value.mapValues { session.key == focus ? $0 : $0 / 4 }, uniquingKeysWith: +)
        }
    }

    /// How much a result is used around this hour. The hours either side count half, and
    /// the same hour on the other kind of day (weekday or weekend) a quarter.
    func around(_ key: String, at date: Date, calendar: Calendar = .current) -> Double {
        guard let counts = times[key] else { return 0 }
        let slot = Self.slot(date, calendar), hour = slot % 24, day = slot - hour
        func count(_ hour: Int, _ day: Int) -> Double { counts[(hour + 24) % 24 + day] ?? 0 }
        return count(hour, day) + (count(hour - 1, day) + count(hour + 1, day)) / 2 + count(hour, 24 - day) / 4
    }
}
