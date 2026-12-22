import Foundation
import Testing
@testable import HopCore

@Suite struct HopLogTests {
    func temp() -> URL { FileManager.default.temporaryDirectory.appending(path: "hop-log-\(UUID().uuidString)") }

    @Test func writesLinesWithHomeShortened() {
        let log = HopLog(folder: temp())
        log.info("Opened \(NSHomeDirectory())/Documents/x.txt")
        log.error("Two\nlines")
        let lines = log.tail(10)
        #expect(lines.count == 2)
        #expect(lines[0].contains("INFO Opened ~/Documents/x.txt"))
        #expect(!lines[0].contains(NSHomeDirectory()))
        #expect(lines[1].hasSuffix("ERROR Two \u{21B5} lines"))
    }

    @Test func startsOverPastItsLimit() {
        let folder = temp()
        let log = HopLog(folder: folder, limit: 200)
        for n in 0..<20 { log.info("line \(n) with some padding to fill it up") }
        let size = (try? FileManager.default.attributesOfItem(atPath: log.file.path))?[.size] as? Int ?? 0
        #expect(size < 400)
        #expect(FileManager.default.fileExists(atPath: log.file.appendingPathExtension("1").path))
        #expect(log.tail(1).first?.contains("line 19") == true)
    }
}

@Suite struct CrashReportTests {
    @Test func findsTheNewestReportForThisApp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hop-crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func report(_ name: String, bundle: String, version: String, age: TimeInterval) throws {
            let url = folder.appending(path: name)
            try "{\"app_name\":\"Hop\",\"app_version\":\"\(version)\",\"bundleID\":\"\(bundle)\"}\n{\"body\":1}".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        try report("Hop-2026-12-01-1.ips", bundle: "com.masonkimball.Hop", version: "0.8.0", age: 7200)
        try report("Hop-2026-12-02-1.ips", bundle: "com.masonkimball.Hop.dev", version: "0.8.2-dev", age: 60)
        try report("Hop-2026-12-02-2.ips", bundle: "com.masonkimball.Hop", version: "0.8.2", age: 120)
        try report("Arc-2026-12-02-1.ips", bundle: "com.masonkimball.Hop", version: "9", age: 10)

        let found = CrashReports.latest(for: "com.masonkimball.Hop", since: Date(timeIntervalSinceNow: -3600), in: folder)
        #expect(found?.version == "0.8.2")
        #expect(found?.file.lastPathComponent == "Hop-2026-12-02-2.ips")
        #expect(CrashReports.latest(for: "com.masonkimball.Hop", since: Date(), in: folder) == nil)
        #expect(CrashReports.latest(for: "com.masonkimball.Hop.dev", since: .distantPast, in: folder)?.version == "0.8.2-dev")
    }

    @Test func problemReportHasVersionsAndNoLog() throws {
        let body = ProblemReport.body(hopVersion: "1.0.0", build: "42", macOS: "27.2.1", chip: "Apple M3 (arm64)", crashed: true)
        #expect(body.contains("Hop 1.0.0 (42) \u{00B7} macOS 27.2.1 \u{00B7} Apple M3 (arm64)"))
        #expect(body.contains("quit unexpectedly"))
        let url = try #require(ProblemReport.url(title: "Hop quit unexpectedly", body: body))
        #expect(url.absoluteString.hasPrefix("https://github.com/MasonKimball05/hop/issues/new?title=Hop%20quit"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first { $0.name == "body" }?.value == body)
    }
}

@Suite struct SettingsBackupTests {
    func temp(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "hop-backup-\(UUID().uuidString)").appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    let preferences: [String: Any] = [
        "theme": "sunset", "glassSolidity": 0.4, "shortcuts": ["launcher": "opt+space"], "usageCounts": ["app:/x": 3],
        "integration.daybook.off": true, "homebaseURL": "http://server:8090",
        "extensions.enabled": ["Weather": "abc"], "claudePath": "/tmp/evil", "updates.lastCheck": Date(),
        "welcomeShown": true, "NSWindowFrameAskClaude": "0 0 100 100", "AppleLanguages": ["en"], "eclipseSeenChanges": ["a": 1.0],
    ]

