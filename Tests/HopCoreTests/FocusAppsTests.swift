import Foundation
import Testing
@testable import HopCore

@Suite struct FocusAppsTests {
    private typealias H = HabitsTests
    private let calc = FocusSession(label: "calc homework", space: nil)
    private let school = FocusSession(label: nil, space: "School")

    @Test func sessionsFindTheirGroups() {
        let kept = FocusApps([.init(name: "", keys: [H.music, H.mail]), .init(name: "Calc", keys: [H.safari, H.music]), .init(name: "school", keys: [H.code])])
        #expect(kept.keys(for: calc) == [H.safari, H.music, H.mail]) // its own first, each once
        #expect(kept.keys(for: school) == [H.code, H.music, H.mail])
        #expect(kept.keys(for: FocusSession(label: "calculator", space: nil)) == [H.music, H.mail]) // whole words
        #expect(kept.keys(for: FocusSession(label: "", space: "")) == [H.music, H.mail])
        // "focus calc" with one Space set for every session is both.
        #expect(kept.keys(for: FocusSession(label: "calc", space: "School")) == [H.safari, H.music, H.code, H.mail])
        #expect(FocusApps([.init(name: "chem lab", keys: [H.mail])]).keys(for: FocusSession(label: "Chem Lab report", space: nil)) == [H.mail])
    }

    @Test func addingAndRemovingDuringASession() {
        var kept = FocusApps()
        kept.add(H.mail, for: calc)
        kept.add(H.mail, for: calc)
        kept.add("not a key", for: calc)
        #expect(kept.groups == [.init(name: "calc homework", keys: [H.mail])])
        kept.add(H.code, for: FocusSession(label: nil, space: nil))
        #expect(kept.groups.last == .init(name: "", keys: [H.code]))
        // Goes in the group that already covers it, not a new one.
        var named = FocusApps([.init(name: "calc", keys: [H.code])])
        named.add(H.mail, for: calc)
        #expect(named.groups == [.init(name: "calc", keys: [H.code, H.mail])])
        named.remove(H.code, for: calc)
        named.remove(H.mail, for: school) // not this session's
        #expect(named.groups == [.init(name: "calc", keys: [H.mail])])
        named.remove(H.mail, for: calc)
        #expect(named.groups.isEmpty)
    }

    @Test func savesAndComesAlongInABackup() throws {
        let name = "hop-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let kept = FocusApps([.init(name: "calc", keys: [H.mail, "cmd:Ask Claude"]), .init(name: "empty")])
        kept.save(to: defaults)
        #expect(FocusApps.load(from: defaults) == FocusApps([kept.groups[0]]))
        #expect(SettingsBackup.keeps(FocusApps.defaultsKey) && !SettingsBackup.keeps("focusSession"))
    }

    @Test func sessionsAreCalledWhatTheyAreFor() {
        #expect(calc.title == "Focus on Calc homework" && school.title == "Focus in School" && FocusSession(label: nil, space: nil).title == "Focus")
        #expect(FocusSession(label: "Calc", space: "School").name == "calc" && school.name == "school")
    }

    // MARK: Learning

    @Test func learnsWhatIsUsedInSessions() {
        var habits = Habits()
        // The same evening hour: music on its own, the editor when focusing on calc.
        for day in 0..<6 {
            habits.used(H.music, at: H.at(day, 19), calendar: H.utc)
            habits.used(H.code, at: H.at(day, 19, 30), focus: "calc", calendar: H.utc)
        }
        func first(_ focus: String?) -> Suggestions {
            Suggestions(habits: habits, usage: UsageCounts(), moment: Moment(date: H.at(7, 19), focus: focus), workflows: [:],
                        available: H.everything, calendar: H.utc)
        }
        #expect(habits.focused.keys.sorted() == ["calc"] && habits.focused["calc"]?.keys.sorted() == [H.code])
        #expect((5...6).contains(habits.focused["calc"]?[H.code] ?? 0)) // six, faded a little
        #expect(habits.focusTrust > Habits.startingFocusTrust, "\(habits.focusTrust)")
        #expect(first("calc").keys.first == H.code && first("calc").fromFocus)
        #expect(first("essay").keys.first == H.code) // another kind of session, still a session
        #expect(!first(nil).fromFocus)
        // What's used in sessions changes nothing outside one.
        var without = Habits()
        for day in 0..<6 {
            without.used(H.music, at: H.at(day, 19), calendar: H.utc)
            without.used(H.code, at: H.at(day, 19, 30), calendar: H.utc)
        }
        #expect(first(nil).keys == Suggestions(habits: without, usage: UsageCounts(), moment: Moment(date: H.at(7, 19)), workflows: [:],
                                               available: H.everything, calendar: H.utc).keys)
        habits.fade(to: H.at(300, 0))
        #expect(habits.focused.isEmpty)
    }

    /// What 1.1 learned carries on.
    @Test func readsHabitsSavedBeforeFocusSessions() throws {
        var habits = Habits()
        habits.used(H.code, at: H.at(0, 10), calendar: H.utc)
        habits.used(H.mail, at: H.at(0, 10, 2), calendar: H.utc)
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(habits)) as? [String: Any])
        saved["focused"] = nil
        saved["focusTrust"] = nil
        let back = try JSONDecoder().decode(Habits.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(back.times == habits.times && back.together == habits.together && back.trust == habits.trust)
        #expect(back.focused.isEmpty && back.focusTrust == Habits.startingFocusTrust)
    }

    // MARK: Eclipse

    @Test func readsEclipsesOwnSession() throws {
        let json = #"{"spaces":[{"id":"s1","name":"School"}],"settings":{"focus_session":{"until":1800000000.5,"space":"s1","minutes":50,"blocked":["x.com"]}}}"#
        let focus = try #require(Eclipse.session(from: Data(json.utf8))?.focus)
        #expect(focus == .init(until: Date(timeIntervalSince1970: 1_800_000_000.5), space: "School"))
        #expect(Eclipse.session(from: Data(#"{"spaces":[],"settings":{}}"#.utf8))?.focus == nil)
    }

    @Test func onlyAsksAnEclipseThatCan() {
        #expect(!Eclipse.canFocus(dictionary: #"<command name="focus tab" code="EclpFcTb">"#))
        #expect(Eclipse.canFocus(dictionary: #"<command code="EclpStFc"/><command code="EclpEnFc"/>"#))
    }
}
