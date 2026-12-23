import Foundation
import HopCore
import Testing
@testable import Hop

/// With a stand-in for `gh`, so nothing on GitHub changes.
@MainActor @Suite struct GitHubChangesTests {
    private actor Asked {
        var all: [String] = []
        func add(_ arguments: [String]) { all.append(arguments.dropFirst().joined(separator: " ")) }
        var changes: [String] { all.filter { $0.hasPrefix("--method") } }
    }

    private func changes(_ asked: Asked, refuses: String? = nil, _ answers: [String: String]) -> GitHubChanges {
        GitHubChanges { arguments in
            await asked.add(arguments)
            let line = arguments.joined(separator: " ")
            if let refuses, line.contains(refuses) { return (1, "") }
            if line.contains("--method") { return (0, "") }
            return answers.first { line.contains($0.key) }.map { (0, $0.value) } ?? (1, "")
        }
    }

    private let unread = #"[{"id":"11","unread":true,"subject":{"type":"PullRequest","title":"A","url":"https://api.github.com/repos/me/app/pulls/7"}},{"id":"12","unread":true,"subject":{"type":"PullRequest","title":"B","url":"https://api.github.com/repos/me/app/pulls/8"}}]"#

    @Test func marksOnlyItsOwnAsRead() async {
        let asked = Asked(), github = changes(asked, ["notifications?": unread])
        let done = await github.markRead(.pull(repo: "me/app", number: 7))
        #expect(done == .init(text: "Marked app #7 as read", isDone: true))
        #expect(await asked.changes == ["--method PATCH notifications/threads/11"])
        let none = await github.markRead(.pull(repo: "me/app", number: 9))
        #expect(!none.isDone && none.text.hasPrefix("Nothing unread"))
        #expect(await asked.changes.count == 1)
        #expect(await changes(asked, [:]).markRead(.pull(repo: "me/app", number: 7)) == GitHubChanges.unreachable)
        #expect(await changes(asked, refuses: "PATCH", ["notifications?": unread]).markRead(.pull(repo: "me/app", number: 7)).isDone == false)
    }

    @Test func rerunsWhatFailed() async {
        let asked = Asked()
        let answers = ["pulls/7": "abc123\n", "head_sha=abc123": #"{"workflow_runs":[{"id":21,"workflow_id":1,"run_number":1,"event":"push","conclusion":"failure"},{"id":22,"workflow_id":2,"run_number":1,"event":"push","conclusion":"success"}]}"#]
        #expect(await changes(asked, answers).rerun(.pull(repo: "me/app", number: 7)).isDone)
        #expect(await changes(asked, [:]).rerun(.workflows(repo: "me/app", names: ["CI"], failed: [31])).text == "Re-running what failed: CI on app")
        #expect(await asked.changes == ["--method POST repos/me/app/actions/runs/21/rerun-failed-jobs", "--method POST repos/me/app/actions/runs/31/rerun-failed-jobs"])
        // Another service's checks, a refusal, and one of two.
        #expect(await changes(asked, ["pulls/7": "abc123", "head_sha": #"{"workflow_runs":[]}"#]).rerun(.pull(repo: "me/app", number: 7)).text.hasPrefix("No failed GitHub Actions"))
        #expect(await changes(asked, refuses: "POST", [:]).rerun(.workflows(repo: "me/app", names: ["CI"], failed: [31])).isDone == false)
        let some = await changes(asked, refuses: "runs/32/", [:]).rerun(.workflows(repo: "me/app", names: ["CI", "Docs"], failed: [31, 32]))
        #expect(some.isDone && some.text.hasPrefix("Re-running 1 of 2"))
    }

    @Test func aRowHasAPageAndCanBeDismissed() async throws {
        let suite = "GitHubChangesTests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let asked = Asked(), stand = changes(asked, ["graphql": #"{"data":{"repository":{"pullRequest":{"state":"OPEN","baseRefName":"main","headRefName":"b","commits":{"nodes":[{"commit":{"statusCheckRollup":{"contexts":{"nodes":[{"context":"deploy","state":"SUCCESS"}]}}}}]}}}}}"#])
        func watcher() -> GitHubWatcher { GitHubWatcher(ask: { .failed }, count: { nil }, changes: stand, defaults: defaults) }
        let json = #"{"data":{"viewer":{"login":"me","repositories":{"nodes":[]}},"mine":{"nodes":[{"id":"P1","number":7,"title":"A","url":"https://github.com/me/app/pull/7","updatedAt":"2026-12-21T10:00:00Z","mergeStateStatus":"CLEAN","mergeable":"MERGEABLE","repository":{"nameWithOwner":"me/app"},"commits":{"nodes":[]}}]},"asked":{"nodes":[]},"issues":{"issueCount":0}}}"#
        let found = GitHubWatcher.Answer.found(try #require(GitHubActivity(json: Data(json.utf8))))
        let github = watcher(), model = IslandModel()
        github.take(found)
        model.github = github
        model.isOpen = true
        model.page = .githubItem
        let row = try #require(github.groups.first?.rows.first)
        github.choose(row)
        #expect(model.wanted == .open(.githubItem, cards: 0) && Island.Page.githubItem.back == .github)
        let following = Task { await github.follow(row) }
        for _ in 0..<200 where github.detail == nil { try await Task.sleep(for: .milliseconds(10)) }
        following.cancel()
        #expect(github.detail?.checks.map(\.name) == ["deploy"] && model.wanted == .open(.githubItem, cards: 1))
        github.dismiss(row)
        #expect(github.groups.isEmpty && github.dismissedCount == 1 && github.chosen?.id == "P1")
        // The next time Hop opens too, until you ask for it back.
        let next = watcher()
        next.take(found)
        #expect(next.groups.isEmpty)
        next.showDismissed()
        #expect(next.groups.count == 1 && next.dismissedCount == 0)
        #expect(await asked.changes.isEmpty)
    }

    @Test func aSecondClickDoesntDoItTwice() async {
        let asked = Asked(), github = GitHubWatcher(ask: { .failed }, count: { nil }, changes: changes(asked, [:])), subject = GitHubActivity.Subject.workflows(repo: "me/app", names: ["CI"], failed: [31])
        var said: [GitHubChanges.Result] = []
        github.said = { said.append($0) }
        let first = github.rerun(subject), second = github.rerun(subject)
        #expect(second == nil)
        await first?.value
        #expect(said.map(\.isDone) == [true] && github.wait == 10) // GitHub takes a moment to say it's running
        #expect(await asked.changes.count == 1)
    }
}
