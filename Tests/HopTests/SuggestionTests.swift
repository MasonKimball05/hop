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
