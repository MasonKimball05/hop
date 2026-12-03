import Testing
@testable import Hop
@testable import HopCore

@MainActor
@Suite(.serialized) struct IntegrationTests {
    /// Someone with none of the other apps never sees a command that needs one.
    @Test func withoutIntegrationsNoCommandMentionsThem() {
        Integrations.pretend([])
        defer { Integrations.refresh() }
        let model = LauncherModel()
        let words = ["Daybook", "Eclipse", "Job Tracker", "homebase", "Media Player", "desktop"]
        for command in model.commands {
            let text = command.name + " " + command.subtitle
            #expect(!words.contains { text.localizedCaseInsensitiveContains($0) }, "\(command.name): \(command.subtitle)")
        }
        #expect(model.commands.contains { $0.name == "Focus Timer" })
    }

    @Test func eachIntegrationBringsItsCommands() {
        defer { Integrations.refresh() }
        Integrations.pretend([.daybook])
        let names = Set(LauncherModel().commands.map(\.name))
        #expect(names.isSuperset(of: ["Daybook", "Add Task", "Due Dates to Daybook"]))
        #expect(!names.contains("Eclipse Tabs"))
        Integrations.pretend(Set(Integration.allCases))
        let all = Set(LauncherModel().commands.map(\.name))
        #expect(all.isSuperset(of: ["Eclipse Tabs", "Library", "Jobs", "Homebase", "Daybook"]))
    }

    /// Save to Wort is offered on German and English translations only with Wort here.
    @Test func saveToWortNeedsWort() {
        defer { Integrations.refresh() }
        let model = LauncherModel()
        Integrations.pretend([])
        #expect(model.wortAction(source: "house", result: "Haus", target: "de") == nil)
        Integrations.pretend([.wort])
        #expect(model.wortAction(source: "house", result: "Haus", target: "de")?.title == "Save to Wort")
        #expect(model.wortAction(source: "house", result: "maison", target: "fr") == nil)
    }
}

@MainActor
@Suite struct TypedQuestionTests {
    /// Typing a command's name runs the command instead of asking Claude it.
    @Test func aCommandsNameIsNotAQuestion() {
        let model = LauncherModel()
        model.query = "Ask Claude"
        model.refresh()
        #expect(!model.rows.contains { $0.id == "ask" })
        #expect(model.rows.first?.title == "Ask Claude")
        model.query = "ask why is this red"
        model.refresh()
        #expect(model.rows.first?.id == "ask")
    }
}

@MainActor
@Suite struct WindowLayoutCommandTests {
    /// Window layouts are found by name like the other system commands.
    @Test func layoutsAreFoundByName() {
        let model = LauncherModel()
        for (typed, title) in [("left half", "Left Half"), ("maximize", "Maximize Window"), ("next display", "Move Window to Next Display")] {
            model.query = typed
            model.refresh()
            #expect(model.rows.prefix(3).contains { $0.title == title }, "\(typed) \u{2192} \(model.rows.prefix(3).map(\.title))")
        }
    }
}
