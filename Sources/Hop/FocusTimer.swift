import AppKit
import HopCore

/// The study timer. Counts down in the menu bar; when it ends (or you end it early) the
/// time goes to Daybook's time log (with Daybook installed), and a chime and a note say so.
/// It also times the breaks between sessions. It's saved, so a session carries on if Hop
/// restarts, and one that ran out while Hop was off still gets logged.
@MainActor
final class FocusTimer {
    struct Session: Codable, Equatable {
        /// What it's for; for a break, what to go back to.
        let label: String?
        let start: Date
        let end: Date
        /// The Eclipse Space it switched to, and the one to go back to after.
        var space: String? = nil
        var returnTo: String? = nil
        /// Eclipse was asked to keep distracting sites away until it ends.
        var blocksSites: Bool? = nil
        /// A break, not a session: never logged or learned from.
        var isBreak: Bool? = nil
        /// How long "Again" is, in minutes: the length first asked for, not the "10 more".
        var planned: Int? = nil

        var isResting: Bool { isBreak == true }
    }

    /// What it uses outside itself; tests swap in their own.
    @MainActor struct Setup {
        var defaults = UserDefaults.standard
        var log = FocusLogStore(file: FocusLogStore.defaultFile)
        var chime: @MainActor () -> Void = { NSSound(named: "Glass")?.play() }
    }

    private(set) var session: Session?
    /// The last session finished since Hop opened, for a break to go back to.
    private(set) var last: Session?
    /// Called every second while running (and once with nil when it stops).
    var onTick: (Session?, Int) -> Void = { _, _ in }
    /// A session or break ran out by itself: offers what's next, with what to say about it.
    var offerNext: (Session, String) -> Void = { _, _ in }

    private let setup: Setup
    private var ticker: Timer?
    private static let key = "focusSession"

    init(setup: Setup = Setup()) {
        self.setup = setup
        guard let data = setup.defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Session.self, from: data) else { return }
        session = saved
    }

    var remaining: Int { session.map { max(0, Int($0.end.timeIntervalSinceNow.rounded(.up))) } ?? 0 }

    /// Picks a saved session back up after launch (separate from init, so the menu bar
    /// exists by then). One that ran out while Hop wasn't running is logged as planned.
    func resume() {
        guard let session else { return }
        if session.end <= .now { finish(at: session.end, quietly: true) } else { startTicking() }
    }

    /// `space`: an Eclipse Space to switch to for the session (and back from after).
    /// `blocksSites`: has Eclipse keep distracting sites away too. `planned`: how long
    /// "Again" is, when that isn't `minutes`.
    func start(minutes: Int, label: String?, space: (name: String, returnTo: String?)? = nil, blocksSites: Bool = false, planned: Int? = nil) {
        if session != nil { finish(at: .now, quietly: session?.isResting == true) }
        let now = Date.now
        begin(Session(label: label, start: now, end: now.addingTimeInterval(TimeInterval(minutes * 60)),
                      space: space?.name, returnTo: space?.returnTo, blocksSites: blocksSites, planned: planned ?? minutes))
        if blocksSites {
            EclipseControl.startFocus(minutes: minutes, space: space?.name)
        } else if let space, let link = Eclipse.spaceLink(space.name) {
            EclipseControl.open(link)
        }
        let place = space.map { " \u{00B7} Eclipse is on \($0.name)" } ?? ""
        Toast.show("Focus\(label.map { " on \($0)" } ?? ""): \(Focus.length(minutes))\(place)", symbol: "timer")
    }

    /// A break, ending any session going on. It remembers the last session, to go back to.
    func rest(minutes: Int) {
        if let session { if session.isResting { last = session } else { finish(at: .now, quietly: true) } }
        let now = Date.now
        begin(Session(label: last?.label, start: now, end: now.addingTimeInterval(TimeInterval(minutes * 60)),
                      isBreak: true, planned: last?.planned))
        Toast.show("Break: \(Focus.length(minutes))", symbol: "cup.and.saucer.fill")
    }

    private func begin(_ new: Session) {
        session = new
        save()
        startTicking()
    }

    /// Ends now (or at `end`) and logs the time spent, to Daybook too when it's here.
    /// `ranOut`: by itself, so there's an offer of what's next.
    func finish(at end: Date = .now, quietly: Bool = false, ranOut: Bool = false) {
        guard let session else { return }
        stop()
        func say(_ text: String, symbol: String = "checkmark.circle.fill") {
            if ranOut { offerNext(session, text) } else { Toast.show(text, symbol: symbol) }
        }
        if session.isResting {
            guard !quietly else { return }
            if ranOut { setup.chime() }
            return say(ranOut ? "Break\u{2019}s over" : "Break ended", symbol: "cup.and.saucer.fill")
        }
        last = session
        let spent = end.timeIntervalSince(session.start)
        let what = session.label.map { " on \($0)" } ?? ""
        let minutes = Int((spent / 60).rounded())
        setup.log.change { $0.add(.init(label: session.label, start: session.start, end: end)) }
        guard Integrations.isOn(.daybook) else {
            if !quietly { setup.chime() }
            return say("Focus done\(what): \(Focus.length(minutes))")
        }
        guard spent >= Focus.minimumLogged else {
            if ranOut { setup.chime() }
            if !quietly { say("Focus ended; under 5 minutes, so not logged", symbol: "timer") }
            return
        }
        let link = Daybook.link(for: .log(title: Focus.logTitle(session.label), start: session.start, end: end))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(link, configuration: configuration) { _, error in
            guard error != nil else { return }
            Task { @MainActor in Toast.show("Couldn\u{2019}t reach Daybook to log the focus time", symbol: "exclamationmark.triangle.fill") }
        }
        if !quietly { setup.chime() }
        say("Focus done\(what): \(Focus.length(minutes)), logged to Daybook")
    }

    /// Stops without logging anything.
    func cancel() {
        guard let session else { return }
        stop()
        Toast.show(session.isResting ? "Break ended" : "Focus cancelled", symbol: "xmark.circle")
    }

    private func stop() {
        ticker?.invalidate()
        ticker = nil
        // Only when ended early: at its time, Eclipse ends its own, and says it's done.
        if let session, session.blocksSites == true, session.end.timeIntervalSinceNow > 1 { EclipseControl.endFocus() }
        // Back to the Space you were in, if Eclipse is still open.
        if let back = session?.returnTo, EclipseControl.isRunning, let link = Eclipse.spaceLink(back) { EclipseControl.open(link) }
        session = nil
        setup.defaults.removeObject(forKey: Self.key)
        onTick(nil, 0)
    }

    private func startTicking() {
        ticker?.invalidate()
        tick()
        guard session != nil else { return } // ran out already
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Keep counting while a menu is open.
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
    }

    private func tick() {
        guard let session else { return }
        if session.end <= .now { return finish(at: session.end, ranOut: true) }
        onTick(session, remaining)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(session) { setup.defaults.set(data, forKey: Self.key) }
    }
}
