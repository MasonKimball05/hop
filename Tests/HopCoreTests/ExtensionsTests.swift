import Foundation
import Testing
@testable import HopCore

@Suite struct ExtensionsTests {
    /// A fresh Extensions folder for one test.
    func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hop-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func write(_ text: String, to url: URL, executable: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    @Test func headerFieldsInAnyCommentStyle() {
        let fields = Extensions.headerFields("""
        #!/bin/bash
        # @hop.name Say Hello
        // @hop.keyword hi
        -- @hop.output copy
        # @hop.name Ignored, the first wins
        echo hi
        """)
        #expect(fields == ["name": "Say Hello", "keyword": "hi", "output": "copy"])
    }

    @Test func scriptCommand() throws {
        let folder = try makeFolder()
        try write("#!/bin/sh\n# @hop.name Hello\n# @hop.symbol hand.wave\n# @hop.argument name\necho hi\n",
                  to: folder.appending(path: "hello.sh"), executable: true)
        try write("Not an extension", to: folder.appending(path: "README.md"))
        try FileManager.default.createDirectory(at: folder.appending(path: "scratch"), withIntermediateDirectories: true)

        let found = Extensions.scan(folder)
        #expect(found.count == 1)
        let hello = try #require(found.first)
        #expect(hello.isScript && hello.isUsable && hello.name == "Hello")
        let command = try #require(hello.commands.first)
        #expect(command.spec.symbol == "hand.wave")
        #expect(command.spec.needsArgument)
        #expect(command.spec.resolvedOutput == .toast)
        #expect(command.script.lastPathComponent == "hello.sh")
    }

    @Test func scriptProblems() throws {
        let folder = try makeFolder()
        try write("# @hop.output banner\n", to: folder.appending(path: "nameless.sh"))
        let found = try #require(Extensions.scan(folder).first)
        #expect(!found.isUsable)
        #expect(found.problems.map(\.text).contains("No @hop.name line naming the command"))
        #expect(found.problems.map(\.text).contains("nameless.sh isn\u{2019}t executable"))
    }

    @Test func folderExtension() throws {
        let folder = try makeFolder()
        let weather = folder.appending(path: "Weather")
        try write("""
        {"name": "Weather", "author": "Me", "version": "1.0",
         "commands": [{"name": "Weather", "keyword": "w", "run": "bin/forecast.sh",
                       "argument": {"placeholder": "city"}, "output": "list", "timeout": 500}]}
        """, to: weather.appending(path: "extension.json"))
        try write("#!/bin/sh\n", to: weather.appending(path: "bin/forecast.sh"), executable: true)

        let found = try #require(Extensions.scan(folder).first)
        #expect(found.isUsable, "\(found.problems)")
        #expect(found.files.map(\.lastPathComponent) == ["extension.json", "forecast.sh"])
        let command = try #require(found.commands.first)
        #expect(command.spec.resolvedOutput == .list)
        #expect(command.spec.resolvedTimeout == 120)
        #expect(command.folder.lastPathComponent == "Weather")
    }

    @Test func folderProblems() throws {
        let folder = try makeFolder()
        try write("{\"name\": \"Bad\"", to: folder.appending(path: "Broken/extension.json"))
        try write("""
        {"name": "Escape", "commands": [{"name": "A", "run": "../outside.sh"}, {"name": "B", "run": "missing.sh"}]}
        """, to: folder.appending(path: "Escape/extension.json"))
        try write("#!/bin/sh\n", to: folder.appending(path: "outside.sh"), executable: true)
        try write("{\"commands\": []}", to: folder.appending(path: "Nameless/extension.json"))

        let found = Dictionary(uniqueKeysWithValues: Extensions.scan(folder).map { ($0.id, $0) })
        #expect(found["Broken"]?.problems.first?.text.contains("valid JSON") == true)
        #expect(found["Escape"]?.problems.count == 2)
        #expect(found["Escape"]?.commands.isEmpty == true)
        #expect(found["Nameless"]?.problems.first?.text.contains("name") == true)
        #expect(found.values.allSatisfy { !$0.isUsable })
    }

    @Test func fingerprintChangesWithAnyFile() throws {
        let folder = try makeFolder()
        let ext = folder.appending(path: "Thing")
        try write("{\"name\": \"Thing\", \"commands\": [{\"name\": \"Go\", \"run\": \"go.sh\"}]}", to: ext.appending(path: "extension.json"))
        try write("#!/bin/sh\necho one\n", to: ext.appending(path: "go.sh"), executable: true)
        let first = try #require(Extensions.scan(folder).first).fingerprint
        #expect(first == (try #require(Extensions.scan(folder).first)).fingerprint)

        try write("#!/bin/sh\necho two\n", to: ext.appending(path: "go.sh"), executable: true)
        let second = try #require(Extensions.scan(folder).first).fingerprint
        #expect(second != first)
    }

    @Test func matchingTypedText() {
        let commands = [("Weather", "w"), ("Weather Tomorrow", nil), ("Hello", nil)] as [(String, String?)]
        let of: ((String, String?)) -> (name: String, keyword: String?) = { ($0.0, $0.1) }
        #expect(Extensions.match("w paris", in: commands, of: of).map { [$0.command.0, $0.argument] } == ["Weather", "paris"])
        #expect(Extensions.match("weather tomorrow  Berlin ", in: commands, of: of).map { [$0.command.0, $0.argument] } == ["Weather Tomorrow", "Berlin"])
        #expect(Extensions.match("hello ", in: commands, of: of).map { [$0.command.0, $0.argument] } == ["Hello", ""])
        #expect(Extensions.match("hellothere", in: commands, of: of) == nil)
        #expect(Extensions.match("weathe", in: commands, of: of) == nil)
    }

    @Test func listOutput() throws {
        let list = try ExtensionList.parse("""
        {"items": [
          {"title": "Paris", "subtitle": "12°", "icon": "sun.max", "actions": [
             {"open": "https://wttr.in/paris"}, {"title": "Copy Forecast", "copy": "12°"}, {"run": "paris tomorrow"}]},
          {"title": "Bare"}
        ], "filter": "script"}
        """).get()
        #expect(list.filter == .script)
        #expect(list.items.count == 2)
        #expect(list.items[0].actions.map(\.title) == ["Open", "Copy Forecast", "Run"])
        #expect(list.items[0].actions[2].kind == .run("paris tomorrow"))
        #expect(list.items[1].actions.isEmpty)
        #expect(try ExtensionList.parse("{\"items\": []}").get().filter == .hop)
    }

    @Test func listOutputErrors() {
        func message(_ text: String) -> String? {
            if case .failure(let error) = ExtensionList.parse(text) { return error.message }
            return nil
        }
        #expect(message("") == "The script printed nothing")
        #expect(message("hello") == "The script didn\u{2019}t print a list as JSON")
        #expect(message("{\"items\": [{\"subtitle\": \"x\"}]}")?.contains("title") == true)
        #expect(message("{\"items\": [{\"title\": \"x\", \"actions\": [{\"title\": \"Nothing\"}]}]}")?.contains("open, copy, paste or run") == true)
    }

    /// The examples in the repository stay valid extensions.
    @Test func examplesAreUsable() throws {
        let examples = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Examples/Extensions")
        let found = Extensions.scan(examples)
        #expect(Set(found.map(\.name)) == ["Say Hello", "Emoji", "Weather"])
        for ext in found { #expect(ext.isUsable, "\(ext.name): \(ext.problems.map(\.text))") }
    }
}
