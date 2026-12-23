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

    /// So the island's list keeps only the latest of each.
    @Test func laterNewsIsOfTheSameThread() throws {
        func threads(_ before: GitHubActivity, _ after: GitHubActivity) -> [String] { GitHubActivity.news(from: before, looked: now.addingTimeInterval(-120), to: after, at: now).map(\.thread) }
        let pending = try activity([pull(1, checks: "PENDING")])
        let failed = try threads(pending, activity([pull(1, checks: "FAILURE")])), fixed = try threads(pending, activity([pull(1, checks: "SUCCESS", head: "b")]))
        #expect(failed.count == 1 && failed == fixed)
        // The same workflow's next run, though not the page it's on; another's says nothing about it.
        func ran(_ id: Int, _ name: String, _ end: String) throws -> [String] {
            try threads(activity(repos: [repo([run(id, name, nil, start: -60)])]), activity(repos: [repo([run(id, name, end, start: -60)])]))
        }
        let bad = try ran(2, "CI", "FAILURE")
        #expect(try bad.count == 1 && bad == ran(3, "CI", "SUCCESS") && bad != ran(4, "Release", "SUCCESS"))
    }

    @Test func knowsWhatEachIsAbout() throws {
        let all = try activity([pull(7, checks: "FAILURE")], repos: [repo([run(2, "CI", "FAILURE", start: -300), run(3, "Release", "SUCCESS", start: -280)])])
        let rows = all.groups(now: now).flatMap(\.rows)
        // By the run's own number, from its page: `databaseId` is that of the checks around it.
        #expect(rows.map(\.subject) == [.pull(repo: "me/app", number: 7), .workflows(repo: "me/app", names: ["CI"], failed: [2])])
        #expect(rows.map(\.subject.name) == ["app #7", "CI on app"])
        for odd in ["me", "me/", "me/app/x", "me/..", "me/a?b", "me/a b"] { #expect(GitHubActivity.Subject.pull(repo: odd, number: 1).repo == nil) }
    }

    @Test func dismissedUntilSomethingChanges() throws {
        func all(_ checks: String = "SUCCESS", merge: String = "CLEAN", mergeable: String = "MERGEABLE", updated: Double = -600, end: String? = nil) throws -> GitHubActivity {
            try activity([pull(1, checks: checks, merge: merge, mergeable: mergeable, updated: updated), pull(2)], repos: [repo([run(2, "CI", end, start: -300)])])
        }
        let first = try all(), rows = first.groups(now: now).flatMap(\.rows)
        let dismissed = Dictionary(uniqueKeysWithValues: rows.filter { $0.id != "PR2" }.map { ($0.id, $0.stamp) })
        func left(_ activity: GitHubActivity) -> [String] { activity.groups(now: now, dismissed: dismissed).flatMap(\.rows).map(\.id).sorted() }
        #expect(rows.count == 3 && left(first) == ["PR2"])
        // GitHub not knowing yet whether it can be merged is no change.
        #expect(try left(all(merge: "UNKNOWN", mergeable: "UNKNOWN")) == ["PR2"])
        #expect(try left(all("FAILURE")) == ["PR1", "PR2"] && left(all(merge: "DIRTY", mergeable: "CONFLICTING")) == ["PR1", "PR2"] && left(all(updated: -5)) == ["PR1", "PR2"])
        #expect(try left(all(end: "SUCCESS")) == ["PR2", "runs-me/app"])
        #expect(first.runs(in: "me/app", now: now) == [2] && first.runs(in: "me/other", now: now).isEmpty)
    }

    @Test func aPullRequestsChecks() throws {
        let json = #"""
        {"data":{"repository":{"pullRequest":{"state":"OPEN","isDraft":false,"reviewDecision":"APPROVED","mergeable":"CONFLICTING","additions":340,"deletions":20,"changedFiles":12,"baseRefName":"main","headRefName":"seasons",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":{"contexts":{"nodes":[
        {"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://github.com/x","startedAt":"2026-12-21T10:00:00Z","completedAt":"2026-12-21T10:02:30Z","checkSuite":{"workflowRun":{"workflow":{"name":"CI"}}}},
        {"__typename":"CheckRun","name":"docs","status":"COMPLETED","conclusion":"SKIPPED","detailsUrl":null,"startedAt":null,"completedAt":null,"checkSuite":{"workflowRun":null}},
        {"__typename":"CheckRun","name":"lint","status":"IN_PROGRESS","conclusion":null,"detailsUrl":"javascript:x","startedAt":"2026-12-21T10:00:00Z","completedAt":null,"checkSuite":null},
        {"__typename":"StatusContext","context":"deploy","state":"FAILURE","targetUrl":"https://example.com"}]}}}}]}}}}}
        """#
        let detail = try #require(GitHubDetail(pull: Data(json.utf8)))
        #expect(detail.facts == ["seasons into main", "12 files, +340 \u{2212}20", "Approved", "Conflicts with main"])
        #expect(detail.checks.map(\.name) == ["deploy", "lint", "test", "docs"] && detail.isRunning)
        #expect(detail.checks.map(\.detail) == [nil, "Running", "CI \u{00B7} 2 min", nil] && detail.checks[1].url == nil)
        #expect(GitHubDetail(pull: Data(#"{"data":{"repository":null}}"#.utf8)) == nil)
    }

    @Test func aReposJobs() throws {
        let run = Data(#"{"name":"CI","head_branch":"main","display_title":"Add seasons","actor":{"login":"pat"}}"#.utf8)
        let jobs = Data(#"{"jobs":[{"id":1,"name":"build","status":"completed","conclusion":"success","started_at":"2026-12-21T10:00:00Z","completed_at":"2026-12-21T10:00:40Z","html_url":"https://github.com/x"},{"id":2,"name":"test","status":"completed","conclusion":"failure","steps":[{"name":"Set up","status":"completed","conclusion":"success"},{"name":"Run tests","status":"completed","conclusion":"failure"}]},{"id":3,"name":"sign","status":"queued","conclusion":null,"steps":[]}]}"#.utf8)
        let one = try #require(GitHubDetail(runs: [(run, jobs)])), two = try #require(GitHubDetail(runs: [(run, jobs), (Data(), Data())]))
        #expect(one.facts == ["main", "Add seasons", "by pat"] && one.checks.map(\.name) == ["test", "sign", "build"])
        #expect(one.checks.map(\.detail) == ["Failed at Run tests", "Waiting to start", "40 s"] && two.checks[0].detail == "CI \u{00B7} Failed at Run tests")
        #expect(GitHubDetail(runs: []) == nil && GitHubDetail(runs: [(Data(), Data())]) == nil)
    }

    @Test func findsItsOwnNotifications() throws {
        func item(_ id: String, _ type: String, _ title: String, _ url: String?, unread: Bool = true) -> [String: Any] {
            ["id": id, "unread": unread, "subject": ["type": type, "title": title, "url": url ?? NSNull()] as [String: Any]]
        }
        let api = "https://api.github.com/repos/me/app"
        let all = try #require(GitHubActivity.Unread.list(JSONSerialization.data(withJSONObject: [
            item("1", "PullRequest", "A", api + "/pulls/7"), item("2", "PullRequest", "B", api + "/pulls/17"), item("3", "Issue", "C", api + "/issues/7"),
            item("4", "CheckSuite", "CI workflow run failed for main branch", nil), item("5", "CheckSuite", "CI Nightly workflow run failed for main branch", nil),
            item("6", "Release", "1.5", api + "/releases/55"), item("7", "PullRequest", "Read", api + "/pulls/7", unread: false), item("x/y", "PullRequest", "Odd", api + "/pulls/7"),
        ])))
        func about(_ subject: GitHubActivity.Subject, release: String? = nil) -> [String] { all.filter { $0.isAbout(subject, release: release) }.map(\.id) }
        #expect(about(.pull(repo: "me/app", number: 7)) == ["1"])
        #expect(about(.workflows(repo: "me/app", names: ["CI"], failed: [])) == ["4"])
        #expect(about(.release(repo: "me/app", tag: "v1.5")).isEmpty && about(.release(repo: "me/app", tag: "v1.5"), release: api + "/releases/55") == ["6"])
        #expect(GitHubActivity.Unread.list(Data(#"{"message":"Bad credentials"}"#.utf8)) == nil)
    }

    @Test func onlyTheLatestFailuresGoAgain() throws {
        func run(_ id: Int, _ workflow: Int, _ number: Int, _ end: String?, event: String = "push") -> [String: Any] { ["id": id, "workflow_id": workflow, "run_number": number, "event": event, "conclusion": end ?? NSNull()] }
        let json = try JSONSerialization.data(withJSONObject: ["workflow_runs": [run(1, 10, 1, "failure"), run(2, 10, 2, "success"), run(3, 11, 1, "failure"), run(4, 11, 1, "timed_out", event: "pull_request"),
                                                                                 run(5, 12, 1, nil), run(6, 13, 1, "cancelled")]])
        #expect(GitHubActivity.failedRuns(json) == [3, 4] && GitHubActivity.failedRuns(Data("{}".utf8)) == nil)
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
