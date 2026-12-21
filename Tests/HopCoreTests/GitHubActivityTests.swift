import Foundation
import Testing
@testable import HopCore

@Suite struct GitHubActivityTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func pull(_ number: Int, checks: String? = nil, merge: String = "CLEAN", mergeable: String = "MERGEABLE", review: String? = nil, draft: Bool = false, head: String = "a", updated: Double = -600) -> [String: Any] {
        ["id": "PR\(number)", "number": number, "title": "Change \(number)", "url": "https://github.com/me/app/pull/\(number)", "updatedAt": stamp(updated), "isDraft": draft,
         "reviewDecision": review ?? NSNull(), "mergeable": mergeable, "mergeStateStatus": merge, "author": ["login": "pat"], "repository": ["nameWithOwner": "me/app"],
         "commits": ["nodes": [["commit": ["oid": head, "statusCheckRollup": checks.map { ["state": $0] } ?? NSNull()] as [String: Any]]]]]
    }

    private func run(_ id: Int, _ name: String, _ conclusion: String?, start: Double, end: Double = 0, by: String = "me", event: String = "push") -> [String: Any] {
        ["databaseId": id, "status": conclusion == nil ? "IN_PROGRESS" : "COMPLETED", "conclusion": conclusion ?? NSNull(), "createdAt": stamp(start), "updatedAt": stamp(end),
         "creator": ["login": by], "workflowRun": ["url": "https://github.com/me/app/actions/runs/\(id)", "event": event, "workflow": ["name": name]]]
    }

    /// What every repo has some of: an app that was asked and never answered.
    private var ghost: [String: Any] {
        ["databaseId": 1, "status": "QUEUED", "conclusion": NSNull(), "createdAt": stamp(-60), "updatedAt": stamp(-60), "creator": ["login": "me"], "workflowRun": NSNull()]
    }

    private func repo(_ runs: [[String: Any]], name: String = "me/app", release: (String, Double)? = nil) -> [String: Any] {
        ["nameWithOwner": name, "latestRelease": release.map { ["tagName": $0.0, "url": "https://github.com/me/app/releases/x", "publishedAt": stamp($0.1)] } ?? NSNull(),
         "defaultBranchRef": ["target": ["checkSuites": ["nodes": [ghost] + runs]]]]
    }

    private func stamp(_ offset: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(offset)) }

    private func activity(_ pulls: [[String: Any]] = [], asked: [[String: Any]] = [], repos: [[String: Any]] = []) throws -> GitHubActivity {
        let json: [String: Any] = ["data": ["viewer": ["login": "me", "repositories": ["nodes": repos]], "mine": ["nodes": pulls], "asked": ["nodes": asked], "issues": ["issueCount": 3]] as [String: Any]]
        return try #require(GitHubActivity(json: JSONSerialization.data(withJSONObject: json)))
    }

    private func news(_ before: GitHubActivity, _ after: GitHubActivity, looked: Double = -120) -> [String] {
        GitHubActivity.news(from: before, looked: now.addingTimeInterval(looked), to: after, at: now).map(\.text)
    }

    @Test func pullsByWhatTheyNeed() throws {
        let all = try activity([pull(1, checks: "FAILURE"), pull(2, merge: "DIRTY", mergeable: "CONFLICTING"), pull(3, review: "CHANGES_REQUESTED"), pull(4, checks: "PENDING"),
                                pull(5), pull(6, checks: "SUCCESS"), pull(7, checks: "SUCCESS", merge: "UNKNOWN", mergeable: "UNKNOWN"), pull(8, merge: "BLOCKED", review: "REVIEW_REQUIRED"), pull(9, draft: true)],
                               asked: [pull(10)])
        #expect(all.pulls.map(\.standing) == [.failing, .conflicts, .changesRequested, .running, .ready, .ready, .waiting, .waiting, .draft])
        let groups = all.groups(now: now)
        #expect(groups.map(\.name) == ["Needs you", "Checks running", "Ready to merge", "Open"] && groups.map(\.rows.count) == [4, 1, 2, 3])
        #expect(groups[0].rows.map(\.words) == ["Checks failed", "Conflicts", "Changes requested", "Review"] && groups[0].rows[3].detail == "app #10 by pat")
        #expect(all.issues == 3)
    }

    /// "Queued" for good, they'd have it say something's running for good.
    @Test func appsThatNeverAnsweredArentRuns() throws {
        let all = try activity(repos: [repo([])])
        #expect(all.repos[0].runs.isEmpty && all.groups(now: now).isEmpty && all.going(now: now).isEmpty)
    }

    @Test func theLatestOfEachWorkflow() throws {
        let runs = try activity(repos: [repo([run(2, "CI", "FAILURE", start: -900, end: -800), run(3, "CI", "SUCCESS", start: -500, end: -300), run(4, "Release", nil, start: -100),
                                              run(5, "Dependabot Updates", "FAILURE", start: -50, event: "dynamic")])])
        #expect(runs.repos[0].runs.map(\.id) == [3, 4])
        let row = try #require(runs.groups(now: now).first?.rows.first)
        #expect(row.mark == .running && row.title == "app" && row.detail == "Release")
        // Months old, or running since yesterday.
        #expect(try activity(repos: [repo([run(6, "CI", "FAILURE", start: -5_000_000, end: -5_000_000), run(7, "Deploy", nil, start: -90_000, end: -90_000)])]).groups(now: now).isEmpty)
        // The ones to look at go first.
        let sorted = try activity(repos: [repo([run(1, "CI", "SUCCESS", start: -50)], name: "me/fine"), repo([run(2, "CI", nil, start: -50)], name: "me/busy"), repo([run(3, "CI", "FAILURE", start: -50)], name: "me/broken")])
        #expect(sorted.groups(now: now)[0].rows.map(\.title) == ["broken", "busy", "fine"])
    }

    @Test func onlyYoursAreGoing() throws {
        let all = try activity([pull(1, checks: "PENDING")], repos: [repo([run(2, "CI", nil, start: -60)]), repo([run(3, "CI", nil, start: -60, by: "sam")], name: "sam/app")])
        #expect(all.going(now: now).map(\.title) == ["Change 1", "app"])
        #expect(all.going(now: now.addingTimeInterval(8 * 3600)).isEmpty)
        // Every night, in a repo of yours.
        let nightly = try activity(repos: [repo([run(4, "Nightly", nil, start: -60, event: "schedule")])]), done = try activity(repos: [repo([run(4, "Nightly", "SUCCESS", start: -60, event: "schedule")])])
        #expect(nightly.going(now: now).isEmpty && news(nightly, done).isEmpty && done.groups(now: now)[0].rows.count == 1)
    }

    @Test func checksFinishing() throws {
        let running = try activity([pull(1, checks: "PENDING")]), passed = try activity([pull(1, checks: "SUCCESS")]), failed = try activity([pull(1, checks: "FAILURE")])
        #expect(news(running, passed) == ["Checks passed on \u{201C}Change 1\u{201D}"] && news(running, failed) == ["Checks failed on \u{201C}Change 1\u{201D}"])
        #expect(try news(passed, passed).isEmpty && news(failed, failed).isEmpty && news(passed, running).isEmpty && news(activity(), passed).isEmpty)
        // Pushed to and done between two looks.
        #expect(try news(passed, activity([pull(1, checks: "FAILURE", head: "b")])).count == 1)
        // The Mac was asleep.
        #expect(news(running, passed, looked: -7200).isEmpty)
    }

    @Test func runsFinishingTogether() throws {
        let both = try activity(repos: [repo([run(2, "CI", nil, start: -300), run(3, "Release", nil, start: -280)])])
        let one = try activity(repos: [repo([run(2, "CI", "SUCCESS", start: -300, end: -100), run(3, "Release", nil, start: -280)])])
        let done = try activity(repos: [repo([run(2, "CI", "SUCCESS", start: -300, end: -100), run(3, "Release", "SUCCESS", start: -280)])])
        #expect(news(both, one).isEmpty && news(one, done) == ["CI and Release passed on app"] && news(done, done).isEmpty)
        // A failure doesn't wait, and what passes after it isn't news.
        let bad = try activity(repos: [repo([run(2, "CI", "FAILURE", start: -300, end: -100), run(3, "Release", nil, start: -280)])])
        let end = try activity(repos: [repo([run(2, "CI", "FAILURE", start: -300, end: -100), run(3, "Release", "SUCCESS", start: -280)])])
        #expect(news(both, bad) == ["CI failed on app"] && news(bad, end).isEmpty)
        // Somebody else's push, and one that was canceled.
        #expect(try news(activity(repos: [repo([run(2, "CI", nil, start: -300, by: "sam")])]), activity(repos: [repo([run(2, "CI", "FAILURE", start: -300, by: "sam")])])).isEmpty)
        #expect(try news(both, activity(repos: [repo([run(2, "CI", "CANCELLED", start: -300), run(3, "Release", "CANCELLED", start: -280)])])).isEmpty)
        // Never seen running: started and done since the last look, in a repo that's new here.
        #expect(try news(activity(), activity(repos: [repo([run(9, "CI", "SUCCESS", start: -60)])])) == ["CI passed on app"])
        #expect(try news(activity(), activity(repos: [repo([run(9, "CI", "SUCCESS", start: -900, end: -800)])])).isEmpty)
    }

    @Test func releases() throws {
        let before = try activity(repos: [repo([run(3, "Release", nil, start: -280)], release: ("v1.4.0", -90_000))])
        // Out a moment before the run that made it ends.
        let out = try activity(repos: [repo([run(3, "Release", nil, start: -280)], release: ("v1.5.0", -10))]), done = try activity(repos: [repo([run(3, "Release", "SUCCESS", start: -280)], release: ("v1.5.0", -10))])
        #expect(news(before, out) == ["app 1.5.0 is out"] && news(out, done).isEmpty && news(before, done) == ["app 1.5.0 is out"])
        #expect(try news(before, activity(repos: [repo([], release: ("release-2026", -10))])) == ["app has a new release"])
        // The newest was deleted, so an old one is the latest again.
        #expect(news(out, before).isEmpty)
    }

    @Test func theMostPressingFirst() throws {
        let before = try activity([pull(1, checks: "PENDING"), pull(2, checks: "PENDING")])
        let after = try activity([pull(1, checks: "SUCCESS"), pull(2, checks: "FAILURE")], asked: [pull(3, updated: -5), pull(4, updated: -90_000)]) // the second was only out of reach
        #expect(GitHubActivity.news(from: before, looked: now, to: after, at: now).map(\.kind) == [.failed, .asked, .passed])
    }

    @Test func answersThatArent() {
        #expect(GitHubActivity(json: Data("{\"message\":\"Bad credentials\"}".utf8)) == nil && GitHubActivity(json: Data()) == nil)
        // An organization left gaps.
        let some = GitHubActivity(json: Data("{\"data\":{\"viewer\":{\"login\":\"me\",\"repositories\":{\"nodes\":[null]}},\"mine\":{\"nodes\":[null,{}]},\"asked\":null},\"errors\":[{}]}".utf8))
        #expect(some?.pulls.isEmpty == true && some?.repos.isEmpty == true)
    }

    @Test func reposOnThisMac() throws {
        #expect(try GitHubActivity.repo(of: #require(Repos.webURL(fromRemote: "git@github.com:Me/App.git"))) == "me/app")
        #expect(try GitHubActivity.repo(of: #require(URL(string: "https://gitlab.com/me/app"))) == nil)
    }
}
