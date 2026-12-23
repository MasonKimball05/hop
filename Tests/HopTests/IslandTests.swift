import AppKit
import HopCore
import Testing
@testable import Hop

@MainActor @Suite struct IslandActivityTests {
    private func activities(focus: FocusTimer.Session? = nil, remaining: Int = 0, conversions: [FileConverter.Job] = [],
                            awake: KeepAwake.Until? = nil) -> [Island.Activity] {
        Island.activities(focus: focus, remaining: remaining, conversions: conversions, downloads: [], awake: awake, awakeSummary: "until you turn it off")
    }

    @Test func nothingGoingOn() { #expect(activities().isEmpty) }

    @Test func focusAndBreaks() {
        let now = Date.now
        let essay = activities(focus: .init(label: "Essay", start: now, end: now.addingTimeInterval(1500)), remaining: 375)
        #expect(essay.map(\.kind) == [.focus] && essay[0].title == "Essay" && essay[0].value == "6:15" && essay[0].progress == 0.75)
        let rest = activities(focus: .init(label: "Essay", start: now, end: now.addingTimeInterval(300), isBreak: true), remaining: 300)
        #expect(rest.map(\.kind) == [.rest] && rest[0].title == "Break" && rest[0].progress == 0)
    }

    /// One card for all of them, about the one that's going.
    @Test func conversions() throws {
        let file = URL(filePath: "/tmp/Trip.mov")
        let choice = try #require(FileConversion.choices(for: file).first)
        func job(_ state: FileConverter.Job.State) -> FileConverter.Job { .init(file: file, choice: choice, state: state) }
        let going = activities(conversions: [job(.waiting), job(.waiting), job(.running(percent: 64)), job(.finished(file)), job(.failed("No"))])
        #expect(going.count == 1 && going[0].value == "64%" && going[0].progress == 0.64 && going[0].detail == "2 more")
        let unsure = activities(conversions: [job(.running(percent: nil))])
        #expect(unsure[0].progress == nil && unsure[0].value == nil && unsure[0].detail == "Converting")
        #expect(activities(conversions: [job(.finished(file)), job(.failed("No"))]).isEmpty)
    }

    @Test func keepAwake() {
        #expect(activities(awake: .stopped).first?.value == "On")
        #expect(activities(awake: .stopped).first?.detail == "Until you turn it off")
    }

    /// One that needs you doesn't look like one that's working.
    @Test func claudeSessions() throws {
        func session(_ id: Int, _ status: String) throws -> ClaudeSession {
            try #require(ClaudeSession(json: Data(#"{"pid":\#(id),"sessionId":"\#(id)","cwd":"/x/hop","status":"\#(status)"}"#.utf8)))
        }
        func card(_ all: [ClaudeSession]) -> Island.Activity? {
            Island.activities(focus: nil, remaining: 0, conversions: [], downloads: [], awake: nil, awakeSummary: nil, claude: ClaudeSession.sorted(all)).first
        }
        #expect(try card([session(1, "idle")]) == nil)
        #expect(try card([session(1, "busy")])?.words == "Working")
        #expect(try card([session(1, "busy"), session(2, "busy")])?.words == "2 working")
        let waiting = try card([session(1, "busy"), session(2, "waiting")])
        #expect(waiting?.words == "Needs you" && waiting?.detail == "Needs you \u{00B7} 1 more")
    }

    @Test func mediaPlayerGetsVideoAndAudioOnly() {
        func can(_ name: String) -> Bool { MediaPlayerApp.canPlay(URL(filePath: "/x/" + name)) }
        #expect(can("Trip.mov") && can("Film.MKV") && can("Show.webm") && can("Song.mp3") && can("Song.flac"))
        #expect(!can("index.ts") && !can("notes.txt") && !can("Photo.heic") && !can("README"))
    }

    @Test func messagesGetTheRoomTheyNeed() {
        let short = IslandModel.Message(text: "Copied", symbol: "checkmark").size
        let long = IslandModel.Message(text: String(repeating: "A longer thing to say. ", count: 10), symbol: "checkmark").size
        #expect(short.height == 42 && short.width < 200)
        #expect(long.height > 60 && long.width < 560)
        let choice = FocusNextPanel.Choice(title: "Show", symbol: "folder") {}
        #expect(IslandModel.Message(text: "Copied", symbol: "checkmark", choices: [choice]).size.width > short.width)
    }

    /// Once it has been shown a while, a choice waits beside the camera, ahead of the rest.
    @Test func anOfferWaits() {
        let model = IslandModel()
        model.activities = [.init(.awake, "Awake", value: "On")]
        model.offer = .init(text: "Focus done", symbol: "checkmark", asks: true)
        #expect(Island.beside(model.atRest)?.kind == .over)
        model.activities = []
        #expect(model.wanted == .beside)
        model.offer = nil
        #expect(model.wanted == .rest)
    }

    /// Without the island up, whoever asked shows it their own way.
    @Test func saysNoWhenItIsntThere() {
        let island = IslandController()
        #expect(!island.say("Hello", symbol: "checkmark"))
        #expect(!island.offer("Done", symbol: "checkmark", choices: []))
        let words = DictateAnywhere.Words()
        #expect(!island.dictate(words))
    }

    @Test func tuckedAwayItStaysInTheNotchUntilThereIsAReason() {
        let island = IslandController(), model = island.model
        let song = Island.Activity(.music, "Song"), focus = Island.Activity(.focus, "Essay"), claude = Island.Activity(.claude, "hop")
        island.set([song, focus])
        #expect(model.wanted == .beside)
        island.swiped(.up)
        #expect(model.isTucked && model.wanted == .rest)
        // The next song, or Claude getting to work, isn't one; nor is what was going on already.
        island.set([Island.Activity(.music, "Another"), focus, claude])
        #expect(model.wanted == .rest)
        // Open, everything's on it.
        model.isOpen = true
        #expect(model.wanted == .open(.home, cards: 3))
        // Scrolling up closes it, and the rest of the same turn of a wheel doesn't tuck it.
        model.isTucked = false
        island.swiped(.up)
        island.swiped(.up)
        #expect(!model.isOpen && !model.isTucked)
        island.tuck()
        island.set([focus, Island.Activity(.convert, "Trip.mov")])
        #expect(!model.isTucked && model.wanted == .beside)
    }

    @Test func aSwipeRightPutsItAwayAndLeftBringsItBack() {
        let island = IslandController(), model = island.model
        island.measured(.open)
        // With nothing there, there's nothing to put away.
        island.swiped(.right)
        #expect(!model.isTucked)
        island.set([Island.Activity(.music, "Song")])
        island.swiped(.left)
        #expect(model.wanted == .beside && !model.isOpen)
        island.swiped(.right)
        #expect(model.isTucked && model.wanted == .rest)
        island.swiped(.right)
        #expect(model.isTucked)
        island.swiped(.left)
        #expect(!model.isTucked && !model.isOpen && model.wanted == .beside)
        // Open, right closes the page and leaves the side; left does nothing.
        model.isOpen = true
        island.swiped(.left)
        #expect(model.isOpen)
        island.swiped(.right)
        #expect(!model.isOpen && model.wanted == .beside)
    }

    @Test func aSwipeLeftPullsItOutOverAnAppsMenus() async throws {
        let island = IslandController(), model = island.model
        // A wheel's extra turns are ignored for a moment.
        func settle() async throws { try await Task.sleep(for: .milliseconds(650)) }
        island.measured(.init(left: 30, right: 10))
        island.swiped(.left)
        #expect(!island.isPulledOut) // nothing going on, so nothing to pull out
        island.set([Island.Activity(.music, "Song")])
        // No room, so nothing shows, and a swipe right has nothing to put away.
        island.swiped(.right)
        #expect(!model.isTucked)
        island.swiped(.left)
        #expect(island.isPulledOut && !model.isOpen && !model.isTucked)
        // Right puts it back, once for all of a wheel's turns.
        island.swiped(.right)
        island.swiped(.right)
        #expect(!island.isPulledOut && !model.isTucked)
        try await settle()
        // Tucked away where there was room, it still comes back where there's none.
        island.tuck()
        island.swiped(.left)
        #expect(island.isPulledOut && !model.isTucked)
        island.appChanged()
        #expect(!island.isPulledOut)
        try await settle()
        // With room for its symbol, that's what comes back first, then the rest.
        island.measured(.init(left: 40, right: 0))
        island.tuck()
        island.swiped(.left)
        #expect(!model.isTucked && !island.isPulledOut)
        try await settle()
        island.swiped(.left)
        #expect(island.isPulledOut)
    }

    @Test func pulledOutItKeepsOffTheIcons() {
        #expect(Island.layout(in: Island.pulledOut(.init(left: 30, right: 10))) == .left)
        #expect(Island.layout(in: Island.pulledOut(.init(left: 0, right: 70))) == .split)
        let roomy = Island.Sides(left: 0, right: 120)
        #expect(Island.pulledOut(roomy) == roomy && Island.fits(in: roomy))
    }

    /// Through the window, as they come from a trackpad.
    @Test func swipesReachIt() throws {
        let panel = IslandPanel(rootView: IslandView(model: IslandModel()))
        var ways: [Swipe.Way] = []
        panel.host.swiped = { ways.append($0) }
        func swipe(x: Int32, y: Int32) throws {
            for (phase, steps) in [(CGScrollPhase.began, 1), (.changed, 8), (.ended, 1)] {
                for _ in 0..<steps {
                    let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
                    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
                    let sent = try #require(NSEvent(cgEvent: event))
                    // As natural scrolling is set on this Mac or isn't.
                    let sign = sent.isDirectionInvertedFromDevice ? 1.0 : -1.0
                    if phase == .changed { #expect(sent.scrollingDeltaX * sign == Double(x) * sign && sent.phase == .changed) }
                    if panel.host.follow(sent) { continue }
                    panel.host.scrollWheel(with: sent)
                }
            }
        }
        try swipe(x: 10, y: 1)
        try swipe(x: -10, y: 1)
        #expect(ways.count == 2 && Set(ways) == [.left, .right])
        ways = []
        try swipe(x: 1, y: 10)
        #expect(ways.count == 1 && (ways == [.up] || ways == [.down]))
    }

    /// On the press, wherever it is on the shape: while it grows, a tap on the drawing can miss.
    @Test(.enabled(if: NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }, "needs a notch"))
    func aPressOpensItAsItPopsOut() throws {
        let island = IslandController()
        var pointer = CGPoint.zero
        island.mayShow = true
        island.isCovered = { _ in false }
        island.pointerAt = { pointer }
        island.update()
        let panel = try #require(island.panel)
        panel.alphaValue = 0.01
        defer { island.close(); panel.orderOut(nil) }
        #expect(!island.pressed()) // the pointer is elsewhere
        pointer = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - 5)
        panel.host.pointerMoved()
        #expect(island.pressed() && island.model.isOpen)
        #expect(!island.pressed()) // open, the click is for what's in it
    }

