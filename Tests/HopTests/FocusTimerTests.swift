import Foundation
import Testing
@testable import Hop
@testable import HopCore

/// A focus timer with its own defaults and log, silent, and with no integrations, so
/// nothing reaches Daybook, Eclipse or your files.
@MainActor
@Suite(.serialized) struct FocusTimerTests {
    @MainActor private final class Harness {
        let name = "hop-tests-\(UUID().uuidString)"
        let defaults: UserDefaults
        let log: FocusLogStore
        var offers: [(FocusTimer.Session, String)] = []
        var chimes = 0
        lazy var timer = make()

        init() {
            defaults = UserDefaults(suiteName: name)!
            log = FocusLogStore(file: FileManager.default.temporaryDirectory.appending(path: name + "/focus.json"))
        }

        func make() -> FocusTimer {
            let timer = FocusTimer(setup: .init(defaults: defaults, log: log, chime: { [weak self] in self?.chimes += 1 }))
            timer.offerNext = { [weak self] in self?.offers.append(($0, $1)) }
            return timer
        }

        func save(_ session: FocusTimer.Session) throws { defaults.set(try JSONEncoder().encode(session), forKey: "focusSession") }

        func cleanUp() {
            timer.cancel()
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: log.file.deletingLastPathComponent())
        }
    }

    private func withHarness(_ body: (Harness) throws -> Void) rethrows {
        let before = Integrations.detected
        Integrations.pretend([])
        let harness = Harness()
        defer { harness.cleanUp(); Integrations.pretend(before) }
        try body(harness)
    }

    @Test func aSessionThatRunsOutOffersWhatIsNext() throws {
        try withHarness { h in
            h.timer.start(minutes: 0, label: "calc", planned: 45) // over as soon as it starts
            #expect(h.timer.session == nil && h.chimes == 1)
            let offer = try #require(h.offers.first)
            #expect(h.offers.count == 1 && offer.0.label == "calc" && offer.0.planned == 45 && !offer.0.isResting)
            #expect(h.timer.last?.label == "calc")
        }
    }

    @Test func endingOrCancellingOffersNothing() {
        withHarness { h in
            h.timer.start(minutes: 25, label: "calc")
            h.timer.finish()
            h.timer.start(minutes: 25, label: "calc")
            h.timer.cancel()
            h.timer.rest(minutes: 5)
            h.timer.finish()
            #expect(h.offers.isEmpty && h.timer.session == nil)
        }
    }

    @Test func aBreakRemembersWhatToGoBackTo() throws {
        try withHarness { h in
            h.timer.start(minutes: 50, label: "calc")
            h.timer.rest(minutes: 5)
            let session = try #require(h.timer.session)
            #expect(session.isResting && session.label == "calc" && session.planned == 50 && session.space == nil)
            h.timer.rest(minutes: 10) // a longer one instead
            #expect(h.timer.session?.planned == 50 && h.timer.session?.label == "calc")
            h.timer.rest(minutes: 0)
            #expect(h.offers.count == 1 && h.offers[0].0.isResting && h.offers[0].0.planned == 50)
            #expect(h.log.load().entries.isEmpty)
        }
    }

    @Test func aBreakOnItsOwnHasNothingToGoBackTo() {
        withHarness { h in
            h.timer.rest(minutes: 5)
            #expect(h.timer.session?.planned == nil && h.timer.session?.label == nil)
        }
    }

    @Test func tenMoreMinutesKeepsTheFirstLength() {
        withHarness { h in
            h.timer.start(minutes: 10, label: "calc", planned: 45)
            #expect(h.timer.session?.planned == 45 && h.timer.remaining <= 600)
        }
    }

    @Test func loggedOnceWithoutDaybookAndNotForBreaks() throws {
        try withHarness { h in
            let start = Date.now.addingTimeInterval(-3600)
            // Ran out while Hop was closed: logged as planned, with nothing to say.
            try h.save(.init(label: "calc", start: start, end: start.addingTimeInterval(1500)))
            h.make().resume()
            #expect(h.log.load().entries.map(\.label) == ["calc"] && h.offers.isEmpty && h.chimes == 0)
            try h.save(.init(label: "calc", start: start, end: start.addingTimeInterval(1500), isBreak: true))
            h.make().resume()
            #expect(h.log.load().entries.count == 1 && h.offers.isEmpty)
        }
    }

    /// One saved by 1.1 is still picked up.
    @Test func readsASessionSavedBeforeBreaks() throws {
        withHarness { h in
            let end = Date.now.addingTimeInterval(600).timeIntervalSinceReferenceDate
            h.defaults.set(Data(#"{"label":"calc","start":0,"end":\#(end)}"#.utf8), forKey: "focusSession")
            let timer = h.make()
            #expect(timer.session?.label == "calc" && timer.session?.isResting == false)
        }
    }

    @Test func aLogThatCannotBeReadIsLeftAlone() throws {
        try withHarness { h in
            try FileManager.default.createDirectory(at: h.log.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: h.log.file)
            h.log.change { $0.add(.init(label: nil, start: .distantPast, end: .now)) }
            #expect(try String(contentsOf: h.log.file, encoding: .utf8) == "not json")
        }
    }

    // MARK: In the launcher

    @Test func theLauncherOffersABreakAndShowsOne() throws {
        let model = LauncherModel()
        var started: Int?, wentBack = false
        model.startBreak = { started = $0 }
        model.query = "break 10"
        let start = try #require(model.rows.first { $0.id == "break-start" })
        start.action?()
        #expect(started == 10)
        model.query = "breakfast"
        #expect(!model.rows.contains { $0.id == "break-start" })
        model.breakStatus = { (90, .init(title: "Focus on Calc for 45 minutes", symbol: "timer") { wentBack = true }) }
        model.query = ""
        let running = try #require(model.rows.first { $0.id == "break-running" })
        #expect(running.title == "Break: 1:30 left" && model.focusSession == nil)
        running.action?()
        #expect(wentBack)
    }

    @Test func focusTimeAddsUpAndUndoes() throws {
        withHarness { h in
            let model = LauncherModel()
            model.focusLog = h.log
            model.enter(.focusTime)
            #expect(model.rows.map(\.id) == ["focus-time-none"])
            let start = Calendar.current.startOfDay(for: .now)
            h.log.change {
                $0.add(.init(label: "calc", start: start, end: start.addingTimeInterval(45 * 60)))
                $0.add(.init(label: "Essay", start: start, end: start.addingTimeInterval(20 * 60)))
            }
            model.refresh()
            #expect(model.rows.prefix(2).map(\.title) == ["Calc", "Essay"])
            #expect(model.rows.first?.section == "Today \u{00B7} 1 h 5 min" && model.rows.first?.accessory == "45 minutes")
            model.deleteSelected()
            #expect(!model.rows.contains { $0.title == "Calc" })
            model.undoDelete()
            #expect(model.rows.first?.title == "Calc")
            model.selection = 0
            model.performSelected()
            #expect(model.mode.title == nil && model.query == "focus calc")
        }
    }
}
