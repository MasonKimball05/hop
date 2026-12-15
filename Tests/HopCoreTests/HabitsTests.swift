import Foundation
import Testing
@testable import HopCore

@Suite struct HabitsTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// Monday 7 December 2026, plus days and hours.
    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: 7 + day, hour: hour, minute: minute))!
    }
    static let code = "app:/Applications/Visual Studio Code.app", charm = "app:/Applications/PyCharm.app"
    static let storm = "app:/Applications/WebStorm.app", hub = "app:/Applications/GitHub Desktop.app"
    static let terminal = "app:/System/Applications/Utilities/Terminal.app", mail = "app:/System/Applications/Mail.app"
    static let music = "app:/System/Applications/Music.app", safari = "app:/Applications/Safari.app"
    static let workflows: [String: AppWorkflow] = [
        code: AppWorkflow(.coding, .editor), charm: AppWorkflow(.coding, .editor), storm: AppWorkflow(.coding, .editor),
        hub: AppWorkflow(.coding, .git), terminal: AppWorkflow(.coding, .terminal), safari: AppWorkflow(.browsing),
    ]
    static let commands = ["Ask Claude", "Watch for Coding Errors", "Repos", "Ports", "Explain Selection"].map { "cmd:" + $0 }
    static let everything = Set([code, charm, storm, hub, terminal, mail, music, safari] + commands)

    private func suggest(_ habits: Habits = Habits(), usage: [String: Int] = [:], at moment: Moment, related: RelatedApps = RelatedApps(), available: Set<String> = everything) -> Suggestions {
        Suggestions(habits: habits, usage: UsageCounts(usage), moment: moment, related: related, workflows: Self.workflows, available: available, calendar: Self.utc)
    }

    @Test func codingSuggestsCodingThingsBeforeAnythingIsLearned() {
        let found = suggest(at: Moment(date: Self.at(0, 10), front: Self.code))
        #expect(found.with == Self.code)
        #expect(Set(found.keys) == [Self.hub, Self.charm, Self.terminal, Self.storm, "cmd:Ask Claude", "cmd:Watch for Coding Errors"])
        #expect(found.keys.first == Self.hub)
    }

    @Test func whatIsNotAvailableIsNotSuggested() {
        let found = suggest(at: Moment(date: Self.at(0, 10), front: Self.code), available: Self.everything.subtracting([Self.hub, "cmd:Ask Claude"]))
        #expect(!found.keys.contains(Self.hub) && !found.keys.contains("cmd:Ask Claude"))
    }

    @Test func midnightIsNextToElevenAtNight() {
        var habits = Habits()
        habits.used(Self.music, at: Self.at(0, 23), calendar: Self.utc)
        #expect(habits.around(Self.music, at: Self.at(1, 0), calendar: Self.utc) == 0.5)
    }

    @Test func switchingBackAndForthCountsOnce() {
        var habits = Habits()
        for minute in 0..<9 { habits.used(minute.isMultiple(of: 2) ? Self.code : Self.mail, at: Self.at(0, 10, minute), calendar: Self.utc) }
        #expect(habits.together[Self.code]?[Self.mail] == 1)
        #expect(habits.times[Self.code]?[10] == 1)
        #expect(habits.recent(at: Self.at(0, 10, 9)) == [Self.code, Self.mail])
        #expect(habits.recent(at: Self.at(0, 11)).isEmpty)
    }

    @Test func appsUsedFarApartAreNotTogether() {
        var habits = Habits()
        habits.used(Self.code, at: Self.at(0, 10), calendar: Self.utc)
        habits.used(Self.mail, at: Self.at(0, 11), calendar: Self.utc)
        #expect(habits.together.isEmpty)
    }

    @Test func habitsFadeAndGo() {
        var habits = Habits()
        habits.used(Self.mail, at: Self.at(0, 8), calendar: Self.utc)
        habits.fade(to: Self.at(30, 8))
        #expect(abs((habits.times[Self.mail]?[8] ?? 0) - 0.5) < 0.001)
        habits.fade(to: Self.at(150, 8))
        #expect(habits.isEmpty)
    }

    @Test func savesWithoutATimeline() throws {
        var habits = Habits()
        habits.used(Self.code, at: Self.at(0, 10), calendar: Self.utc)
        habits.used(Self.mail, at: Self.at(0, 10, 2), calendar: Self.utc)
        let data = try JSONEncoder().encode(habits)
        let saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(saved.keys) == ["times", "together", "trust", "focused", "focusTrust", "fadedAt"])
        let back = try JSONDecoder().decode(Habits.self, from: data)
        #expect(back.times == habits.times && back.together == habits.together && back.trust == habits.trust)
        #expect(back.recent(at: Self.at(0, 10, 3)).isEmpty)
    }

    @Test func aHabitNudgesASearchButABetterMatchStillWins() {
        let names = ["Safari", "Shortcuts", "Mail", "Gmail Notifier"]
        func top(_ query: String, _ extra: [String: Int]) -> String? {
            Ranking.rank(names, query: query, name: { $0 }, key: { $0 }, usage: UsageCounts(), extra: extra).first
        }
        #expect(top("s", ["Shortcuts": 8]) == "Shortcuts")
        #expect(top("mail", ["Gmail Notifier": 8]) == "Mail")
    }

    @Test func boostsStaySmall() {
        var habits = Habits()
        for day in 0..<25 { habits.chose(Self.mail, with: Self.code, at: Self.at(day, 9), calendar: Self.utc) }
        let found = suggest(habits, usage: [Self.mail: 500], at: Moment(date: Self.at(25, 9), front: Self.code))
        #expect(found.boosts.values.allSatisfy { (0...8).contains($0) })
        #expect(found.keys.count <= Suggestions.limit)
    }

    @Test func appsSayWhatTheyAreFor() {
        #expect(AppWorkflow(bundleID: "com.jetbrains.pycharm", category: nil) == AppWorkflow(.coding, .editor))
        #expect(AppWorkflow(bundleID: "com.jetbrains.toolbox", category: "public.app-category.developer-tools") == AppWorkflow(.coding))
        #expect(AppWorkflow(bundleID: "com.example.paint", category: "public.app-category.graphics-design")?.kind == .design)
        #expect(AppWorkflow(bundleID: "com.example.game", category: "public.app-category.games") == nil)
        #expect(AppWorkflow(bundleID: nil, category: nil) == nil)
    }

    @Test func aBrowserInFrontDoesNotHideTheCodingBehindIt() {
        let found = suggest(at: Moment(front: Self.safari, recent: [Self.code]))
        #expect(found.keys.contains(Self.hub) && found.keys.contains("cmd:Ask Claude"))
        #expect(suggest(at: Moment(front: Self.mail, running: [Self.code])).keys.contains("cmd:Watch for Coding Errors"))
        #expect(suggest(at: Moment(front: Self.safari)).keys == ["cmd:Ask Claude", "cmd:Explain Selection"])
    }

    @Test func nothingToGoOnSuggestsNothing() {
        #expect(suggest(at: Moment(front: Self.mail)) == Suggestions())
        #expect(suggest(usage: [Self.mail: 1], at: Moment()).keys.isEmpty)
        #expect(suggest(usage: [Self.mail: 4], at: Moment()).keys == [Self.mail])
    }

    @Test func learnsTheTimeOfDay() {
        var habits = Habits()
        for day in 0..<4 {
            habits.used(Self.mail, at: Self.at(day, 8), calendar: Self.utc)
            habits.used(Self.music, at: Self.at(day, 20), calendar: Self.utc)
        }
        #expect(suggest(habits, at: Moment(date: Self.at(4, 8))).keys.first == Self.mail)
        #expect(suggest(habits, at: Moment(date: Self.at(4, 20))).keys.first == Self.music)
        // An hour out still counts, half as much; Saturday morning isn't a weekday one.
        #expect(habits.around(Self.mail, at: Self.at(4, 9), calendar: Self.utc) > 1)
        #expect(habits.around(Self.mail, at: Self.at(5, 8), calendar: Self.utc) < 1.1)
    }

    /// The built-in guesses go completely, even the commands.
    @Test func builtInGuessesFadeToNothing() {
        var habits = Habits()
        func guesses() -> Set<String> {
            let seen = Set(habits.times.keys)
            return Set(suggest(habits, at: Moment(date: Self.at(0, 10), front: Self.code)).keys).subtracting(seen)
        }
        #expect(guesses().count == 6)
        for day in 0..<40 {
            habits.used(Self.code, at: Self.at(day, 10), calendar: Self.utc)
            habits.used(Self.music, at: Self.at(day, 10, 5), calendar: Self.utc)
            habits.used(Self.mail, at: Self.at(day, 10, 9), calendar: Self.utc)
        }
        #expect(habits.together[Self.code]!.values.reduce(0, +) > Suggestions.enough)
        #expect(guesses().isEmpty)
        let found = suggest(habits, at: Moment(date: Self.at(0, 10), front: Self.code))
        #expect(Set(found.keys) == [Self.music, Self.mail] && found.with == Self.code)
    }

    @Test func choicesInHopAreLearnedWithTheAppInFront() {
        var habits = Habits()
        habits.chose("cmd:Ports", with: Self.mail, at: Self.at(0, 9), calendar: Self.utc)
        let found = suggest(habits, at: Moment(date: Self.at(0, 22), front: Self.mail))
        #expect(found.keys == ["cmd:Ports"] && found.with == Self.mail)
    }

    @Test func everyChanceIsAShareOfOne() {
        var habits = Habits()
        for day in 0..<10 {
            for (index, app) in [Self.code, Self.hub, Self.mail].enumerated() { habits.used(app, at: Self.at(day, 9, index * 3), calendar: Self.utc) }
        }
        let prediction = Prediction(habits: habits, moment: Moment(date: Self.at(3, 9), front: Self.code, recent: [Self.mail]), calendar: Self.utc)
        for clue in Clue.allCases {
            let sum = habits.times.keys.reduce(0) { $0 + (prediction.chances(of: $1)[clue] ?? 0) }
            #expect(abs(sum - 1) < 0.0001, "\(clue)")
        }
        #expect(abs(habits.trust.values.reduce(0, +) - 1) < 0.0001)
    }

    /// Someone who goes by the clock, then someone who goes by the app they're in.
    @Test func trustGoesToTheClueThatForeseesWhatHappens() {
        let apps = (0..<8).map { "app:/Applications/\($0).app" }
        var byClock = Habits(), byApp = Habits()
        for day in 0..<60 {
            for index in 0..<8 {
                byClock.used(apps[index], at: Self.at(day, 2 + index * 2), calendar: Self.utc)
                // Pairs, at a different hour each day.
                guard index.isMultiple(of: 2) else { continue }
                let hour = (index * 3 + day * 5) % 24
                byApp.used(apps[index], at: Self.at(day, hour), calendar: Self.utc)
                byApp.used(apps[index + 1], at: Self.at(day, hour, 4), calendar: Self.utc)
            }
        }
        #expect(byClock.trust[.time]! > 0.6, "\(byClock.trust)")
        #expect(byApp.trust[.front]! > byApp.trust[.time]!, "\(byApp.trust)")
    }

    // MARK: Related apps

    @Test func relatedAppsLeadWhileOneIsOpen() {
        let related = RelatedApps([[Self.mail, Self.music, "cmd:Ports"]])
        let front = suggest(at: Moment(front: Self.mail), related: related)
        #expect(Set(front.keys) == [Self.music, "cmd:Ports"] && front.with == Self.mail)
        // Open somewhere is enough, and they lead the built-in guesses.
        let open = suggest(at: Moment(front: Self.code, running: [Self.mail]), related: related)
        #expect(Set(open.keys.prefix(2)) == [Self.music, "cmd:Ports"] && open.keys.count == Suggestions.limit)
        #expect(suggest(at: Moment(front: Self.safari), related: related).keys.contains(Self.music) == false)
        #expect(Set(open.keys).count == open.keys.count)
    }

    @Test func relatedGroupsEditAndSave() throws {
        let name = "hop-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var related = RelatedApps([["a", Self.mail, Self.mail]])
        #expect(related.groups == [[Self.mail]])
        related.add(Self.code, to: 0)
        related.add(Self.code, to: 0)
        related.add(Self.code, to: 5)
        related.save(to: defaults)
        #expect(RelatedApps.load(from: defaults) == RelatedApps([[Self.mail, Self.code]]))
        #expect(related.others(with: Self.mail) == [Self.code])
        related.remove(Self.mail, from: 0)
        related.remove(Self.code, from: 0)
        #expect(related.groups.isEmpty)
        #expect(SettingsBackup.keeps(RelatedApps.defaultsKey))
    }

    // MARK: Does it work?

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Six made-up weeks: mail and planning in the morning, coding by day, reading or play
    /// at night, with one switch in six to anything at all. In the last two weeks, is the
    /// app opened next among the four suggested? Compared with the four most used.
    @Test func foreseesMoreThanTheMostUsedApps() {
        let kinds = [["Mail", "Calendar", "Notes", "Slack"], ["Code", "Terminal", "GitHub", "Docs", "Slack"], ["Music", "Messages", "Books", "Steam"]]
            .map { $0.map { "app:/Applications/\($0).app" } }
        let all = Array(Set(kinds.joined())).sorted() + (0..<12).map { "app:/Applications/Other \($0).app" }
        var found = 0, mostUsed = 0, tries = 0
        for seed in 1...5 as ClosedRange<UInt64> {
            var dice = Dice(state: seed), habits = Habits(), counts = UsageCounts(), front: String?
            for day in 0..<42 {
                for (kind, hours) in [(0, 8..<10), (1, 10..<17), (2, 19..<23)] {
                    for hour in hours {
                        for minute in stride(from: 0, to: 60, by: 12) {
                            let next = Int.random(in: 0..<6, using: &dice) == 0 ? all.randomElement(using: &dice)! : kinds[kind].randomElement(using: &dice)!
                            guard next != front else { continue }
                            let now = Self.at(day, hour, minute)
                            if day >= 28 {
                                let guess = Suggestions(habits: habits, usage: UsageCounts(), moment: Moment(date: now, front: front, recent: habits.recent(at: now)),
                                                        workflows: [:], available: Set(all), calendar: Self.utc)
                                tries += 1
                                if guess.keys.contains(next) { found += 1 }
                                let top = counts.counts.filter { $0.key != front }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4)
                                if top.contains(where: { $0.key == next }) { mostUsed += 1 }
                            }
                            habits.used(next, at: now, calendar: Self.utc)
                            counts.record(next)
                            front = next
                        }
                    }
                }
            }
        }
        #expect(Double(found) > Double(mostUsed) * 1.3)
    }
}
