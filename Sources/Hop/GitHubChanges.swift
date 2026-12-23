import Foundation
import HopCore

/// The two things Hop can change on GitHub, through `gh`, each only when you pick it; and
/// a closer look at one thing there, which only reads.
struct GitHubChanges: Sendable {
    /// What `gh` printed for these arguments, and how it ended; checks say for themselves.
    var gh: @Sendable ([String]) async -> (status: Int32, text: String) = { arguments in
        guard let gh = GitHubStatus.locateGH() else { return (-1, "") }
        return await Shell.output(gh.path, arguments, environment: GitHubWatcher.quiet, timeout: 30)
    }

    struct Result: Equatable, Sendable {
        let text: String
        var isDone = false
    }

    static let unreachable = Result(text: "Couldn\u{2019}t reach GitHub")

    /// Marks GitHub's notifications about this as read, and no others.
    func markRead(_ subject: GitHubActivity.Subject) async -> Result {
        guard let repo = subject.repo else { return Self.unreachable }
        var release: String?
        if case .release(_, let tag) = subject {
            guard let tag = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) else { return Self.unreachable }
            let found = await gh(["api", "repos/\(repo)/releases/tags/\(tag)", "--jq", ".url"])
            guard found.status == 0 else { return Self.unreachable }
            release = found.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var theirs: [GitHubActivity.Unread] = []
        for page in 1...4 {
            let answer = await gh(["api", "repos/\(repo)/notifications?per_page=50&page=\(page)"])
            guard answer.status == 0, let some = GitHubActivity.Unread.list(Data(answer.text.utf8)) else { return Self.unreachable }
            theirs += some.filter { $0.isAbout(subject, release: release) }
            if some.count < 50 { break }
        }
        guard !theirs.isEmpty else { return Result(text: "Nothing unread on GitHub about \(subject.name)") }
        for one in theirs {
            guard await gh(["api", "--method", "PATCH", "notifications/threads/\(one.id)"]).status == 0 else { return Result(text: "GitHub didn\u{2019}t mark \(subject.name) as read") }
        }
        return Result(text: "Marked \(subject.name) as read", isDone: true)
    }

    /// Runs the jobs that failed again, for a pull request's latest commit or for these runs.
    func rerun(_ subject: GitHubActivity.Subject) async -> Result {
        guard let repo = subject.repo else { return Self.unreachable }
        let runs: [Int]
        switch subject {
        case .release: return Result(text: "A release has no checks to re-run")
        case .workflows(_, _, let failed): runs = failed
        case .pull(_, let number):
            let head = await gh(["api", "repos/\(repo)/pulls/\(number)", "--jq", ".head.sha"]), commit = head.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard head.status == 0, !commit.isEmpty, commit.allSatisfy(\.isHexDigit) else { return Self.unreachable }
            let answer = await gh(["api", "repos/\(repo)/actions/runs?head_sha=\(commit)&per_page=100"])
            guard answer.status == 0, let failed = GitHubActivity.failedRuns(Data(answer.text.utf8)) else { return Self.unreachable }
            runs = failed
        }
        // Another service's checks can fail too, and only it can run them again.
        guard !runs.isEmpty else { return Result(text: "No failed GitHub Actions to re-run on \(subject.name)") }
        var started = 0
        for run in runs where await gh(["api", "--method", "POST", "repos/\(repo)/actions/runs/\(run)/rerun-failed-jobs"]).status == 0 { started += 1 }
        if started == 0 { return Result(text: "GitHub wouldn\u{2019}t re-run \(subject.name). It may be running already, or too old") }
        return Result(text: started < runs.count ? "Re-running \(started) of \(runs.count) failed runs on \(subject.name)" : "Re-running what failed: \(subject.name)", isDone: true)
    }

    /// A pull request's checks, or the jobs in a repo's `runs`. Nil when it can't be told.
    func detail(_ subject: GitHubActivity.Subject, runs: [Int]) async -> GitHubDetail? {
        guard let repo = subject.repo else { return nil }
        switch subject {
        case .release: return nil
        case .pull(_, let number):
            let parts = repo.split(separator: "/")
            let answer = await gh(["api", "graphql", "-f", "query=\(GitHubDetail.query)", "-f", "owner=\(parts[0])", "-f", "name=\(parts[1])", "-F", "number=\(number)"])
            return GitHubDetail(pull: Data(answer.text.utf8))
        case .workflows:
            // Each takes two questions, and past a few it's better seen on GitHub.
            let found = await withTaskGroup(of: (Int, Data, Data).self) { group in
                for (place, run) in runs.prefix(4).enumerated() {
                    group.addTask {
                        async let about = gh(["api", "repos/\(repo)/actions/runs/\(run)"])
                        async let jobs = gh(["api", "repos/\(repo)/actions/runs/\(run)/jobs?per_page=50"])
                        return await (place, Data(about.text.utf8), Data(jobs.text.utf8))
                    }
                }
                return await group.reduce(into: []) { $0.append($1) }.sorted { $0.0 < $1.0 }
            }
            return GitHubDetail(runs: found.map { ($0.1, $0.2) })
        }
    }
}
