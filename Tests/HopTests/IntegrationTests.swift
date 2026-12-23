import Foundation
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

@MainActor
@Suite(.serialized) struct PinnedTests {
    @Test func pinnedKeysBecomeRowsAndCommandKOffersPinning() {
        let saved = UserDefaults.standard.stringArray(forKey: Pins.defaultsKey)
        defer { UserDefaults.standard.set(saved, forKey: Pins.defaultsKey) }
        Pins(["sys:Left Half", "cmd:Focus Timer", "app:/Applications/No Such App.app"]).save()

        let model = LauncherModel()
        #expect(model.pinnedRows().map(\.title) == ["Left Half", "Focus Timer"])

        model.query = "left half"
        model.refresh()
        model.selection = model.rows.firstIndex { $0.title == "Left Half" } ?? 0
        #expect(model.selectedActions.map(\.title).contains("Unpin"))
        model.query = "maximize window"
        model.refresh()
        model.selection = model.rows.firstIndex { $0.title == "Maximize Window" } ?? 0
        #expect(model.selectedActions.map(\.title).contains("Pin"))
        // Answers to what was typed can't be pinned.
        model.query = "2+2"
        model.refresh()
        model.selection = model.rows.firstIndex { $0.id == "answer" } ?? 0
        #expect(!model.selectedActions.map(\.title).contains("Pin"))
    }
}

@MainActor
@Suite(.serialized) struct BindingsLauncherTests {
    /// Runs with no bindings saved, putting back whatever was there.
    private func withCleanBindings(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: Bindings.defaultsKey)
        defer { defaults.set(saved, forKey: Bindings.defaultsKey) }
        defaults.removeObject(forKey: Bindings.defaultsKey)
        try body()
    }

    @Test func aliasPutsItsResultFirst() throws {
        try withCleanBindings {
            var b = Bindings()
            try b.setAlias("mx", for: "sys:Maximize Window")
            b.save()
            let model = LauncherModel()
            model.didOpen()
            model.query = "mx"
            #expect(model.rows.first?.title == "Maximize Window")
            #expect(model.rows.first?.accessory == "mx")
        }
    }

    @Test func recordingAQuickKeyAndUsingIt() {
        withCleanBindings {
            let model = LauncherModel()
            var recording: [Bool] = []
            model.recordingKeys = { recording.append($0) }
            model.didOpen()
            model.enter(.setQuickKey("cmd:Search Files", "Search Files"))
            #expect(model.handleKey(keyCode: 8, modifiers: Shortcut.option, characters: "c"))
            #expect(model.bindings.key(forQuickKey: "c") == "cmd:Search Files")
            #expect(Bindings.load().key(forQuickKey: "c") == "cmd:Search Files")
            #expect(recording == [true, false])                // Hop's shortcuts paused, then back
            #expect(model.mode == .search)
            // ⌥C now runs it: Search Files opens its page.
            #expect(model.handleKey(keyCode: 8, modifiers: Shortcut.option, characters: "c"))
            #expect(model.mode.title == "Search Files")
            model.enter(.search)
            // ⌥ with a key that has nothing types as usual.
            #expect(!model.handleKey(keyCode: 14, modifiers: Shortcut.option, characters: "e"))
        }
    }

    @Test func recordingAShortcutRefusesHopsOwn() {
        withCleanBindings {
            let model = LauncherModel()
            model.didOpen()
            model.enter(.setShortcut("sys:Left Half", "Left Half"))
            let launcher = Shortcuts.load()[.launcher] ?? nil
            if let launcher {
                #expect(model.handleKey(keyCode: launcher.keyCode, modifiers: launcher.modifiers, characters: " "))
                #expect(model.bindings.shortcuts.isEmpty)
                #expect(model.message != nil)
            }
            #expect(model.handleKey(keyCode: 123, modifiers: Shortcut.control | Shortcut.option, characters: "\u{F702}"))
            #expect(model.bindings.shortcut(for: "sys:Left Half")?.display == "\u{2303}\u{2325}\u{2190}")
        }
    }

    @Test func commandNumberRunsThatRowAndTabCompletes() {
        withCleanBindings {
            let model = LauncherModel()
            model.didOpen()
            model.query = "search files"
            let index = model.rows.firstIndex { $0.title == "Search Files" } ?? 0
            #expect(index < 9)
            model.selection = index
            #expect(model.handleKey(keyCode: 48, modifiers: 0, characters: "\t"))
            #expect(model.query == "f ")
            model.query = "search files"
            let digit = LauncherModel.digitKeys.first { $0.value == index + 1 }!.key
            #expect(model.handleKey(keyCode: digit, modifiers: Shortcut.command, characters: "\(index + 1)"))
            #expect(model.mode.title == "Search Files")  // (Tab fills its word in; running it opens its page)
        }
    }

    @Test func picksUpWhereItWasLeftOnlyIfNothingWasChosen() {
        let model = LauncherModel()
        model.didOpen()
        model.query = "maximize"
        model.didClose()
        model.didOpen(resume: true)
        #expect(model.query == "maximize")
        model.didClose()
        model.didOpen()                                     // a fresh open never resumes
        #expect(model.query.isEmpty)
        model.query = "search files"
        model.performSelected()                             // chose something
        model.didClose()
        model.didOpen(resume: true)
        #expect(model.query.isEmpty)
    }

    @Test func aShortcutAnotherAppHasIsntSaved() {
        withCleanBindings {
            let model = LauncherModel()
            model.shortcutIsFree = { _ in false }
            model.didOpen()
            model.enter(.setShortcut("sys:Left Half", "Left Half"))
            #expect(model.handleKey(keyCode: 123, modifiers: Shortcut.control | Shortcut.option, characters: "\u{F702}"))
            #expect(model.bindings.shortcuts.isEmpty)
            #expect(model.message?.contains("Another app") == true)
            // Return and the arrows still work the list while recording.
            #expect(!model.handleKey(keyCode: 36, modifiers: 0, characters: "\r"))
            #expect(!model.handleKey(keyCode: 125, modifiers: 0, characters: nil))
        }
    }

    @Test func tabLeavesAnswersAlone() {
        let model = LauncherModel()
        model.didOpen()
        model.query = "2+2"
        model.selection = model.rows.firstIndex { $0.id == "answer" } ?? 0
        #expect(!model.handleKey(keyCode: 48, modifiers: 0, characters: "\t"))
        #expect(model.query == "2+2")
    }

    @Test func pasteAsPlainTextIsACommand() {
        let model = LauncherModel()
        model.didOpen()
        model.query = "plain text"
        #expect(model.rows.contains { $0.title == "Paste as Plain Text" })
    }
}