    @Test(.enabled(if: NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }, "needs a notch"))
    func hidesForFullScreenApps() throws {
        let island = IslandController()
        var isFull = false
        island.mayShow = true
        island.isCovered = { _ in isFull }
        island.update()
        let panel = try #require(island.panel)
        panel.alphaValue = 0.01
        defer { island.close(); panel.orderOut(nil) }
        #expect(panel.isVisible)
        isFull = true
        island.update()
        #expect(!panel.isVisible)
        isFull = false
        island.update()
        #expect(panel.isVisible)
    }

    @Test func toolsAreRealAndFitTheGrid() {
        #expect(IslandTool.top(IslandTool.allCases).count == 12) // three full rows
        for tool in IslandTool.allCases {
            // Inside one that's on All Tools, and has a page to be on.
            if let parent = tool.parent { #expect(parent.parent == nil && parent.page != nil, "\(tool)") }
            if let page = tool.page, let parent = tool.parent { #expect(page.back == parent.page, "\(tool)") }
        }
        // With nothing left in it, it goes too.
        #expect(!IslandTool.top(IslandTool.allCases.filter { $0.parent != .controls }).contains(.controls))
        #expect(IslandTool.top(IslandTool.allCases.filter { $0.parent != .files }).contains(.files))
        for tool in IslandTool.allCases {
            #expect(NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil) != nil, "\(tool)")
        }
        // Found by name.
        for name in ["Toggle Dark Mode", "Toggle Microphone", "Sleep Displays", "Lock Screen"] {
            #expect(SystemCommand.all.contains { $0.name == name })
        }
    }

    @Test func everyWindowLayoutHasATile() {
        let shown = IslandWindows.rows.flatMap { $0 }
        #expect(shown.count == WindowLayout.allCases.count && Set(shown) == Set(WindowLayout.allCases))
    }

    @Test func helpersCountAsTheirApp() {
        #expect(ProcessOwner(path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper") == ProcessOwner(path: "/Applications/Claude.app/Contents/MacOS/Claude"))
        #expect(ProcessOwner(path: "/Applications/Claude.app/Contents/MacOS/Claude").name == "Claude")
        #expect(ProcessOwner(path: "/usr/sbin/mDNSResponder").name == "macOS" && ProcessOwner(path: "/opt/homebrew/bin/node").name == "node")
        #expect(ProcessOwner(path: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking").name == "Safari and web views")
    }

    @Test func aToolWithAPageStaysOpen() {
        let model = IslandModel()
        var log: [String] = []
        model.go = { log.append("go \($0)") }
        model.close = { log.append("close") }
        model.use = { log.append("use \($0)") }
        model.choose(.system)
        model.choose(.askClaude)
        #expect(log == ["go system", "close", "use askClaude"])
    }

    @Test func toolsShowTheirShortcuts() throws {
        let name = "island-shortcuts-test", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // Hop's own, for what Hop already had one for; nothing for the rest until it's set.
        #expect(IslandTool.shortcuts(defaults)[.askClaude] == "\u{2325}\u{21E7}Space")
        #expect(IslandTool.shortcuts(defaults)[.timer] == nil)
        var bindings = Bindings()
        try bindings.setShortcut(IslandTool.suggested[IslandTool.timer.key], for: IslandTool.timer.key)
        bindings.save(to: defaults)
        #expect(IslandTool.shortcuts(defaults)[.timer] == "\u{2303}\u{2325}T")
    }

    @Test func suggestedShortcutsDontClash() {
        let suggested = IslandTool.suggested
        #expect(Set(suggested.values).count == suggested.count)
        #expect(Set(suggested.values).isDisjoint(with: ShortcutAction.allCases.compactMap(\.defaultShortcut)))
        #expect(Set(suggested.keys).isSubset(of: IslandTool.keys))
        for key in IslandTool.keys { #expect(IslandTool.title(forKey: key) != nil) }
        #expect(IslandTool(key: "app:/Applications/Music.app") == nil && IslandTool(key: "island:lock") == .lock)
    }

    @Test func toolsAsChosen() throws {
        let name = "island-tools-test", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(IslandTool.chosen(defaults) == IslandTool.allCases.filter(\.isAvailable) && IslandTool.chosenHome(defaults) == IslandTool.home)
        defaults.set(["lock"], forKey: IslandTool.hiddenKey)
        defaults.set(["music", "files", "timer", "lock"], forKey: IslandTool.homeKey)
        #expect(!IslandTool.chosen(defaults).contains(.lock) && IslandTool.chosen(defaults, withHidden: true).contains(.lock))
        #expect(IslandTool.chosenHome(defaults) == [.music, .files, .timer, .lock])
        defaults.set(["music", "music", "timer", "lock"], forKey: IslandTool.homeKey)
        #expect(IslandTool.chosenHome(defaults) == IslandTool.home)
        defaults.set(["awake"], forKey: Island.Activity.Kind.quietKey)
        #expect(Island.Activity.Kind.quiet(defaults) == [.awake])
        #expect(Set(Island.Activity.Kind.groups.flatMap(\.kinds)) == Set(Island.Activity.Kind.allCases).subtracting([.over]))
    }

    @Test func theShelfRemembers() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = folder.appending(path: "one.txt"), two = folder.appending(path: "two.txt")
        for file in [one, two] { try Data("x".utf8).write(to: file) }
        let store = ShelfStore(folder: folder)
        store.add([one])
        store.add([two])
        store.add([one])
        #expect(store.files.map(\.lastPathComponent) == ["one.txt", "two.txt"])
        // One is renamed and the other deleted.
        try FileManager.default.moveItem(at: one, to: folder.appending(path: "new.txt"))
        try FileManager.default.removeItem(at: two)
        #expect(ShelfStore(folder: folder).files.map(\.lastPathComponent) == ["new.txt"])
        store.clear()
        #expect(ShelfStore(folder: folder).files.isEmpty)
    }
}
