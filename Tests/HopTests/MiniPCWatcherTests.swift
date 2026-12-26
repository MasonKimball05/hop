import Foundation
import HopCore
import Testing
@testable import Hop

/// With a stand-in for ssh: nothing here connects to anything.
@MainActor @Suite struct MiniPCWatcherTests {
    private final class Stand: @unchecked Sendable {
        var says = "", asked: [String] = [], address: String?
    }

    private func answer(_ name: String) -> String { "@@name\n\(name)\n@@stat\ncpu 0 0 0 0 0\n@@stat\ncpu 50 0 0 50 0\n@@end" }

    @Test func keepsWhatItLastSaid() async {
        let stand = Stand(), watcher = MiniPCWatcher(address: { "me@box" }, ask: { stand.asked.append($0); return (0, stand.says) })
        stand.says = answer("box")
        await watcher.look()
        #expect(watcher.pc?.name == "box" && watcher.trouble == nil && watcher.address == "me@box")
        stand.says = "ssh: connect to host box port 22: Operation timed out"
        await watcher.look()
        #expect(watcher.pc?.name == "box" && watcher.trouble == .unreachable && stand.asked == ["me@box", "me@box"])
    }

    @Test func startsOverForAnother() async {
        let stand = Stand(), watcher = MiniPCWatcher(address: { stand.address }, ask: { stand.asked.append($0); return (0, stand.says) })
        (stand.address, stand.says) = ("one", answer("one"))
        await watcher.look()
        (stand.address, stand.says) = ("two", "two: Permission denied (publickey).")
        await watcher.look()
        #expect(watcher.pc == nil && watcher.trouble == .refused && watcher.address == "two")
        stand.address = nil
        await watcher.look()
        #expect(watcher.trouble == .badAddress && stand.asked == ["one", "two"])
    }

    @Test func tellsNewsUnlessYouSaidNot() async {
        let stand = Stand(), watcher = MiniPCWatcher(address: { "me@box" }, ask: { _ in (0, stand.says) })
        var told: [String] = [], wants = true
        watcher.news = { told += $0.map(\.text) }
        watcher.tells = { wants }
        stand.says = answer("box")
        await watcher.look()
        stand.says = answer("box").replacing("@@end", with: "@@restart\nyes\n@@end")
        await watcher.look()
        await watcher.look()
        #expect(told == ["box needs a restart to finish updating"])
        wants = false
        stand.says = answer("box").replacing("@@end", with: "@@services\nx.service loaded failed failed X\n@@end")
        await watcher.look()
        #expect(told.count == 1)
    }

    @Test func handsAToolItsInput() async {
        let text = String(repeating: "hop \u{2019} ", count: 20_000)
        let answer = await Shell.output("/bin/cat", [], input: Data(text.utf8), timeout: 10)
        #expect(answer.status == 0 && answer.text == text)
        // One that doesn't read it.
        #expect(await Shell.output("/usr/bin/true", [], input: Data(text.utf8), timeout: 10).status == 0)
    }

    @Test func aFileCantSayWhereToSignIn() { #expect(!SettingsBackup.keeps(MiniPCWatcher.addressKey)) }

    @Test func handsAToolAFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("from a file".utf8).write(to: file)
        #expect(await Shell.output("/bin/cat", [], inputFile: file, timeout: 10).text == "from a file")
        #expect(await Shell.output("/bin/cat", [], inputFile: file.appendingPathExtension("no"), timeout: 10).status != 0)
        // Nothing is sent for one that isn't a file.
        #expect(await MiniPCWatcher.send([FileManager.default.temporaryDirectory], to: "nobody@nowhere.invalid")?.contains("Only files") == true)
    }

    @Test func aKeyProblemOrNoNetworkIsntOffline() async {
        let stand = Stand(), watcher = MiniPCWatcher(address: { "me@box" }, ask: { _ in (0, stand.says) })
        var told: [String] = []
        watcher.news = { told += $0.map(\.text) }
        watcher.tells = { true }
        watcher.isOnline = { false }
        stand.says = answer("box")
        await watcher.look()
        stand.says = "ssh: connect to host box port 22: Operation timed out"
        for _ in 0..<3 { await watcher.look() }
        #expect(told.isEmpty)
    }

    // MARK: One clipboard, with a stand-in for ssh

    private func share(_ script: String) -> ClipboardShare { ClipboardShare { _ in ("/bin/sh", ["-c", script]) } }
    private func wait(_ until: () -> Bool) async throws {
        for _ in 0..<500 { if until() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("It took too long")
    }

    @Test func whatIsCopiedGoesBothWays() async throws {
        // Says back what it's sent.
        let share = share("echo @@ready; echo nonsense; exec cat")
        var got: [String] = []
        share.received = { got.append($0) }
        share.send("too early")
        share.update("me@box")
        try await wait { share.state == .on }
        share.send("one\ntwo \u{2019}")
        share.send("  ")
        share.send(String(repeating: "a", count: 100_001))
        share.send(String(repeating: "b", count: 100_000))
        try await wait { got.count == 2 }
        #expect(got.first == "one\ntwo \u{2019}" && got.last?.count == 100_000)
        share.update(nil)
        #expect(share.state == .off)
        share.send("off")
        try await Task.sleep(for: .milliseconds(100))
        #expect(got.count == 2 && share.state == .off)
    }

    @Test func connectsAgainAndSaysWhatsMissing() async throws {
        let old = share("exit 44")
        old.update("me@box")
        try await wait { old.state == .needsHop }
        old.update(nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // Fails the first time.
        let share = share("[ -e '\(file.path)' ] || { touch '\(file.path)'; exit 255; }; echo @@ready; exec cat")
        share.retry = 0.05
        share.update("me@box")
        try await wait { share.state == .on }
        share.update(nil)
        #expect(!SettingsBackup.keeps(ClipboardShare.key))
    }
}
