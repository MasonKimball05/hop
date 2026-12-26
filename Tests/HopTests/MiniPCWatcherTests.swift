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
}
