import Foundation
import Testing
@testable import Hop
@testable import HopCore

@MainActor
@Suite(.serialized) struct ExtensionLauncherTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "hop-ext-launcher-\(UUID().uuidString)")

    /// A folder extension with a toast command that takes text and a list command.
    func install() throws -> HopExtension {
        let ext = folder.appending(path: "Tester")
        try FileManager.default.createDirectory(at: ext, withIntermediateDirectories: true)
        try """
        {"name": "Tester", "commands": [
          {"name": "Shout", "keyword": "sh!", "run": "shout.sh", "argument": {"placeholder": "words"}},
          {"name": "Fruit List", "run": "fruit.sh", "output": "list"}]}
        """.write(to: ext.appending(path: "extension.json"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho \"$1\" | tr a-z A-Z\n".write(to: ext.appending(path: "shout.sh"), atomically: true, encoding: .utf8)
        try """
        #!/bin/sh
        echo '{"items": [{"title": "Apple", "actions": [{"copy": "apple"}]}, {"title": "Banana"}, {"title": "Cherry"}]}'
        """.write(to: ext.appending(path: "fruit.sh"), atomically: true, encoding: .utf8)
        for script in ["shout.sh", "fruit.sh"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ext.appending(path: script).path)
        }
        ExtensionStore.folder = folder
        ExtensionStore.reload()
        return try #require(ExtensionStore.ext(id: "Tester"))
    }

    func cleanUp() {
        ExtensionStore.turnOff(id: "Tester")
        ExtensionStore.folder = Extensions.folder
        ExtensionStore.reload()
        try? FileManager.default.removeItem(at: folder)
        Self.removeData("Tester")
    }

    /// The data folder the runner makes for each extension it runs.
    nonisolated static func removeData(_ id: String) {
        try? FileManager.default.removeItem(at: Extensions.dataFolder(for: id))
        let root = Extensions.dataFolder(for: id).deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func titles(_ model: LauncherModel, typing text: String) -> [String] {
        model.query = text
        model.refresh()
        return model.rows.map(\.title)
    }

    @Test func offUntilTurnedOnAndOffAgainWhenChanged() throws {
        let ext = try install()
        defer { cleanUp() }
        let model = LauncherModel()
        #expect(ExtensionStore.status(ext) == .off)
        #expect(!titles(model, typing: "fruit list").contains("Fruit List"))

        ExtensionStore.setOn(true, ext)
        #expect(ExtensionStore.status(ext) == .on)
        #expect(titles(model, typing: "fruit list").contains("Fruit List"))
        #expect(titles(model, typing: "sh! hello").first == "Shout: hello")

        try "#!/bin/sh\necho changed\n".write(to: folder.appending(path: "Tester/shout.sh"), atomically: true, encoding: .utf8)
        ExtensionStore.reload()
        let changed = try #require(ExtensionStore.ext(id: "Tester"))
        #expect(ExtensionStore.status(changed) == .changed)
        #expect(!titles(model, typing: "fruit list").contains("Fruit List"))
    }

    @Test func listCommandShowsAndFiltersItems() async throws {
        let ext = try install()
        defer { cleanUp() }
        ExtensionStore.setOn(true, ext)
        let model = LauncherModel()
        let command = try #require(ExtensionStore.commands.first { $0.spec.name == "Fruit List" })
        model.runExtension(command, argument: nil)
        for _ in 0..<100 where model.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.mode.title == "Fruit List")
        #expect(model.rows.map(\.title) == ["Apple", "Banana", "Cherry"])
        #expect(model.rows.first?.actionName == "Copy")
        model.query = "ban"
        #expect(model.rows.first?.title == "Banana")
    }

    @Test func runnerStopsSlowScripts() async throws {
        let script = folder.appending(path: "slow.sh")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); Self.removeData("slow") }
        try "#!/bin/sh\nsleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let command = ExtensionCommand(extensionID: "slow", extensionName: "Slow", folder: folder, script: script,
                                       spec: .init(name: "Slow", run: "slow.sh", timeout: 1))
        let started = Date.now
        let result = await ExtensionRunner.run(command, argument: nil)
        #expect(result.timedOut)
        #expect(result.failure == "It took too long and was stopped")
        #expect(Date.now.timeIntervalSince(started) < 5)
    }

    @Test func runnerPassesArgumentAndReportsErrors() async throws {
        let script = folder.appending(path: "echo.sh")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); Self.removeData("echo") }
        try "#!/bin/sh\n[ \"$1\" = fail ] && { echo 'No such thing' >&2; exit 2; }\necho \"$1|$HOP_ARGUMENT|$(basename \"$PWD\")\"\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let command = ExtensionCommand(extensionID: "echo", extensionName: "Echo", folder: folder, script: script,
                                       spec: .init(name: "Echo", run: "echo.sh"))
        let ok = await ExtensionRunner.run(command, argument: "hi there")
        #expect(ok.succeeded)
        #expect(ok.output == "hi there|hi there|\(folder.lastPathComponent)\n")
        let bad = await ExtensionRunner.run(command, argument: "fail")
        #expect(bad.failure == "No such thing")
    }
}

