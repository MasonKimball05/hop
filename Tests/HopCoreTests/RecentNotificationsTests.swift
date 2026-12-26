import Foundation
import Testing
@testable import HopCore

@Suite struct RecentNotificationsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readsABanner() throws {
        // As Notification Center describes one: the app, then its parts.
        let full = try #require(RecentNotification(banner: "B1", description: "Script Editor, Hop test, Notification watch, This is a test banner",
                                                   title: "Hop test", subtitle: "Notification watch", body: "This is a test banner"))
        #expect(full.source == .app("Script Editor") && full.title == "Hop test" && full.subtitle == "Notification watch" && full.body == "This is a test banner")
        #expect(full.text == "Hop test\nNotification watch\nThis is a test banner" && !full.isHops)
        // An app whose name has a comma in it, and one with only a body.
        let comma = try #require(RecentNotification(banner: "B2", description: "Acme, Inc., Build done", title: "Build done", subtitle: nil, body: " "))
        #expect(comma.source == .app("Acme, Inc.") && comma.body == nil)
        let bare = try #require(RecentNotification(banner: "B3", description: "Reminders, Water the plants", title: nil, subtitle: nil, body: "Water the plants"))
        #expect(bare.sender == "Reminders" && bare.title == "Water the plants" && bare.body == nil)
        // A subtitle with no title leads, and the body stays.
        let led = try #require(RecentNotification(banner: "B4", description: "Mail, Sam, Lunch?", title: "", subtitle: "Sam", body: "Lunch?"))
        #expect(led.title == "Sam" && led.subtitle == nil && led.body == "Lunch?")
        #expect(RecentNotification(banner: "B5", description: "Mail", title: nil, subtitle: nil, body: nil) == nil)
        #expect(RecentNotification(banner: "", description: "Mail, Hi", title: "Hi", subtitle: nil, body: nil) == nil)
    }

    @Test func keepsTheLatestOnce() {
        var log = NotificationLog()
        let one = RecentNotification(id: "a", source: .app("Mail"), title: "Hi", at: now)
        let first = log.add(one), again = log.add(one)
        // The same words from the same app moments later are the same one, seen again.
        let soon = log.add(RecentNotification(id: "b", source: .app("Mail"), title: "Hi", at: now.addingTimeInterval(3)))
        let later = log.add(RecentNotification(id: "c", source: .app("Mail"), title: "Hi", at: now.addingTimeInterval(60)))
        let other = log.add(RecentNotification(id: "d", source: .github, title: "Checks passed", at: now.addingTimeInterval(-30)))
        #expect(first && !again && !soon && later && other)
        #expect(log.items.map(\.id) == ["c", "a", "d"])
        for n in 0..<60 { log.add(RecentNotification(id: "n\(n)", source: .app("Mail"), title: "\(n)", at: now.addingTimeInterval(Double(100 + n)))) }
        #expect(log.items.count == NotificationLog.most && log.items.first?.id == "n59")
        log.remove("n59")
        #expect(log.items.first?.id == "n58")
        log.prune(now: now.addingTimeInterval(NotificationLog.keep + 130))
        #expect(log.items.map(\.id) == (30..<59).reversed().map { "n\($0)" })
        log.clear()
        #expect(log.items.isEmpty)
    }

    private func check(_ kind: GitHubActivity.News.Kind, _ thread: String, id: String, after: Double = 0) -> RecentNotification {
        .init(id: id, source: .github, title: id, about: .github(kind, URL(string: "https://github.com/me/hop/pull/7")!), thread: thread, at: now.addingTimeInterval(after))
    }

    private func session(_ id: String, needsYou: Bool, after: Double = 0) -> RecentNotification {
        .init(id: id + (needsYou ? " waits" : " done"), source: .claudeCode, title: id, about: .session(id: id, needsYou: needsYou, folder: URL(filePath: "/tmp")), thread: id, at: now.addingTimeInterval(after))
    }

    @Test func newsOfTheSameThingTakesItsPlace() {
        var log = NotificationLog()
        for item in [check(.failed, "7", id: "a"), check(.failed, "8", id: "b", after: 20), check(.passed, "7", id: "c", after: 40)] { log.add(item) }
        #expect(log.items.map(\.id) == ["c", "b"])
        // A thread is its sender's own.
        log.add(.init(id: "d", source: .claudeCode, title: "x", thread: "7", at: now.addingTimeInterval(50)))
        #expect(log.items.count == 3)
    }

    @Test func needsYouGoesOnceYouveAnswered() {
        var log = NotificationLog()
        for item in [session("one", needsYou: true), session("two", needsYou: true, after: 1), session("three", needsYou: false, after: 2)] { log.add(item) }
        let same = log.settle(waiting: ["one", "two"]), answered = log.settle(waiting: ["two"])
        #expect(!same && answered && log.items.map(\.id) == ["three done", "two waits"])
    }

    @Test func clearsBySenderOrKind() {
        var log = NotificationLog()
        for item in [check(.failed, "7", id: "a"), check(.passed, "8", id: "b", after: 1), session("one", needsYou: false, after: 2),
                     .init(id: "m", source: .app("GitHub"), title: "The app, not Hop's", at: now)] { log.add(item) }
        log.remove(.githubKind(.passed))
        #expect(!log.items.contains { $0.id == "b" } && log.items.count == 3)
        log.remove(.github)
        #expect(Set(log.items.map(\.id)) == ["one done", "m"])
    }

    @Test func rulesAreReadBack() {
        let kinds: [GitHubActivity.News.Kind] = [.failed, .asked, .released, .passed]
        let all: [NotificationRule] = [.app("Slack"), .claudeCode, .finished, .needsYou, .askClaude, .github, .download, .focus, .battery, .miniPC] + kinds.map(NotificationRule.githubKind)
        #expect(all.allSatisfy { NotificationRule(key: $0.key) == $0 } && Set(all).count == all.count)
        #expect(NotificationRule(key: "later") == nil && NotificationRule(key: "app:") == nil)
        #expect(NotificationRule.githubKind(.passed).fullName == "GitHub: Passed Checks" && NotificationRule.app("Acme, v2.0").fullName == "Acme, v2.0")
    }

    @Test func saysHowLongAgo() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func age(_ seconds: Double) -> String { RecentNotification(source: .focus, title: "x", at: now.addingTimeInterval(-seconds)).age(now: now, calendar: calendar) }
        #expect(age(20) == "Now" && age(300) == "5 min" && age(7200) == "2 hr")
        // 1_800_000_000 is 08:00 UTC, so 10 hours back is yesterday.
        #expect(age(10 * 3600) == "Yesterday" && age(3 * 86400) != "Yesterday")
        #expect(RecentNotification(source: .claudeCode, title: "x").sender == "Claude Code")
    }
}
