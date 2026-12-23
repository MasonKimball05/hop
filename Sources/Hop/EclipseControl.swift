import AppKit
import HopCore

/// Tells Eclipse what to do: its AppleScript commands (sent as plain Apple events, so
/// no script is compiled) for an exact tab, and eclipse-browser:// links for the rest.
/// macOS asks once to let Hop control Eclipse.
@MainActor
enum EclipseControl {
    /// The Eclipse that's running (release or Dev), else the installed release.
    static var app: (bundleID: String, url: URL)? {
        for id in Eclipse.bundleIDs {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first, let url = running.bundleURL {
                return (id, url)
            }
        }
        for id in Eclipse.bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return (id, url) }
        }
        return nil
    }

    static var isInstalled: Bool { app != nil }

    static var isRunning: Bool {
        Eclipse.bundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    /// Opens an eclipse-browser:// link in that Eclipse (both register the scheme, so
    /// it's named rather than left to macOS).
    static func open(_ link: URL) {
        guard let app else { return Toast.show("Eclipse isn\u{2019}t installed", symbol: "exclamationmark.triangle.fill") }
        NSWorkspace.shared.open([link], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// Brings a tab on screen, in its Space. If Eclipse isn't running it's started first;
    /// if the tab can't be found (closed since), its page opens in a new tab instead.
    static func focus(_ tab: Eclipse.Tab) {
        Task {
            // Running: one try, and a failure means the tab has gone. Just started: it
            // takes a few seconds to restore its tabs and answer, so keep trying a while.
            let wasRunning = isRunning
            if !wasRunning, let app {
                NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            }
            let deadline = Date.now.addingTimeInterval(wasRunning ? 0 : 15)
            repeat {
                switch await send("FcTb", tab.id, timeout: wasRunning ? 5 : 2) {
                case .done: return
                case .notAllowed: return explainPermission()
                case .failed, .refused: if !wasRunning { try? await Task.sleep(for: .milliseconds(500)) }
                }
            } while Date.now < deadline
            if let link = Eclipse.openLink(tab.url, space: tab.space) { open(link) }
        }
    }

    static func close(_ tab: Eclipse.Tab) {
        guard isRunning else { return Toast.show("Eclipse isn\u{2019}t running", symbol: "xmark.circle") }
        Task {
            switch await send("ClTb", tab.id, timeout: 5) {
            case .done: Toast.show("Closed \u{201C}\(ClaudeCLI.selectionPreview(tab.title, length: 40))\u{201D}", symbol: "xmark.circle")
            case .notAllowed: explainPermission()
            case .failed, .refused: Toast.show("Eclipse couldn\u{2019}t close that tab", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    // MARK: Focus sessions

    static let blockSitesKey = "focusBlocksSites"

    /// Whether the Eclipse here takes Hop's commands for its focus sessions, going by the
    /// dictionary in the app. Older versions don't.
    static var canFocus: Bool {
        dictionary.map(Eclipse.canFocus) ?? false
    }

    private static var dictionary: String? {
        app.flatMap { try? String(contentsOf: $0.url.appending(path: "Contents/Resources/Eclipse.sdef"), encoding: .utf8) }
    }

    /// Hop's sessions start one in Eclipse too: it's open, it can, and it isn't turned off.
    static var blocksSites: Bool {
        isRunning && canFocus && UserDefaults.standard.object(forKey: blockSitesKey) as? Bool ?? true
    }

    /// What a focus session has Eclipse do.
    enum FocusStep: Equatable {
        /// Starts Eclipse's own session, which switches to the Space and keeps away the
        /// sites chosen there.
        case start(minutes: Int, space: String?)
        /// Ends it, when Hop's is ended early; at its time Eclipse ends it by itself.
        case end
        case space(String)
    }

    private static var steps: Task<Void, Never>?

    /// One at a time, in the order they're asked for: an end that arrived after the next
    /// start would end that one.
    static func inOrder(_ step: @escaping @MainActor () async -> Void) {
        let before = steps
        steps = Task {
            await before?.value
            await step()
        }
    }

    static func focus(_ step: FocusStep) {
        inOrder {
            guard isRunning else { return }
            switch step {
            case .start(let minutes, let space):
                // Long enough to answer macOS's question, the first time.
                switch await send(Eclipse.startFocusCommand, String(minutes), space: space, timeout: 60) {
                case .done: return
                case .notAllowed: explainPermission()
                case .failed, .refused: Toast.show("Eclipse couldn\u{2019}t keep distracting sites away this time", symbol: "exclamationmark.triangle.fill")
                }
                // At least the Space switches.
                if let space { await go(to: space) }
            case .end: _ = await send(Eclipse.endFocusCommand, "", timeout: 5)
            case .space(let name): await go(to: name)
            }
        }
    }

    private static func go(to space: String) async {
        guard let app, let link = Eclipse.spaceLink(space) else { return }
        _ = try? await NSWorkspace.shared.open([link], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Eclipse has just opened, with a session on: starts its own for what's left, once it
    /// answers. `minutes` is nil when there's no session any more. Says nothing if it can't,
    /// and never has macOS ask: you didn't just do something that needs it.
    static func joinFocus(_ minutes: @escaping @MainActor () -> Int?) {
        inOrder {
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(1))
                guard isRunning, let id = app?.bundleID, let left = minutes() else { return }
                guard await Task.detached(operation: { PlayerEvents.access(id) }).value == .allowed else { continue }
                if case .failed = await send(Eclipse.startFocusCommand, String(left), timeout: 5) { continue }
                return
            }
        }
    }

    // MARK: What it's playing

    static var canControlMedia: Bool { isRunning && Integrations.isOn(.eclipse) && dictionary.map(Eclipse.canControlMedia) == true }

    /// The latest to start first; nil when it didn't answer, which isn't the same as nothing.
    /// Never has macOS ask for permission.
    static func nowPlaying() async -> [Media]? {
        guard canControlMedia, let bundleID = app?.bundleID else { return [] }
        return await Task.detached { () -> [Media]? in
            guard PlayerEvents.access(bundleID) == .allowed else { return [] }
            let event = NSAppleEventDescriptor(eventClass: fourCharCode("Eclp"), eventID: fourCharCode(Eclipse.nowPlayingCommand),
                                               targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            guard let reply = try? event.sendEvent(options: [.waitForReply], timeout: 5),
                  reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0 == 0 else { return nil }
            guard let list = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)), list.numberOfItems > 0 else { return [] }
            return (1...list.numberOfItems).compactMap { list.atIndex($0) }.compactMap { tab in
                var said: [String: String] = [:]
                for code in ["ID  ", "Ettl", "Eart", "Ealb", "Eimg", "Esta", "Epos", "Edur", "Erat", "Ecan", "Ecap", "Elik", "Emin", "Echp", "pURL"] { said[code] = tab.forKeyword(fourCharCode(code))?.stringValue }
                return Media(eclipse: said)
            }
        }.value
    }

    /// False when it couldn't, having said why.
    static func control(_ control: Media.Control, tab: String, seconds: Double) async -> Bool {
        await tellMedia(Eclipse.command(control), tab, control == .seek ? String(seconds) : nil)
    }

    static func set(_ extra: Media.Extra, to value: String, tab: String) async -> Bool { await tellMedia(Eclipse.command(extra), tab, value) }

    private static func tellMedia(_ command: String, _ tab: String, _ value: String?) async -> Bool {
        guard isRunning else { return false }
        switch await send(command, tab, position: value, timeout: 5) {
        case .done: return true
        case .notAllowed: explainPermission(); return false
        // Play while its window is closed, say: in its own words.
        case .refused(let why): Toast.show(why.trimmingCharacters(in: .punctuationCharacters), symbol: "exclamationmark.circle"); return false
        case .failed: Toast.show("Eclipse didn\u{2019}t answer", symbol: "exclamationmark.circle"); return false
        }
    }

    static func show(tab: String) {
        guard isRunning else { return }
        Task { if case .notAllowed = await send("FcTb", tab, timeout: 5) { explainPermission() } }
    }

    // MARK: The page on screen

    /// The tab Eclipse is showing (its "current tab" command); nil when Eclipse isn't
    /// running or isn't showing one.
    static func currentTab() async -> (url: String, title: String)? {
        guard isRunning, let bundleID = app?.bundleID else { return nil }
        return await Task.detached { () -> (url: String, title: String)? in
            let event = NSAppleEventDescriptor(eventClass: fourCharCode("Eclp"), eventID: fourCharCode("CrTb"),
                                               targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            guard let reply = try? event.sendEvent(options: [.waitForReply], timeout: 5),
                  let tab = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)),
                  let url = tab.forKeyword(fourCharCode("pURL"))?.stringValue else { return nil }
            return (url, tab.forKeyword(fourCharCode("Ettl"))?.stringValue ?? url)
        }.value
    }

    /// A page's text from Eclipse's index, trying the address as Eclipse may have kept it
    /// (with or without its #fragment or a trailing slash).
    static func pageText(_ url: String) async -> (title: String, text: String)? {
        await Task.detached {
            var tries = [url]
            let base = url.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url
            tries += [base, base.hasSuffix("/") ? String(base.dropLast()) : base + "/"]
            for address in NSOrderedSet(array: tries).array as! [String] {
                if let found = Eclipse.pageText(for: address) { return found }
            }
            return nil
        }.value
    }

    static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(Eclipse.bundleIDs.contains) ?? false
    }

    // MARK: Apple events

    private enum Outcome {
        case done, notAllowed, failed
        /// It answered, with why it didn't.
        case refused(String)
    }

    /// One of Eclipse's commands (suite "Eclp"), with a text direct parameter and perhaps
    /// a Space ("in space"). Sent off
    /// the main thread, since it waits for Eclipse's reply.
    private static func send(_ command: String, _ parameter: String, space: String? = nil, position: String? = nil, timeout: TimeInterval) async -> Outcome {
        guard let bundleID = app?.bundleID else { return .failed }
        return await Task.detached {
            let event = NSAppleEventDescriptor(eventClass: fourCharCode("Eclp"), eventID: fourCharCode(command),
                                               targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: parameter), forKeyword: AEKeyword(keyDirectObject))
            if let space { event.setParam(NSAppleEventDescriptor(string: space), forKeyword: fourCharCode("Eisp")) }
            if let position { event.setParam(NSAppleEventDescriptor(string: position), forKeyword: fourCharCode("Eato")) }
            do {
                let reply = try event.sendEvent(options: [.waitForReply], timeout: timeout)
                // Eclipse reports a problem (no such tab) as an error number in the reply.
                if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
                    return reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue.map(Outcome.refused) ?? .failed
                }
                return .done
            } catch let error as NSError where error.code == Int(errAEEventNotPermitted) {
                return .notAllowed
            } catch {
                return .failed
            }
        }.value
    }

    private static func explainPermission() {
        Toast.show("Allow Hop to control Eclipse: System Settings \u{25B8} Privacy & Security \u{25B8} Automation", symbol: "lock.fill")
    }

    nonisolated private static func fourCharCode(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
