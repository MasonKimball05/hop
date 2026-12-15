import Foundation

// How the launcher guesses what you want next. docs/suggestions.md explains it with a
// worked example; keep the two in step.

/// What a guess can be based on. Each makes its own prediction, and they're mixed by how
/// far each is trusted.
public enum Clue: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case time, front, recent, overall

    static let startingTrust: [Clue: Double] = [.time: 0.25, .front: 0.4, .recent: 0.2, .overall: 0.15]

    public var title: String {
        switch self {
        case .time: "Time of day"
        case .front: "App in front"
        case .recent: "Apps just used"
        case .overall: "Use overall"
        }
    }
}

/// What's going on as the launcher opens.
public struct Moment: Sendable {
    public var date: Date
    /// The app in front, and the others used in the last 15 minutes, latest first.
    public var front: String?
    public var recent: [String]
    public var running: [String]
    /// The name of the focus session going on ("" for one without), or nil.
    public var focus: String?

    public init(date: Date = .now, front: String? = nil, recent: [String] = [], running: [String] = [], focus: String? = nil) {
        self.date = date
        self.focus = focus
        self.front = front
        self.recent = recent.filter { $0 != front }
        self.running = running.filter { $0 != front }
    }
}

/// The chance each clue gives each result of being wanted at a moment.
struct Prediction {
    /// Real observations behind each clue's prediction, by result.
    private(set) var counts: [Clue: [String: Double]]
    /// Made-up observations standing in until there are enough real ones.
    private(set) var pretend: [Clue: [String: Double]] = [:]
    private let sums: [Clue: Double]
    /// What's used in focus sessions like the one going on; nil outside one.
    let session: [String: Double]?

    /// How many observations the fallback is worth: a clue with this many of its own
    /// relies on them and on the fallback equally.
    static let caution = 5.0

    init(habits: Habits, moment: Moment, pretend: [Clue: [String: Double]] = [:], calendar: Calendar = .current) {
        var recent: [String: Double] = [:]
        for app in moment.recent.prefix(3) { recent.merge(habits.together[app] ?? [:], uniquingKeysWith: +) }
        let time = habits.times.keys.map { ($0, habits.around($0, at: moment.date, calendar: calendar)) }.filter { $0.1 > 0 }
        counts = [.time: Dictionary(uniqueKeysWithValues: time), .front: moment.front.flatMap { habits.together[$0] } ?? [:],
                  .recent: recent, .overall: habits.totals]
        self.pretend = pretend
        session = moment.focus.map(habits.during)
        sums = counts.merging(pretend) { $0.merging($1, uniquingKeysWith: +) }.mapValues { $0.values.reduce(0, +) }
    }

    /// Each clue's chance for a result: its share of what the clue has seen, blended with
    /// its share overall. With little seen the overall share decides; with a lot, the
    /// clue does. (Dirichlet smoothing, with the overall share as the prior.)
    func chances(of key: String) -> [Clue: Double] {
        func seen(_ clue: Clue) -> Double { (counts[clue]?[key] ?? 0) + (pretend[clue]?[key] ?? 0) }
        let overall = seen(.overall) / max(sums[.overall] ?? 0, 1)
        return Dictionary(uniqueKeysWithValues: Clue.allCases.map { clue in
            (clue, clue == .overall ? overall : (seen(clue) + Self.caution * overall) / ((sums[clue] ?? 0) + Self.caution))
        })
    }

    /// The chance going by what's used in focus sessions, smoothed the same way.
    func focusChance(of key: String) -> Double {
        let overall = chances(of: key)[.overall] ?? 0
        return ((session?[key] ?? 0) + Self.caution * overall) / ((session ?? [:]).values.reduce(0, +) + Self.caution)
    }

    /// All the clues mixed by how far each is trusted, and in a focus session, that mix
    /// with what's used in sessions.
    func chance(of key: String, trusting habits: Habits) -> Double {
        let each = chances(of: key)
        let mixed = Clue.allCases.reduce(0) { $0 + (habits.trust[$1] ?? 0) * (each[$1] ?? 0) }
        return session == nil ? mixed : (1 - habits.focusTrust) * mixed + habits.focusTrust * focusChance(of: key)
    }

    /// A clue's own part of that chance, leaving out the overall share it falls back on.
    func ownChance(_ clue: Clue, of key: String) -> Double {
        ((counts[clue]?[key] ?? 0) + (pretend[clue]?[key] ?? 0)) / ((sums[clue] ?? 0) + Self.caution)
    }
}

/// The results likely to be wanted now. All arithmetic on this Mac; nothing here asks
/// Claude.
public struct Suggestions: Equatable, Sendable {
    public var keys: [String] = []
    /// The app they go with, when that rather than the time of day brought them up.
    public var with: String?
    /// What's used in focus sessions did the most to bring them up.
    public var fromFocus = false
    /// Extra weight for these results in a typed search, small enough that a better
    /// match by name still wins.
    public var boosts: [String: Int] = [:]

    public static let limit = 6
    /// Leaves room for commands next to the apps.
    static let appLimit = 4
    /// Seen fewer times than this, it's not a habit yet.
    static let least = 2.0
    /// With this much seen alongside an app, the built-in guesses about it are gone.
    static let enough = 30.0
    /// What the built-in guesses count for at the start, in observations.
    static let guessStrength = 12.0

