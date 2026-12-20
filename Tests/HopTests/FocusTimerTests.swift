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
        /// What Eclipse was asked to do, were it open.
        var eclipse: [EclipseControl.FocusStep] = []
        var isEclipseOpen = false
        var minutesLeft: (@MainActor () -> Int?)?
        lazy var timer = make()

        init() {
            defaults = UserDefaults(suiteName: name)!
            log = FocusLogStore(file: FileManager.default.temporaryDirectory.appending(path: name + "/focus.json"))
        }

        func make() -> FocusTimer {
            let timer = FocusTimer(setup: .init(defaults: defaults, log: log, chime: { [weak self] in self?.chimes += 1 },
                                                 eclipse: { [weak self] in self?.eclipse.append($0) }, isEclipseOpen: { [weak self] in self?.isEclipseOpen == true },
                                                 joinEclipse: { [weak self] in self?.minutesLeft = $0 }))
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

    /// Eclipse replaces its own, so there's no end that could arrive after the start.
    @Test func startingOverAnotherEndsNothingInEclipse() {
        withHarness { h in
            h.isEclipseOpen = true
            h.timer.start(minutes: 25, label: "essay", space: ("Writing", "Home"), blocksSites: true)
            h.timer.start(minutes: 50, label: "calc", space: ("School", "Writing"), blocksSites: true)
            #expect(h.eclipse == [.start(minutes: 25, space: "Writing"), .start(minutes: 50, space: "School")])
            #expect(h.timer.session?.returnTo == "Home") // not the Space of the one before
            h.eclipse = []
            h.timer.start(minutes: 10, label: nil, blocksSites: true) // nowhere of its own: back first
            #expect(h.eclipse == [.start(minutes: 10, space: "Home")])
            h.eclipse = []
            h.timer.finish()
            #expect(h.eclipse == [.end])
        }
    }

    @Test func withoutBlockingTheOldOneIsEnded() {
        withHarness { h in
            h.isEclipseOpen = true
            h.timer.start(minutes: 25, label: "essay", space: ("Writing", "Home"), blocksSites: true)
            h.eclipse = []
            h.timer.start(minutes: 25, label: "essay", space: ("Writing", nil))
            #expect(h.eclipse == [.end, .space("Writing")] && h.timer.session?.returnTo == "Home")
            h.eclipse = []
            h.timer.start(minutes: 25, label: nil)
            #expect(h.eclipse == [.space("Home")])
        }
    }

    @Test func eclipseOpenedLaterJoinsIn() throws {
        try withHarness { h in
            h.timer.eclipseOpened()
            #expect(h.minutesLeft == nil) // no session
            h.timer.rest(minutes: 5)
            h.timer.eclipseOpened()
            #expect(h.minutesLeft == nil) // a break
            h.timer.start(minutes: 25, label: "calc")
            h.timer.eclipseOpened()
            let left = try #require(h.minutesLeft)
            #expect(left() == 25 && h.timer.session?.blocksSites == true)
            h.isEclipseOpen = true
            h.timer.finish()
            #expect(h.eclipse == [.end] && left() == nil)
            h.timer.start(minutes: 25, label: "calc")
            #expect(left() == nil) // another session
        }
    }

    /// Ended there, or replaced with one of your own: logged, and Eclipse isn't told what it
    /// just said. Only an ended one goes back to where you were.
    @Test(arguments: [false, true]) func endingItInEclipseEndsItHere(isReplaced: Bool) throws {
        try withHarness { h in
            h.isEclipseOpen = true
            try h.save(.init(label: "essay", start: .now - 600, end: .now + 900, space: "Writing", returnTo: "Home", blocksSites: true))
            h.timer.eclipseEnded(isReplaced: isReplaced)
            #expect(h.timer.session == nil && h.eclipse == (isReplaced ? [] : [.space("Home")]) && h.offers.isEmpty)
            #expect(h.log.load().entries.map(\.label) == ["essay"])
        }
    }

    @Test(arguments: [false, true]) func whatEclipseDidntStartGoesOn(isReplaced: Bool) {
        withHarness { h in
            h.timer.eclipseEnded(isReplaced: isReplaced) // no session
            #expect(h.timer.session == nil && h.chimes == 0)
            h.timer.start(minutes: 25, label: "calc") // keeps nothing away
            h.timer.eclipseEnded(isReplaced: isReplaced)
            #expect(h.timer.session?.label == "calc")
            h.timer.rest(minutes: 5)
            h.timer.eclipseEnded(isReplaced: isReplaced)
            #expect(h.timer.session?.isResting == true && h.eclipse.isEmpty)
        }
    }

    @Test func stepsForEclipseGoInOrder() async {
        var log: [Int] = []
        await withCheckedContinuation { done in
            EclipseControl.inOrder { try? await Task.sleep(for: .milliseconds(60)); log.append(1) }
            EclipseControl.inOrder { log.append(2) }
            EclipseControl.inOrder { log.append(3); done.resume() }
        }
        #expect(log == [1, 2, 3])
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