@MainActor
@Suite(.serialized) struct LittleKeysTests {
    @Test func upBringsBackTheLastSearch() {
        let model = LauncherModel()
        model.didOpen()
        model.query = "search files"
        model.performSelected()
        model.didOpen()
        #expect(model.handleKey(keyCode: 126, modifiers: 0, characters: nil))
        #expect(model.query == "search files")
    }

    @Test func commandReturnRunsTheSecondAction() {
        let model = LauncherModel()
        model.didOpen()
        model.query = "search files"
        model.selection = model.rows.firstIndex { $0.title == "Search Files" } ?? 0
        // A command has no second action of its own (pinning stays in ⌘K).
        #expect(model.secondaryAction == nil)
        model.addClip("hello")
        model.enter(.clipboard)
        #expect(model.secondaryAction?.title == "Copy")
        model.enter(.keys)                                   // plain rows: nothing to run
        #expect(model.handleKey(keyCode: 36, modifiers: Shortcut.command, characters: "\r"))
        #expect(model.mode == .keys)
    }

    @Test func commandCCopiesTheAnswerUnlessTextIsSelected() {
        let model = LauncherModel()
        var hid = false
        model.hide = { hid = true }
        model.didOpen()
        model.query = "6*7"
        model.selection = model.rows.firstIndex { $0.id == "answer" } ?? 0
        model.fieldHasSelection = { true }
        var copied: String?
        model.writeClipboard = { copied = $0 }
        #expect(!model.handleKey(keyCode: 8, modifiers: Shortcut.command, characters: "c"))
        model.fieldHasSelection = { false }
        #expect(model.handleKey(keyCode: 8, modifiers: Shortcut.command, characters: "c"))
        #expect(copied == "42")
        #expect(hid)
    }

    @Test func undoPutsBackADeletedClip() {
        let model = LauncherModel()
        model.didOpen()
        model.addClip("first")
        model.addClip("second")
        model.enter(.clipboard)
        model.selection = model.rows.firstIndex { $0.title == "first" } ?? 0
        model.deleteSelected()
        #expect(!model.clipboard.entries.contains { $0.text == "first" })
        #expect(model.message?.contains("\u{2318}Z") == true)
        #expect(model.handleKey(keyCode: 6, modifiers: Shortcut.command, characters: "z"))
        #expect(model.clipboard.entries.map(\.text) == ["second", "first"])
        #expect(!model.handleKey(keyCode: 6, modifiers: Shortcut.command, characters: "z"))   // nothing left: the field's own undo
    }

