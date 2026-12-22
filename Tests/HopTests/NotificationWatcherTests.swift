import AppKit
import HopCore
import Testing
@testable import Hop

@MainActor @Suite struct NotificationWatcherTests {
    @Test func keepsHopsOwnWhileItsOn() {
        let watcher = NotificationWatcher(watchesBanners: false)
        var changes = 0, opened = 0
        watcher.changed = { changes += 1 }
        watcher.add(.claudeCode, "Off, so not kept")
        #expect(watcher.items.isEmpty)
        watcher.update(true)
        defer { watcher.update(false) }
        watcher.add(.claudeCode, "\u{201C}Fix it\u{201D} finished", body: "hop") { opened += 1 }
        watcher.add(.github, "Checks passed on #7")
        #expect(watcher.items.map(\.sender) == ["GitHub", "Claude Code"] || watcher.items.map(\.sender) == ["Claude Code", "GitHub"])
        let claude = watcher.items.first { $0.source == .claudeCode }!
        watcher.open(claude)
        #expect(opened == 1 && changes == 2)
        watcher.remove(claude)
        watcher.open(claude) // gone, and so is what it did
        #expect(opened == 1 && watcher.items.count == 1)
        watcher.update(false)
        #expect(watcher.items.isEmpty)
    }

    @Test func leavesOutWhatYouDontWant() throws {
        let suite = "NotificationWatcherTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let watcher = NotificationWatcher(watchesBanners: false, defaults: defaults), page = URL(string: "https://github.com/me/hop/pull/7")!
        watcher.update(true)
        defer { watcher.update(false) }
        watcher.add(.github, "Passed", about: .github(.passed, page), thread: "1")
        watcher.add(.github, "Failed", about: .github(.failed, page), thread: "2")
        watcher.add(.focus, "Done")
        watcher.stopKeeping(.githubKind(.passed))
        watcher.add(.github, "Passed again", about: .github(.passed, page), thread: "3")
        #expect(Set(watcher.items.map(\.title)) == ["Failed", "Done"])
        #expect(defaults.stringArray(forKey: NotificationWatcher.notKeptKey) == ["github.passed"]) // and no words from any
        NotificationWatcher.keepAgain(.githubKind(.passed), defaults)
        watcher.add(.github, "Passed again", about: .github(.passed, page), thread: "3")
        #expect(watcher.items.count == 3)
        watcher.clear(.github)
        #expect(watcher.items.map(\.title) == ["Done"])
    }

    @Test func anAnsweredSessionNoLongerNeedsYou() throws {
        let watcher = NotificationWatcher(watchesBanners: false, defaults: try #require(UserDefaults(suiteName: "NotificationWatcherTests.none")))
        func session(_ status: String) throws -> ClaudeSession {
            try #require(ClaudeSession(json: Data(#"{"pid":1,"sessionId":"s","cwd":"/tmp/hop","status":"\#(status)"}"#.utf8)))
        }
        watcher.update(true)
        defer { watcher.update(false) }
        watcher.add(.claudeCode, "It needs you", about: .session(id: "s", needsYou: true, folder: URL(filePath: "/tmp/hop")), thread: "s")
        watcher.follow([try session("waiting")])
        #expect(watcher.items.count == 1)
        watcher.follow([try session("busy")])
        #expect(watcher.items.isEmpty)
    }

    @Test func theIslandHasAPageForThem() {
        let model = IslandModel(), watcher = NotificationWatcher(watchesBanners: false)
        model.notifications = watcher
        model.isOpen = true
        model.page = .notifications
        #expect(model.wanted == .open(.notifications, cards: 0))
        watcher.update(true)
        defer { watcher.update(false) }
        for n in 0..<3 { watcher.add(.focus, "Focus done \(n)") }
        #expect(model.wanted == .open(.notifications, cards: 3))
        let empty = Island.size(.open(.notifications, cards: 0), notch: model.notch), three = Island.size(.open(.notifications, cards: 3), notch: model.notch)
        #expect(three.height > empty.height && Island.size(.open(.notifications, cards: 40), notch: model.notch).height < 560)
        #expect(IslandTool.notifications.page == .notifications && Island.Page.notifications.back == .home)
        // From the bell, not a tile, so All Tools stays three full rows.
        #expect(!IslandTool.top(IslandTool.allCases).contains(.notifications))
        #expect(watcher.hasUnseen)
        watcher.markSeen()
        #expect(!watcher.hasUnseen)
    }
}