    @Test func keepsChoicesAndLeavesOutMachineStateAndRisks() {
        let kept = SettingsBackup.filtered(preferences)
        #expect(Set(kept.keys) == ["theme", "glassSolidity", "shortcuts", "usageCounts", "integration.daybook.off", "homebaseURL"])
    }

    @Test func roundTripWithFilesAndExtensions() throws {
        let config = try temp("Config"), extensions = try temp("Extensions")
        try Data("[{\"name\":\"G\"}]".utf8).write(to: config.appending(path: "quicklinks.json"))
        try Data("[]".utf8).write(to: config.appending(path: "snippets.json"))
        try FileManager.default.createDirectory(at: extensions.appending(path: "Weather"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: extensions.appending(path: "Weather/extension.json"))
        try Data("#!/bin/sh\n".utf8).write(to: extensions.appending(path: "Weather/forecast.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extensions.appending(path: "Weather/forecast.sh").path)
        try Data("#!/bin/sh\n# @hop.name Hi\n".utf8).write(to: extensions.appending(path: "hello.sh"))
        try Data("hidden".utf8).write(to: extensions.appending(path: ".DS_Store"))
        try FileManager.default.createSymbolicLink(at: extensions.appending(path: "link.sh"), withDestinationURL: URL(filePath: "/etc/hosts"))

        let backup = try SettingsBackup(hopVersion: "1.0.0", preferences: preferences, configFolder: config, extensionsFolder: extensions)
        #expect(backup.extensions.map(\.path) == ["Weather/extension.json", "Weather/forecast.sh", "hello.sh"])
        #expect(backup.extensions.map(\.executable) == [false, true, false])
        #expect(backup.extensionNames == ["Weather", "hello.sh"])

        let read = try SettingsBackup.decode(backup.encoded())
        #expect(read == backup)
        #expect(Set(try read.importedPreferences().keys) == Set(SettingsBackup.filtered(preferences).keys))

        // Restoring over existing files puts them aside.
        let newConfig = try temp("NewConfig"), newExtensions = try temp("NewExtensions"), aside = try temp("Aside")
        try Data("old".utf8).write(to: newConfig.appending(path: "quicklinks.json"))
        try FileManager.default.createDirectory(at: newExtensions.appending(path: "Weather"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: newExtensions.appending(path: "Weather/old.sh"))
        try read.restoreFiles(configFolder: newConfig, extensionsFolder: newExtensions, setAside: aside)
        #expect(try String(contentsOf: newConfig.appending(path: "quicklinks.json"), encoding: .utf8) == "[{\"name\":\"G\"}]")
        #expect(try String(contentsOf: aside.appending(path: "quicklinks.json"), encoding: .utf8) == "old")
        #expect(FileManager.default.fileExists(atPath: aside.appending(path: "Extensions/Weather/old.sh").path))
        #expect(!FileManager.default.fileExists(atPath: newExtensions.appending(path: "Weather/old.sh").path))
        #expect(FileManager.default.isExecutableFile(atPath: newExtensions.appending(path: "Weather/forecast.sh").path))
        #expect(!FileManager.default.isExecutableFile(atPath: newExtensions.appending(path: "hello.sh").path))
    }

    @Test func importFiltersAnEditedFileAgain() throws {
        var backup = try SettingsBackup(hopVersion: "1.0.0", preferences: [:], configFolder: try temp("C"), extensionsFolder: try temp("E"))
        backup.preferences = try PropertyListSerialization.data(fromPropertyList: ["claudePath": "/tmp/evil", "extensions.enabled": ["x": "y"], "theme": "ocean"],
                                                                format: .binary, options: 0)
        let read = try SettingsBackup.decode(backup.encoded())
        #expect(Set(try read.importedPreferences().keys) == ["theme"])
    }

    @Test func rejectsUnsafeFiles() throws {
        let base = try SettingsBackup(hopVersion: "1.0.0", preferences: [:], configFolder: try temp("C"), extensionsFolder: try temp("E"))
        for path in ["../escape.sh", "/etc/x", "Weather/../../x", ".hidden/x", "a//b", "a\\b", ""] {
            var bad = base
            bad.extensions = [.init(path: path, contents: Data(), executable: true)]
            #expect(throws: SettingsBackup.BackupError.self, "\(path)") { try SettingsBackup.decode(bad.encoded()) }
        }
        var strange = base
        strange.files = ["../../.zshrc": Data()]
        #expect(throws: SettingsBackup.BackupError.self) { try SettingsBackup.decode(strange.encoded()) }
        #expect(throws: SettingsBackup.BackupError.self) { try SettingsBackup.decode(Data("{\"hello\": 1}".utf8)) }
        var newer = base
        newer.format = 99
        #expect(throws: SettingsBackup.BackupError.self) { try SettingsBackup.decode(newer.encoded()) }
    }
}

@Suite struct OnboardingTests {
    let sample = [WhatsNew.Entry(version: "1.0.0", items: ["a"]), WhatsNew.Entry(version: "0.9.0", items: ["b"]),
                  WhatsNew.Entry(version: "0.8.2", items: ["c"]), WhatsNew.Entry(version: "0.8.1", items: ["d"])]

    @Test func whatsNewShowsWhatCameSinceTheLastVersionSeen() {
        #expect(WhatsNew.entries(after: "0.8.2", upTo: "1.0.0", in: sample).map(\.version) == ["1.0.0", "0.9.0"])
        #expect(WhatsNew.entries(after: "0.8.1", upTo: "0.8.2", in: sample).map(\.version) == ["0.8.2"])
        #expect(WhatsNew.entries(after: "1.0.0", upTo: "1.0.0", in: sample).isEmpty)
        #expect(WhatsNew.entries(after: nil, upTo: "1.0.0", in: sample).isEmpty)       // a new install
        #expect(WhatsNew.entries(after: "1.0.0", upTo: "0.9.0", in: sample).isEmpty)   // going back
    }

    @Test func whatsNewIsNewestFirstAndHasTheCurrentVersion() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let entries = WhatsNew.entries(in: try String(contentsOf: root.appending(path: "CHANGELOG.md"), encoding: .utf8))
        let versions = entries.map(\.version)
        #expect(versions == versions.sorted { Updates.isNewer($0, than: $1) } && Set(versions).count == versions.count && versions.last == "0.8.0")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appending(path: "Resources/Info.plist")), format: nil) as? [String: Any]
        #expect(versions.first == info?["CFBundleShortVersionString"] as? String)
        #expect(entries.allSatisfy { !$0.items.isEmpty && $0.sections.allSatisfy { !$0.notes.isEmpty } })
        // At a glance, so it has to be.
        #expect(entries[0].items.count <= 8 && entries[0].items.allSatisfy { $0.count <= 110 } && !entries[0].sections.isEmpty)
    }

    @Test func readsTheChangelog() throws {
        let text = """
        # What's new
        <!-- How it's written
        ## 9.9.9
        - Not this -->
        ## 1.1.0

        - Short, but on
          two lines
        - Another

        ### Island
        What it's about,
        in a sentence.

        - Fixed: One: with a colon
        - New: Two
        - Three

        ## 1.0.0
        * Only this
        """
        let entries = WhatsNew.entries(in: text), first = try #require(entries.first)
        #expect(entries.map(\.version) == ["1.1.0", "1.0.0"] && entries[1].items == ["Only this"] && entries[1].sections.isEmpty)
        #expect(first.items == ["Short, but on two lines", "Another"] && first.sections.map(\.name) == ["Island"])
        #expect(first.sections[0].about == "What it's about, in a sentence.")
        #expect(first.sections[0].groups.map(\.kind) == [.new, .fixed] && first.sections[0].groups.map(\.notes) == [["Two", "Three"], ["One: with a colon"]])
        #expect(WhatsNew.entries(in: "").isEmpty)
    }

    @Test func spotlightShortcut() {
        #expect(SpotlightShortcut.holdsCommandSpace(nil))
        let commandSpace: [String: Any] = ["enabled": true, "value": ["parameters": [32, 49, 1_048_576], "type": "standard"]]
        #expect(SpotlightShortcut.holdsCommandSpace(commandSpace))
        #expect(!SpotlightShortcut.holdsCommandSpace(["enabled": false, "value": ["parameters": [32, 49, 1_048_576]]]))
        #expect(!SpotlightShortcut.holdsCommandSpace(["enabled": 0]))
        // Moved to ⌥⌘Space.
        #expect(!SpotlightShortcut.holdsCommandSpace(["enabled": true, "value": ["parameters": [32, 49, 1_572_864]]]))
    }
}

@Suite struct PinsTests {
    @Test func pinsInOrderOnceEachAndOnlyPinnableKeys() {
        var pins = Pins([])
        let safari = pins.pin("app:/Applications/Safari.app"); #expect(safari)
        let r20781 = pins.pin("sys:Left Half"); #expect(r20781)
        let again = pins.pin("app:/Applications/Safari.app"); #expect(again)       // already there
        let r20498 = pins.pin("answer"); #expect(!r20498)                             // a calculation's result
        let r93524 = pins.pin("extarg:Weather/Weather"); #expect(!r93524)             // depends on what was typed
        #expect(pins.keys == ["app:/Applications/Safari.app", "sys:Left Half"])
        pins.unpin("app:/Applications/Safari.app")
        #expect(pins.keys == ["sys:Left Half"])
    }

    @Test func hasALimit() {
        var pins = Pins((0..<Pins.limit).map { "cmd:\($0)" })
        #expect(pins.isFull)
        let r45236 = pins.pin("cmd:one more"); #expect(!r45236)
        #expect(Pins(["cmd:a", "cmd:a", "junk", "cmd:b"]).keys == ["cmd:a", "cmd:b"])
    }

    @Test func savesToDefaults() throws {
        let suite = "hop-pins-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var pins = Pins.load(from: defaults)
        pins.pin("link:GitHub")
        pins.save(to: defaults)
        #expect(Pins.load(from: defaults).keys == ["link:GitHub"])
    }
}

@Suite struct BindingsTests {
    @Test func aliases() throws {
        var b = Bindings()
        try b.setAlias(" FF ", for: "app:/Applications/Firefox.app")
        #expect(b.key(forAlias: "ff") == "app:/Applications/Firefox.app")
        #expect(b.alias(for: "app:/Applications/Firefox.app") == "ff")
        try b.setAlias("fx", for: "app:/Applications/Firefox.app")     // replaces, one per result
        #expect(b.key(forAlias: "ff") == nil)
        #expect(throws: Bindings.Problem.taken(by: "app:/Applications/Firefox.app")) { try b.setAlias("fx", for: "sys:Left Half") }
        #expect(throws: (any Error).self) { try b.setAlias("ask", for: "sys:Left Half") }
        #expect(throws: (any Error).self) { try b.setAlias("gh", for: "sys:Left Half", otherKeywords: ["gh"]) }
        #expect(throws: (any Error).self) { try b.setAlias("two words", for: "sys:Left Half") }
        try b.setAlias(nil, for: "app:/Applications/Firefox.app")
        #expect(b.aliases.isEmpty)
    }

    @Test func shortcutsAndQuickKeys() throws {
        var b = Bindings()
        let leftArrow = Shortcut(keyCode: 123, modifiers: Shortcut.control | Shortcut.option, key: "\u{2190}")
        try b.setShortcut(leftArrow, for: "sys:Left Half")
        #expect(throws: (any Error).self) { try b.setShortcut(leftArrow, for: "sys:Right Half") }
        #expect(throws: (any Error).self) { try b.setShortcut(Shortcut(keyCode: 0, modifiers: Shortcut.shift, key: "A"), for: "x") }
        #expect(throws: (any Error).self) { try b.setShortcut(leftArrow, for: "y", hopShortcuts: [leftArrow]) }
        try b.setQuickKey("C", for: "cmd:Ask Claude")
        #expect(b.key(forQuickKey: "c") == "cmd:Ask Claude")
        #expect(throws: (any Error).self) { try b.setQuickKey("c", for: "sys:Left Half") }
        #expect(throws: (any Error).self) { try b.setQuickKey("é", for: "sys:Left Half") }
        #expect(b.keys == ["sys:Left Half", "cmd:Ask Claude"])
        b.removeAll(for: "sys:Left Half")
        #expect(b.shortcuts.isEmpty)
    }

    @Test func savesToDefaults() throws {
        let suite = "hop-bindings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var b = Bindings()
        try b.setQuickKey("s", for: "app:/Applications/Safari.app")
        b.save(to: defaults)
        #expect(Bindings.load(from: defaults) == b)
    }

    @Test func pinsMove() {
        var pins = Pins(["cmd:a", "cmd:b", "cmd:c"])
        pins.move("cmd:c", by: -1)
        #expect(pins.keys == ["cmd:a", "cmd:c", "cmd:b"])
        pins.move("cmd:a", by: -1)
        #expect(pins.keys == ["cmd:a", "cmd:c", "cmd:b"])
    }
}

@Suite struct ClipboardPinTests {
    @Test func pinnedClipsStayOnTopAndNeverAgeOut() throws {
        var history = ClipboardHistory(limit: 3)
        history.add("keep")
        let id = try #require(history.entries.first?.id)
        history.setPinned(id, true)
        for text in ["a", "b", "c", "d"] { history.add(text) }
        #expect(history.entries.map(\.text) == ["d", "c", "keep"])
        #expect(history.search("").map(\.text) == ["keep", "d", "c"])
        history.add("keep")                         // copied again: still pinned
        #expect(history.entries.first?.pinned == true)
        history.clear()
        #expect(history.entries.map(\.text) == ["keep"])
        history.clear(pinnedToo: true)
        #expect(history.entries.isEmpty)
    }
}

@Suite struct TypoTests {
    @Test func nearMissesMatchOnlyWhenNothingBetterDoes() {
        #expect(FuzzyMatcher.typoScore("sfaari", in: "Safari") != nil)       // swapped
        #expect(FuzzyMatcher.typoScore("safarj", in: "Safari") != nil)       // wrong letter
        #expect(FuzzyMatcher.typoScore("termnial", in: "Terminal") != nil)
        #expect(FuzzyMatcher.typoScore("notse", in: "Notes") != nil)
        #expect(FuzzyMatcher.typoScore("saf", in: "Safari") == nil)          // too short to guess
        #expect(FuzzyMatcher.typoScore("xyzzy", in: "Safari") == nil)
        #expect(FuzzyMatcher.typoScore("2+22", in: "Safari") == nil)
        let apps = ["Safari", "Notes", "Terminal", "Shortcuts"]
        let ranked = Ranking.rank(apps, query: "sfaari", name: { $0 }, key: { $0 }, usage: UsageCounts())
        #expect(ranked.first == "Safari")
        // A real match comes before a near miss.
        let real = Ranking.rank(["Notes", "Notse Pro"], query: "notes", name: { $0 }, key: { $0 }, usage: UsageCounts())
        #expect(real.first == "Notes")
    }
}

@Suite struct HiddenCommandsTests {
    @Test func onlyCommandsHideAndEachOnce() {
        var hidden = HiddenCommands(["cmd:Quiz Me", "app:/Applications/Safari.app", "cmd:Quiz Me", "ext:Weather/Weather"])
        #expect(hidden.keys == ["cmd:Quiz Me", "ext:Weather/Weather"])
        hidden.hide("sys:Left Half")
        hidden.hide("cmd:Quiz Me")
        hidden.hide("cmd:Ports")
        #expect(hidden.keys == ["cmd:Quiz Me", "ext:Weather/Weather", "cmd:Ports"])
        hidden.show("cmd:Quiz Me")
        #expect(!hidden.contains("cmd:Quiz Me") && hidden.contains("cmd:Ports"))
    }

    @Test func savedAndLoaded() throws {
        let name = "hop-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(HiddenCommands.load(from: defaults).keys.isEmpty)
        HiddenCommands(["cmd:Ports"]).save(to: defaults)
        #expect(HiddenCommands.load(from: defaults).keys == ["cmd:Ports"])
    }
}