    @Test func commandSlashListsTheKeys() {
        let model = LauncherModel()
        model.didOpen()
        #expect(model.handleKey(keyCode: 44, modifiers: Shortcut.command, characters: "/"))
        #expect(model.mode == .keys)
        #expect(model.rows.contains { $0.accessory == "\u{2318}K" })
        model.query = "copy"
        #expect(model.rows.allSatisfy { "\($0.title) \($0.subtitle ?? "")".lowercased().contains("copy") })
    }
}

@Suite struct CustomThemeTests {
    @Test func savesAndReadsBackItsColours() throws {
        let theme = try #require(CustomTheme("#FF8800,#112233,#ABCDEF,dark"))
        #expect(theme.dark)
        #expect(theme.text == "#FF8800,#112233,#ABCDEF,dark")
        #expect(CustomTheme.starter.text == CustomTheme(CustomTheme.starter.text)?.text)
        #expect(CustomTheme("#FF8800,nope,#ABCDEF,dark") == nil)
        #expect(CustomTheme("") == nil)
        #expect(Theme.allCases.contains(.custom))
    }
}

@Suite struct CustomPresetTests {
    @Test func savesNamesAndCarriesOverAnOldCustomTheme() throws {
        let suite = "hop-presets-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(CustomPresets.load(from: defaults).isEmpty)
        defaults.set("#FF8800,#112233,#ABCDEF,light", forKey: Theme.customKey)
        let carried = CustomPresets.load(from: defaults)
        #expect(carried.map(\.name) == ["My Theme"])
        #expect(carried.first?.colors == "#FF8800,#112233,#ABCDEF,light")
        var presets = carried + [CustomPreset(name: "Theme 1", colors: CustomTheme.starter.text)]
        #expect(CustomPresets.newName(among: presets) == "Theme 2")
        presets[0].name = "Work"
        CustomPresets.save(presets, to: defaults)
        #expect(CustomPresets.load(from: defaults).map(\.name) == ["Work", "Theme 1"])
        #expect(!Theme.builtIn.contains(.custom))
    }
}

@MainActor
@Suite(.serialized) struct ShortcutClashTests {
    /// Runs with the default shortcuts and no bindings, putting back what was there.
    private func withCleanShortcuts(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = [Bindings.defaultsKey, Shortcuts.defaultsKey].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        for (key, _) in saved { defaults.removeObject(forKey: key) }
        try body()
    }

    @Test func resetTakesBackADefaultAResultWasGivenAndSaysSo() throws {
        try withCleanShortcuts {
            let explain = try #require(ShortcutAction.explain.defaultShortcut)
            let other = Shortcut(keyCode: 123, modifiers: Shortcut.control | Shortcut.option, key: "\u{2190}")
            var bindings = Bindings()
            try bindings.setShortcut(explain, for: "sys:Left Half")
            try bindings.setShortcut(other, for: "sys:Right Half")
            bindings.save()
            let settings = SettingsModel()
            var changed = 0
            settings.bindingsChanged = { changed += 1 }
            settings.titles = { _ in ["sys:Left Half": "Left Half"] }
            settings.resetToDefaults()
            #expect(settings.shortcuts[.explain] == .some(explain))
            #expect(Bindings.load().shortcut(for: "sys:Left Half") == nil)
            #expect(Bindings.load().shortcut(for: "sys:Right Half") == other)   // no clash: kept
            #expect(settings.recordingMessage?.contains("Left Half") == true)
            #expect(changed == 1)
        }
    }

    @Test func assignRefusesAResultsShortcut() throws {
        try withCleanShortcuts {
            var bindings = Bindings()
            try bindings.setShortcut(WelcomeModel.commandSpace, for: "sys:Left Half")
            bindings.save()
            let settings = SettingsModel()
            let before = settings.shortcuts[.launcher]
            settings.assign(.launcher, WelcomeModel.commandSpace)
            #expect(settings.shortcuts[.launcher] == before)
            #expect(settings.recordingMessage != nil)
        }
    }

    @Test func quickKeysStayOutOfTheWayWhileTypingAnAlias() throws {
        try withCleanShortcuts {
            var bindings = Bindings()
            try bindings.setQuickKey("c", for: "cmd:Search Files")
            bindings.save()
            let model = LauncherModel()
            model.didOpen()
            model.enter(.setAlias("sys:Left Half", "Left Half"))
            #expect(!model.handleKey(keyCode: 8, modifiers: Shortcut.option, characters: "c"))
            #expect(model.mode == .setAlias("sys:Left Half", "Left Half"))
        }
    }
}
