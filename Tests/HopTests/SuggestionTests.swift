import AppKit
import Testing
@testable import Hop
@testable import HopCore

@MainActor
@Suite(.serialized) struct SuggestionTests {
    private func withPins(_ pins: [String], _ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: Pins.defaultsKey)
        defer { defaults.set(saved, forKey: Pins.defaultsKey) }
        Pins(pins).save()
        try body()
    }

    private func suggestions(_ keys: [String]) -> Suggestions {
        var out = Suggestions()
        out.keys = keys
        return out
    }

    @Test func pinsThenSuggestionsLeadAnEmptyLauncherOnceEach() throws {
        try withPins(["cmd:Ports", "sys:Left Half"]) {
            let model = LauncherModel()
            model.suggestions = suggestions(["cmd:Ports", "cmd:Ask Claude", "cmd:Snippets"])
            model.refresh()
            let start = try #require(model.rows.firstIndex { $0.section == "Pinned" })
            #expect(model.rows[start..<(start + 4)].map(\.id) == ["cmd:Ports", "sys:Left Half", "cmd:Ask Claude", "cmd:Snippets"])
            #expect(model.rows.compactMap(\.section) == ["Pinned", "Suggested", "Commands", "Apps"])
            #expect(Set(model.rows.map(\.id)).count == model.rows.count)
            // Only with nothing typed.
            model.query = "ports"
            #expect(model.rows.allSatisfy { $0.section == nil })
        }
    }

    @Test func pinningMovesTheResultToTheTopStraightAway() throws {
        try withPins([]) {
            let model = LauncherModel()
            model.refresh()
            model.showActions(at: try #require(model.rows.firstIndex { $0.id == "cmd:Ports" }))
            let pin = try #require(model.selectedActions.firstIndex { $0.title == "Pin" })
            model.performAction(at: pin)
            #expect(Pins.load().keys == ["cmd:Ports"])
            #expect(model.rows.first { $0.section == "Pinned" }?.id == "cmd:Ports")
            #expect(model.selectedRow?.id == "cmd:Ports" && !model.actionsShown)
        }
    }

    private func withHidden(_ keys: [String], _ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: HiddenCommands.defaultsKey)
        defer { defaults.set(saved, forKey: HiddenCommands.defaultsKey) }
        HiddenCommands(keys).save()
        try body()
    }

    @Test func hidingACommandMovesItBelowTheAppsAndTypingStillFindsIt() throws {
        try withPins([]) {
            try withHidden([]) {
                let model = LauncherModel()
                model.refresh()
                let index = try #require(model.rows.firstIndex { $0.id == "cmd:Quiz Me" })
                model.showActions(at: index)
                #expect(!model.selectedActions.contains { $0.title == "Show in Commands" })
                let hide = try #require(model.selectedActions.firstIndex { $0.title == "Hide from Commands" })
                model.performAction(at: hide)
                #expect(HiddenCommands.load().keys == ["cmd:Quiz Me"])
                #expect(model.selection == index && model.selectedRow?.id != "cmd:Quiz Me")  // (the next one along)
                #expect(model.rows.compactMap(\.section) == ["Commands", "Apps", "Hidden Commands"])
                let hidden = try #require(model.rows.firstIndex { $0.id == "cmd:Quiz Me" })
                #expect(model.rows[hidden].section == "Hidden Commands" && hidden == model.rows.count - 1)
                #expect(Set(model.rows.map(\.id)).count == model.rows.count)
                model.query = "quiz me"
                #expect(model.rows.first?.id == "cmd:Quiz Me")
                // And back
                model.query = ""
                model.showActions(at: hidden)
                let show = try #require(model.selectedActions.firstIndex { $0.title == "Show in Commands" })
                model.performAction(at: show)
                #expect(HiddenCommands.load().keys.isEmpty && !model.rows.contains { $0.section == "Hidden Commands" })
                // Pinned, it's only among the pins
                Pins(["cmd:Quiz Me"]).save()
                HiddenCommands(["cmd:Quiz Me"]).save()
                model.refresh()
                #expect(model.rows.filter { $0.id == "cmd:Quiz Me" }.map(\.section) == ["Pinned"])
                #expect(!model.rows.contains { $0.section == "Hidden Commands" })
            }
        }
    }

    @Test func aCommandThatTakesTextOpensItsOwnPage() throws {
        let model = LauncherModel()
        model.refresh()
        model.selection = try #require(model.rows.firstIndex { $0.id == "cmd:Check Site" })
        model.performSelected()
        let page = try #require({ if case .command(let page) = model.mode { page } else { nil } }())
        #expect(page.name == "Check Site" && model.mode.title == "Check Site" && model.query.isEmpty)
        #expect(model.placeholder.hasPrefix("A site"))
        #expect(model.rows.map(\.id) == ["page-prompt"])  // (what to type, and nothing else)
        model.query = "example.com"
        #expect(model.rows.map(\.id) == ["checkup:example.com"])
        model.escape()
        model.escape()
        #expect(model.mode == .search)
        // Focus Timer's page starts the timer from what's typed there.
        model.enter(.command(try #require(model.commands.first { $0.name == "Focus Timer" }?.page)))
        model.query = "45m calc"
        #expect(model.rows.first?.id == "focus-start" && model.rows.count == 1)
        // Its word typed in the search offers the page.
        model.enter(.search)
        model.query = "check "
        #expect(model.rows.first?.id == "waiting:Check Site" && !model.rows.contains { $0.id == "cmd:Check Site" })
        model.performSelected()
        #expect(model.mode.title == "Check Site")
        // Typed in full in the search, it still runs straight away.
        model.enter(.search)
        model.query = "check example.com"
        #expect(model.rows.first?.id == "checkup:example.com")
    }

    private func withFocusApps(_ kept: FocusApps, _ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: FocusApps.defaultsKey)
        defer { defaults.set(saved, forKey: FocusApps.defaultsKey) }
        kept.save()
        try body()
    }

    @Test func aFocusSessionLeadsWithWhatIsKeptForIt() throws {
        try withPins(["cmd:Ports", "cmd:Snippets"]) {
            try withFocusApps(FocusApps([.init(name: "calc", keys: ["cmd:Ask Claude", "cmd:Ports"])])) {
                let model = LauncherModel()
                model.refresh()
                #expect(!model.rows.contains { $0.section?.hasPrefix("Focus") == true })
                model.focusStatus = { (FocusSession(label: "calc", space: nil), 600) }
                model.refresh()
                let start = try #require(model.rows.firstIndex { $0.section == "Focus on Calc" })
                #expect(model.rows[start..<(start + 3)].map(\.id) == ["cmd:Ask Claude", "cmd:Ports", "cmd:Snippets"])
                #expect(model.rows[start + 2].section == "Pinned" && Set(model.rows.map(\.id)).count == model.rows.count)
                #expect(!model.suggestions(Habits(), at: Moment()).keys.contains("cmd:Ask Claude"))
            }
        }
    }

    @Test func pinningForASessionFromTheActionList() throws {
        try withPins([]) {
            try withFocusApps(FocusApps()) {
                let model = LauncherModel()
                model.refresh()
                model.showActions(at: try #require(model.rows.firstIndex { $0.id == "cmd:Ports" }))
                #expect(!model.selectedActions.contains { $0.title.contains("Sessions") }) // only during one
                model.closeActions()
                model.focusStatus = { (FocusSession(label: "calc", space: nil), 600) }
                model.refresh()
                for (title, left) in [("Pin for Calc Sessions", ["cmd:Ports"]), ("Unpin from Calc Sessions", [])] {
                    model.showActions(at: try #require(model.rows.firstIndex { $0.id == "cmd:Ports" }))
                    let action = try #require(model.selectedActions.firstIndex { $0.title == title })
                    model.performAction(at: action)
                    #expect(model.focusRows().map(\.id) == left)
                }
            }
        }
    }

    @Test func aSessionStartedInEclipseCounts() {
        let before = Integrations.detected
        defer { Integrations.pretend(before) }
        let model = LauncherModel()
        func eclipse(until: TimeInterval) -> Eclipse.Session {
            var session = Eclipse.Session(spaces: [], tabs: [], history: [])
            session.focus = .init(until: .now.addingTimeInterval(until), space: "School")
            return session
        }
        Integrations.pretend([.eclipse])
        model.eclipse = eclipse(until: 60)
        #expect(model.focusSession == FocusSession(label: nil, space: "School"))
        model.focusStatus = { (FocusSession(label: "calc", space: nil), 600) } // Hop's own wins
        #expect(model.focusSession?.label == "calc")
        model.focusStatus = { nil }
        model.eclipse = eclipse(until: -1) // over
        #expect(model.focusSession == nil)
        model.eclipse = eclipse(until: 60)
        Integrations.pretend([]) // not installed
        #expect(model.focusSession == nil)
    }

    @Test func rightClickOpensThatRowsActions() {
        withPins([]) {
            let model = LauncherModel()
            model.refresh()
            model.showActions(at: 2)
            #expect(model.selection == 2 && model.actionsShown)
            model.showActions(at: 4) // another row while it's open
            #expect(model.selection == 4 && model.actionsShown)
            model.closeActions()
            model.showActions(at: 9999)
            #expect(model.selection == 4 && !model.actionsShown)
            // Nothing to list: selected, and any open list closed.
            model.query = "f zzzz-no-such-file"
            if let status = model.rows.firstIndex(where: { $0.id == "files-status" }) {
                model.showActions(at: status)
                #expect(model.selection == status && !model.actionsShown)
            }
        }
    }

    @Test func anyClickOutsideTheListClosesIt() {
        withPins([]) {
            let model = LauncherModel()
            model.refresh()
            model.actionsFrame = CGRect(x: 200, y: 100, width: 290, height: 200)
            #expect(!model.clicked(at: .zero, isRightClick: false)) // nothing open: not ours
            for point in [CGPoint(x: 300, y: 20), CGPoint(x: 300, y: 450), CGPoint(x: 20, y: 200)] { // search, footer, a row
                model.showActions(at: 2)
                #expect(model.clicked(at: point, isRightClick: false) && !model.actionsShown)
            }
            model.showActions(at: 2)
            #expect(!model.clicked(at: CGPoint(x: 300, y: 200), isRightClick: false) && model.actionsShown) // in the list
            #expect(!model.clicked(at: .zero, isRightClick: true) && !model.actionsShown) // closes, and goes on
        }
    }

    @Test func theActionListStaysInsideTheLauncher() {
        let space = CGSize(width: 720, height: 356), list = CGSize(width: 290, height: 200)
        #expect(ActionPlacement.origin(for: list, at: nil, in: space) == CGPoint(x: 420, y: 146))
        #expect(ActionPlacement.origin(for: list, at: CGPoint(x: 100, y: 50), in: space) == CGPoint(x: 100, y: 50))
        #expect(ActionPlacement.origin(for: list, at: CGPoint(x: 700, y: 340), in: space) == CGPoint(x: 420, y: 146))
        // Taller than the space: the top shows.
        #expect(ActionPlacement.origin(for: CGSize(width: 290, height: 500), at: CGPoint(x: 5, y: 80), in: space) == CGPoint(x: 10, y: 10))
    }

    @Test func watchingForErrorsIsSuggestedOnlyWhileItIsOff() {
        withPins(["cmd:Ask Claude"]) {
            let model = LauncherModel()
            var on = false
            model.isWatchingErrors = { on }
            model.watchErrors = { on = $0 }
            let editor = "app:/Applications/Test Editor.app"
            model.workflows = [editor: AppWorkflow(.coding, .editor)]
            let key = "cmd:" + LauncherModel.watchErrorsCommand
            let off = model.suggestions(Habits(), at: Moment(front: editor)).keys
            #expect(off.contains(key) && !off.contains("cmd:Ask Claude")) // pinned already
            model.rows(forKeys: [key]).first?.action?()
            #expect(on)
            #expect(!model.suggestions(Habits(), at: Moment(front: editor)).keys.contains(key))
        }
    }

    @Test func everyWorkflowCommandIsARealCommand() {
        let model = LauncherModel()
        let names = Set(model.commands.map(\.name))
        for kind in [AppWorkflow.Kind.coding, .writing, .design, .browsing] {
            #expect(Set(kind.commands).isSubset(of: names), "\(kind)")
        }
    }

    @Test func findsAppsByWhereTheyReallyAre() {
        let safari = AppEntry(name: "Safari", url: URL(filePath: "/Applications/Safari.app"))
        let found = LauncherModel.describe([safari])
        #expect(found.keys[LauncherModel.realPath(safari.url)] == "app:/Applications/Safari.app")
        if FileManager.default.fileExists(atPath: safari.url.path) {
            #expect(found.workflows["app:/Applications/Safari.app"]?.kind == .browsing)
        }
    }

    @Test func forgettingDeletesTheFile() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "hop-habits-\(UUID().uuidString)/habits.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = HabitStore(file: file)
        store.chose("cmd:Ports")
        store.save()
        #expect(HabitStore(file: file).habits.times["cmd:Ports"] != nil)
        store.forget()
        #expect(store.habits.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        store.save()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