/// The runner's harder exits: a script that can't start, and one that leaves something
/// running with its output still open.
@Suite struct ExtensionRunnerEdgeTests {
    func command(_ body: String, id: String) throws -> ExtensionCommand {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hop-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "run.sh")
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return ExtensionCommand(extensionID: id, extensionName: id, folder: folder, script: script,
                                spec: .init(name: id, run: "run.sh", timeout: 3))
    }

    func cleanUp(_ command: ExtensionCommand) {
        try? FileManager.default.removeItem(at: command.folder)
        ExtensionLauncherTests.removeData(command.extensionID)
    }

    @Test func missingInterpreter() async throws {
        let command = try command("#!/no/such/interpreter\necho hi\n", id: "hop-test-missing")
        defer { cleanUp(command) }
        let result = await ExtensionRunner.run(command, argument: nil)
        #expect(!result.succeeded)
        #expect(result.failure?.isEmpty == false)
    }

    @Test func backgroundChildHoldingThePipes() async throws {
        let command = try command("#!/bin/sh\nsleep 20 &\necho hi\n", id: "hop-test-background")
        defer { cleanUp(command) }
        let started = Date.now
        let result = await ExtensionRunner.run(command, argument: nil)
        #expect(result.succeeded)
        #expect(result.output == "hi\n")
        // Not the 20 it would wait for the sleep; a busy computer can take a few.
        #expect(Date.now.timeIntervalSince(started) < 12)
    }

    @Test func tooMuchOutput() async throws {
        let command = try command("#!/bin/sh\nyes hello\n", id: "hop-test-flood")
        defer { cleanUp(command) }
        let result = await ExtensionRunner.run(command, argument: nil)
        #expect(result.overflowed)
        #expect(result.output.utf8.count == ExtensionRunner.outputLimit)
        #expect(result.failure?.contains("too much") == true)
    }
}

/// Import writes preferences to the given defaults (a scratch suite here, never Hop's).
@MainActor
@Suite struct SettingsImportTests {
    @Test func appliesFilteredPreferencesAndFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "hop-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "source"), config = root.appending(path: "config"), extensions = root.appending(path: "ext")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("[1]".utf8).write(to: source.appending(path: "snippets.json"))
        let backup = try SettingsBackup(hopVersion: "1.0.0", preferences: ["theme": "forest", "claudePath": "/tmp/evil"],
                                        configFolder: source, extensionsFolder: root.appending(path: "none"))
        let suite = "hop-import-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = try backup.importedPreferences()
        let summary = SettingsTransfer.summary(of: backup, preferences: ["homebaseURL": "http://box:8090"], file: "x.hopsettings")
        #expect(summary.contains("homebase: http://box:8090"))
        #expect(summary.contains("snippets"))
        try SettingsTransfer.apply(backup, preferences: preferences.merging(["claudePath": "/tmp/evil"]) { $1 }, to: defaults,
                                   configFolder: config, extensionsFolder: extensions)
        #expect(defaults.string(forKey: "theme") == "forest")
        #expect(defaults.string(forKey: "claudePath") == nil)
        #expect(try String(contentsOf: config.appending(path: "snippets.json"), encoding: .utf8) == "[1]")
    }
}

@MainActor
@Suite struct SettingsImportExtensionTests {
    /// An extension that comes in with an import starts off, even if one of the same
    /// name was on.
    @Test func importedExtensionsStartOff() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "hop-import-ext-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "Extensions")
        try FileManager.default.createDirectory(at: source.appending(path: "Weather"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: source.appending(path: "Weather/extension.json"))
        let backup = try SettingsBackup(hopVersion: "1.0.0", preferences: [:], configFolder: root.appending(path: "none"), extensionsFolder: source)
        let suite = "hop-import-ext-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["Weather": "abc", "Emoji": "def"], forKey: ExtensionStore.enabledKey)

        try SettingsTransfer.apply(backup, preferences: [:], to: defaults,
                                   configFolder: root.appending(path: "config"), extensionsFolder: root.appending(path: "ext"))
        #expect(defaults.dictionary(forKey: ExtensionStore.enabledKey) as? [String: String] == ["Emoji": "def"])
    }

    @Test func askErrorsAreLoggedByKindOnly() {
        #expect(AskModel.logLine("Claude Code isn\u{2019}t signed in. Run `claude`...") == "not signed in")
        #expect(AskModel.logLine("API Error: 429 rate limit for my secret question about taxes") == "usage or rate limit")
        #expect(AskModel.logLine("Something about /Users/me/Documents/private.pdf") == "other error")
    }
}
