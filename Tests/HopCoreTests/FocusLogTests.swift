import Foundation
import Testing
@testable import HopCore

@Suite struct FocusLogTests {
    private typealias H = HabitsTests
    private func entry(_ label: String?, _ day: Int, _ minutes: Double) -> FocusLog.Entry {
        let start = H.at(day, 10)
        return .init(label: label, start: start, end: start.addingTimeInterval(minutes * 60))
    }

    @Test func addsUpByLabelAndWeek() {
        var log = FocusLog()
        // H.at(0) is a Monday; in this calendar weeks start on Sunday, day 6 being the next.
        for item in [entry("calc", 0, 45), entry("Calc", 2, 30), entry("essay", 2, 90), entry(nil, 2, 25), entry("calc", 6, 60), entry("calc", -2, 10), entry("calc", 2, 4)] { log.add(item) }
        let week = log.totals(.thisWeek, at: H.at(2, 12), calendar: H.utc)
        #expect(week == [.init(label: "essay", minutes: 90, sessions: 1), .init(label: "Calc", minutes: 75, sessions: 2), .init(label: nil, minutes: 25, sessions: 1)])
        #expect(log.totals(.today, at: H.at(2, 12), calendar: H.utc).map(\.minutes) == [90, 30, 25])
        #expect(log.totals(.lastWeek, at: H.at(2, 12), calendar: H.utc) == [.init(label: "calc", minutes: 10, sessions: 1)])
        #expect(log.entries.count == 6) // the 4-minute one isn't kept
    }

    @Test func removesOnePeriodAndPutsItBack() {
        var log = FocusLog()
        for item in [entry("calc", -2, 30), entry("calc", 2, 30), entry("essay", 2, 30)] { log.add(item) }
        let before = log
        let gone = log.remove("Calc", in: .thisWeek, at: H.at(2, 12), calendar: H.utc)
        #expect(gone.count == 1 && log.entries.map(\.label) == ["calc", "essay"])
        log.putBack(gone)
        #expect(Set(log.entries.map(\.start)) == Set(before.entries.map(\.start)) && log.entries.count == 3)
    }

    @Test func forgetsAfterAYear() {
        var log = FocusLog()
        log.add(entry("old", 0, 30))
        log.add(entry("new", 400, 30))
        #expect(log.entries.map(\.label) == ["new"])
    }

    @Test func readsBreaks() {
        #expect(Focus.breakMinutes("break") == 5 && Focus.breakMinutes("Break 10") == 10 && Focus.breakMinutes("break 1h") == 60)
        for text in ["breakfast", "break calc", "break 10 calc", "break 0", "break 500", "take a break"] { #expect(Focus.breakMinutes(text) == nil, "\(text)") }
    }

    @Test func onlyAppsOpenAndOnlyWhereChosen() {
        let kept = FocusApps([.init(name: "calc", keys: [H.mail, "cmd:Ask Claude", "sys:Left Half"], opens: true),
                              .init(name: "", keys: [H.mail, H.code], opens: true), .init(name: "calc", keys: [H.music])])
        let calc = FocusSession(label: "calc", space: nil)
        #expect(kept.appsToOpen(for: calc).map { "app:" + $0.path } == [H.mail, H.code])
        #expect(kept.appsToOpen(for: FocusSession(label: "essay", space: nil)).count == 2)
    }

    @Test func openingIsOffInGroupsSavedWithoutIt() throws {
        let name = "hop-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set([["name": "calc", "keys": [H.mail]]], forKey: FocusApps.defaultsKey)
        #expect(FocusApps.load(from: defaults).groups == [.init(name: "calc", keys: [H.mail])])
        FocusApps([.init(name: "calc", keys: [H.mail], opens: true)]).save(to: defaults)
        #expect(FocusApps.load(from: defaults).groups.first?.opens == true)
    }
}