    public init() {}

    /// - Parameters:
    ///   - related: the groups set in Settings; these lead, and never fade.
    ///   - workflows: each installed app's workflow, for the ones that have one.
    ///   - available: results that can be shown now; others are left out.
    public init(habits: Habits, usage: UsageCounts, moment: Moment, related: RelatedApps = RelatedApps(),
                workflows: [String: AppWorkflow], available: Set<String>, calendar: Calendar = .current) {
        // Standing in for what hasn't been seen yet: what's been chosen in Hop before…
        var pretend: [Clue: [String: Double]] = [:]
        let chosen = Double(usage.counts.values.reduce(0, +))
        if chosen > 0 { pretend[.overall] = usage.counts.mapValues { Prediction.caution * Double($0) / chosen } }
        // …and what usually goes with the kind of work at hand.
        func guess(_ app: String, _ strength: Double) -> [String: Double] {
            guard let workflow = workflows[app] else { return [:] }
            let seen = (habits.together[app] ?? [:]).values.reduce(0, +)
            let left = Self.guessStrength * strength * max(0, 1 - seen / Self.enough)
            guard left > 0 else { return [:] }
            let others = workflows.filter { available.contains($0.key) && $0.key != moment.front }
            return workflow.usualCompany(among: others, used: habits.totals)
                .filter { available.contains($0.key) }.mapValues { $0 * left }
        }
        if let front = moment.front { pretend[.front] = guess(front, 1) }
        let behind = Self.workBehind(moment, workflows)
        if let behind { pretend[.recent] = guess(behind.app, behind.strength) }

        let prediction = Prediction(habits: habits, moment: moment, pretend: pretend, calendar: calendar)
        let candidates = Set(prediction.counts.values.flatMap(\.keys)).union(pretend.values.flatMap(\.keys)).union(usage.counts.keys)
            .union((prediction.session ?? [:]).keys)
            .intersection(available).subtracting(moment.front.map { [$0] } ?? [])
        var chances: [String: Double] = [:]
        for key in candidates {
            let guessed = (pretend[.front]?[key] ?? 0) + (pretend[.recent]?[key] ?? 0) > 0
            let seen = max(prediction.counts[.overall]?[key] ?? 0, prediction.counts[.front]?[key] ?? 0, prediction.session?[key] ?? 0, Double(usage.counts[key] ?? 0))
            guard guessed || seen >= Self.least else { continue }
            chances[key] = prediction.chance(of: key, trusting: habits)
        }
        let order = chances.filter { $0.value > 0.01 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)

        // What you said goes together comes first, the likeliest of it first.
        var because: String?
        for app in (moment.front.map { [$0] } ?? []) + moment.recent + moment.running {
            let more = related.others(with: app).filter { available.contains($0) && $0 != moment.front && !keys.contains($0) }
                .sorted { (chances[$0] ?? 0) != (chances[$1] ?? 0) ? (chances[$0] ?? 0) > (chances[$1] ?? 0) : $0 < $1 }
                .prefix(Self.appLimit - keys.count)
            if because == nil, !more.isEmpty { because = app }
            keys += more
        }
        var apps = keys.count { $0.hasPrefix("app:") }
        for key in order where keys.count < Self.limit && !keys.contains(key) {
            if key.hasPrefix("app:") {
                guard apps < Self.appLimit else { continue }
                apps += 1
            }
            keys.append(key)
        }

        // Named for an app only if that did more to bring these up than the hour did.
        func part(_ clue: Clue) -> Double {
            keys.reduce(0) { $0 + (habits.trust[clue] ?? 0) * prediction.ownChance(clue, of: $1) }
        }
        let parts: [(app: String?, part: Double)] = [(moment.front, part(.front)), (behind?.app ?? moment.recent.first, part(.recent)), (nil, part(.time))]
        with = because ?? parts.max { $0.part < $1.part }.flatMap { $0.part > 0 ? $0.app : nil }

        if because == nil, let session = prediction.session {
            let own = keys.reduce(0) { $0 + (session[$1] ?? 0) } / (session.values.reduce(0, +) + Prediction.caution)
            fromFocus = habits.focusTrust * own > (1 - habits.focusTrust) * (parts.map(\.part).max() ?? 0)
            if fromFocus { with = nil }
        }

        if let most = order.first.flatMap({ chances[$0] }) {
            boosts = Dictionary(uniqueKeysWithValues: order.map { ($0, Int((8 * chances[$0]! / most).rounded())) })
        }
    }

    /// The work going on behind the app in front: an app just used, else a coding app
    /// that's open. Browsers don't count, being part of everything.
    static func workBehind(_ moment: Moment, _ workflows: [String: AppWorkflow]) -> (app: String, strength: Double)? {
        if let app = moment.recent.first(where: { workflows[$0].map { $0.kind != .browsing } ?? false }) { return (app, 1) }
        if let app = moment.running.first(where: { workflows[$0]?.kind == .coding }) { return (app, 0.5) }
        return nil
    }
}
