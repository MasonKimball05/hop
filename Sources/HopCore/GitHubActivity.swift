import Foundation

/// Your pull requests, reviews, runs and releases, for the island's GitHub page: one
/// request through `gh`, which keeps the sign-in to itself. This only reads; `Subject` is
/// for the two things that change something.
public struct GitHubActivity: Equatable, Sendable {
    public struct Pull: Equatable, Identifiable, Sendable {
        public enum Standing: Sendable { case failing, conflicts, changesRequested, running, ready, waiting, draft }

        public let id: String
        public let number: Int
        public let title: String
        public let url: URL
        /// "owner/name"
        public let repo: String
        public let author: String
        /// The commit its checks are for.
        public let head: String
        public let branch: String
        public let checks: GitHubStatus.Outcome
        public let standing: Standing
        public let updated: Date
    }

    public struct Run: Equatable, Identifiable, Sendable {
        public let id: Int
        public let workflow: String
        public let outcome: GitHubStatus.Outcome
        public let url: URL
        /// You pushed what it's for, or started it: not one that runs by itself every night.
        public let isMine: Bool
        public let started: Date
        public let updated: Date
    }

    public struct Release: Equatable, Sendable {
        public let tag: String
        public let url: URL
        public let published: Date
    }

    public struct Repository: Equatable, Sendable {
        public let name: String
        /// The latest of each workflow, for what's on the main branch now.
        public let runs: [Run]
        public let release: Release?
    }

    public let pulls: [Pull]
    /// Other people's, waiting for your review.
    public let asked: [Pull]
    public let repos: [Repository]
    /// Open issues assigned to you.
    public let issues: Int

    // MARK: Reading it

    public static let query = """
    query{
     viewer{login repositories(first:8,ownerAffiliations:[OWNER,COLLABORATOR,ORGANIZATION_MEMBER],isArchived:false,orderBy:{field:PUSHED_AT,direction:DESC}){nodes{
      nameWithOwner latestRelease{tagName url publishedAt}
      defaultBranchRef{target{... on Commit{checkSuites(last:30){nodes{databaseId status conclusion createdAt updatedAt creator{login} workflowRun{url event workflow{name}}}}}}}}}}
     mine:search(query:"is:pr is:open author:@me archived:false sort:updated-desc",type:ISSUE,first:30){nodes{...pull}}
     asked:search(query:"is:pr is:open review-requested:@me archived:false sort:updated-desc",type:ISSUE,first:20){nodes{...pull}}
     issues:search(query:"is:issue is:open assignee:@me archived:false",type:ISSUE){issueCount}
    }
    fragment pull on PullRequest{id number title url headRefName updatedAt isDraft reviewDecision mergeable mergeStateStatus author{login} repository{nameWithOwner}
     commits(last:1){nodes{commit{oid statusCheckRollup{state}}}}}
    """

    /// Nil when it isn't an answer. One with errors as well still counts: an organization
    /// that wants its own sign-in leaves gaps in the rest.
    public init?(json: Data) {
        guard let all = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let data = all["data"] as? [String: Any],
              let viewer = data["viewer"] as? [String: Any], let me = viewer["login"] as? String else { return nil }
        let dates = ISO8601DateFormatter()
        func nodes(_ item: Any?) -> [[String: Any]] { ((item as? [String: Any])?["nodes"] as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
        func date(_ item: Any?) -> Date { (item as? String).flatMap(dates.date) ?? .distantPast }
        func link(_ item: Any?) -> URL? { (item as? String).flatMap(URL.init).flatMap { $0.scheme == "https" ? $0 : nil } }

        func pull(_ item: [String: Any]) -> Pull? {
            guard let id = item["id"] as? String, let number = item["number"] as? Int, let title = item["title"] as? String, let url = link(item["url"]),
                  let repo = (item["repository"] as? [String: Any])?["nameWithOwner"] as? String else { return nil }
            let commit = nodes(item["commits"]).first?["commit"] as? [String: Any]
            let checks = Self.checks((commit?["statusCheckRollup"] as? [String: Any])?["state"] as? String)
            let merge = item["mergeStateStatus"] as? String
            let standing: Pull.Standing = if checks == .failing { .failing }
                else if item["mergeable"] as? String == "CONFLICTING" || merge == "DIRTY" { .conflicts }
                else if item["reviewDecision"] as? String == "CHANGES_REQUESTED" { .changesRequested }
                else if checks == .running { .running }
                else if item["isDraft"] as? Bool == true { .draft }
                // Anything else, GitHub hasn't worked out yet or a rule is in the way.
                else if merge == "CLEAN" || merge == "HAS_HOOKS" { .ready } else { .waiting }
            return Pull(id: id, number: number, title: title, url: url, repo: repo, author: (item["author"] as? [String: Any])?["login"] as? String ?? "Someone",
                        head: commit?["oid"] as? String ?? "", branch: item["headRefName"] as? String ?? "", checks: checks, standing: standing, updated: date(item["updatedAt"]))
        }

        func run(_ item: [String: Any]) -> Run? {
            // Every app that could check a commit gets an entry, "queued" for good if it never
            // does. Only those with a run are real, and GitHub's own upkeep is no news.
            guard let id = item["databaseId"] as? Int, let run = item["workflowRun"] as? [String: Any], let event = run["event"] as? String, event != "dynamic", let url = link(run["url"]) else { return nil }
            return Run(id: id, workflow: (run["workflow"] as? [String: Any])?["name"] as? String ?? "CI", outcome: Self.outcome(item), url: url,
                       isMine: (item["creator"] as? [String: Any])?["login"] as? String == me && ["push", "workflow_dispatch", "release"].contains(event), started: date(item["createdAt"]), updated: date(item["updatedAt"]))
        }

        pulls = nodes(data["mine"]).compactMap(pull)
        asked = nodes(data["asked"]).compactMap(pull)
        issues = (data["issues"] as? [String: Any])?["issueCount"] as? Int ?? 0
        repos = nodes(viewer["repositories"]).compactMap { item in
            guard let name = item["nameWithOwner"] as? String else { return nil }
            let target = (item["defaultBranchRef"] as? [String: Any])?["target"] as? [String: Any]
            let runs = Dictionary(grouping: nodes(target?["checkSuites"]).compactMap(run), by: \.workflow).values
                .compactMap { $0.max { ($0.started, $0.id) < ($1.started, $1.id) } }.sorted { ($0.started, $0.id) < ($1.started, $1.id) }
            let latest = item["latestRelease"] as? [String: Any]
            let release = latest.flatMap { found in (found["tagName"] as? String).flatMap { tag in link(found["url"]).map { Release(tag: tag, url: $0, published: date(found["publishedAt"])) } } }
            return Repository(name: name, runs: runs, release: release)
        }
    }

    private static func checks(_ state: String?) -> GitHubStatus.Outcome {
        switch state {
        case "SUCCESS": .passing
        case "FAILURE", "ERROR": .failing
        case "PENDING", "EXPECTED": .running
        default: .none // it has none
        }
    }

    private static func outcome(_ run: [String: Any]) -> GitHubStatus.Outcome {
        guard run["status"] as? String == "COMPLETED" else { return .running }
        return switch run["conclusion"] as? String {
        case "SUCCESS", "NEUTRAL", "SKIPPED": .passing
        case "FAILURE", "TIMED_OUT", "STARTUP_FAILURE": .failing
        default: .none // canceled, mostly for a newer one
        }
    }

    // MARK: On the page

    public struct Row: Equatable, Identifiable, Sendable {
        public enum Mark: Sendable { case failed, attention, review, running, ready, waiting, passed }

        public let id: String
        public let mark: Mark
        public let title: String
        public let detail: String
        /// "Checks failed"; without any, when it was.
        public let words: String?
        public let when: Date
        public let url: URL
        public let repo: String
        public let subject: Subject
        /// How it stood: dismissed, it stays away until this is different.
        public let stamp: String
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let name: String
        public let rows: [Row]
        public var id: String { name }
    }

    /// Runs older than this aren't worth a row.
    static let recent = 7 * 24 * 3600.0
    /// One that's been going longer than this is stuck, or waiting for somebody.
    static let longest = 6 * 3600.0
    static let mostRepos = 5

    /// - Parameter dismissed: how each stood when it was put away, by its id.
    public func groups(now: Date, dismissed: [String: String] = [:]) -> [Group] {
        everything(now: now).map { group in Group(name: group.name, rows: group.rows.filter { dismissed[$0.id] != $0.stamp }) }.filter { !$0.rows.isEmpty }
    }

    private func everything(now: Date) -> [Group] {
        // Not whether it can be merged, which GitHub often hasn't worked out yet.
        func stamp(_ pull: Pull) -> String { "\(Int(pull.updated.timeIntervalSince1970)) \(pull.head) \(pull.checks.word)\(pull.standing == .conflicts ? " conflicts" : "")" }
        func row(_ pull: Pull, _ mark: Row.Mark, _ words: String?) -> Row {
            Row(id: pull.id, mark: mark, title: pull.title, detail: "\(Self.short(pull.repo)) #\(pull.number)", words: words, when: pull.updated, url: pull.url, repo: pull.repo, subject: .pull(repo: pull.repo, number: pull.number), stamp: stamp(pull))
        }
        func rows(_ standing: Pull.Standing, _ mark: Row.Mark, _ words: String? = nil) -> [Row] { pulls.filter { $0.standing == standing }.map { row($0, mark, words) } }
        let reviews = asked.map { pull in
            Row(id: "review-" + pull.id, mark: .review, title: pull.title, detail: "\(Self.short(pull.repo)) #\(pull.number) by \(pull.author)", words: "Review", when: pull.updated, url: pull.url, repo: pull.repo, subject: .pull(repo: pull.repo, number: pull.number), stamp: stamp(pull))
        }
        let runs = repos.compactMap { Self.row($0, now: now) }.enumerated()
            .sorted { (Self.rank($0.element.mark), $0.offset) < (Self.rank($1.element.mark), $1.offset) }.map(\.element)
        return [
            Group(name: "Needs you", rows: rows(.failing, .failed, "Checks failed") + rows(.conflicts, .attention, "Conflicts") + rows(.changesRequested, .attention, "Changes requested") + reviews),
            Group(name: "Checks running", rows: rows(.running, .running)),
            Group(name: "Ready to merge", rows: rows(.ready, .ready)),
            Group(name: "Open", rows: rows(.waiting, .waiting, "Waiting") + rows(.draft, .waiting, "Draft")),
            Group(name: "Latest runs", rows: Array(runs.prefix(Self.mostRepos))),
        ]
    }

    private static func rank(_ mark: Row.Mark) -> Int { mark == .failed ? 0 : mark == .running ? 1 : 2 }

    /// The latest of each workflow in a repo that's worth a row.
    private static func recent(_ repo: Repository, now: Date) -> [Run] {
        repo.runs.filter { now.timeIntervalSince($0.updated) < recent && $0.outcome != .none && ($0.outcome != .running || $0.isGoing(now)) }
    }

    /// Those runs' numbers on GitHub, what failed first.
    public func runs(in repo: String, now: Date) -> [Int] {
        let runs = repos.first { $0.name == repo }.map { Self.recent($0, now: now) } ?? []
        return (runs.filter { $0.outcome == .failing } + runs.filter { $0.outcome == .running } + runs.filter { $0.outcome == .passing }).compactMap(\.number)
    }

    private static func row(_ repo: Repository, now: Date) -> Row? {
        let runs = recent(repo, now: now)
        guard let last = runs.max(by: { $0.updated < $1.updated }) else { return nil }
        let failed = runs.filter { $0.outcome == .failing }, going = runs.filter { $0.outcome == .running }
        let (mark, words, about): (Row.Mark, String?, [Run]) = if !failed.isEmpty { (.failed, "Failed", failed) } else if !going.isEmpty { (.running, "Running", going) } else { (.passed, nil, runs) }
        return Row(id: "runs-" + repo.name, mark: mark, title: short(repo.name), detail: names(about), words: words, when: last.updated, url: (about.last ?? last).url, repo: repo.name,
                   subject: .workflows(repo: repo.name, names: about.map(\.workflow), failed: failed.compactMap(\.number)),
                   stamp: "\(words ?? "Passed") " + about.map { "\($0.id)" }.sorted().joined(separator: " "))
    }

    /// "CI and Release"; "3 workflows" when that would go on.
    static func names(_ runs: [Run]) -> String {
        runs.count > 2 ? "\(runs.count) workflows" : runs.map(\.workflow).joined(separator: " and ")
    }

    /// "owner/name" without the owner.
    public static func short(_ repo: String) -> String { repo.split(separator: "/").last.map(String.init) ?? repo }

    /// "6 min ago"
    public static func ago(_ date: Date, now: Date) -> String {
        let minutes = max(Int(now.timeIntervalSince(date) / 60), 0)
        return minutes < 1 ? "Just now" : minutes < 60 ? "\(minutes) min ago" : minutes < 60 * 24 ? "\(minutes / 60) h ago" : "\(minutes / 60 / 24) d ago"
    }

    /// What you're waiting on now: each with what it's called and what's running.
    public func going(now: Date) -> [(title: String, detail: String)] {
        pulls.filter { $0.standing == .running && now.timeIntervalSince($0.updated) < Self.longest }.map { ($0.title, "Checks running on \(Self.short($0.repo)) #\($0.number)") }
            + repos.compactMap { repo in
                let runs = repo.runs.filter { $0.isMine && $0.isGoing(now) }
                return runs.isEmpty ? nil : (Self.short(repo.name), "\(Self.names(runs)) running")
            }
    }

    // MARK: News

    public struct News: Equatable, Sendable {
        /// In the order they're worth saying.
        public enum Kind: Int, Sendable { case failed, asked, released, passed }
        public let kind: Kind
        public let text: String
        public let url: URL
        /// What it's about: news of the same thing later on takes its place.
        public let thread: String
        public let subject: Subject

        init(kind: Kind, text: String, url: URL, thread: String? = nil, subject: Subject) {
            (self.kind, self.text, self.url, self.thread, self.subject) = (kind, text, url, thread ?? url.absoluteString, subject)
        }
    }

    /// Looked at longer ago than this, it's too late to say what happened since.
    static let gap = 30 * 60.0

    /// What happened between two looks, the most pressing first: your checks and runs
    /// finishing, releases coming out, and reviews asked of you. `looked`: when `before` was.
    public static func news(from before: GitHubActivity, looked: Date, to now: GitHubActivity, at date: Date) -> [News] {
        guard date.timeIntervalSince(looked) < gap else { return [] }
        // GitHub's clock and this Mac's can differ a little.
        let since = looked.addingTimeInterval(-60)
        var out: [News] = []
        for pull in now.pulls {
            let subject = Subject.pull(repo: pull.repo, number: pull.number)
            guard let was = before.pulls.first(where: { $0.id == pull.id }), was.checks == .running || was.head != pull.head else { continue }
            if pull.checks == .failing { out.append(News(kind: .failed, text: "Checks failed on \(quoted(pull.title))", url: pull.url, subject: subject)) }
            if pull.checks == .passing { out.append(News(kind: .passed, text: "Checks passed on \(quoted(pull.title))", url: pull.url, subject: subject)) }
        }
        for repo in now.repos {
            let was = before.repos.first { $0.name == repo.name }, name = short(repo.name)
            if let release = repo.release, release.tag != was?.release?.tag, release.published > since {
                let version = release.tag.first == "v" ? String(release.tag.dropFirst()) : release.tag
                let isVersion = version.first?.isNumber == true && version.contains(".")
                out.append(News(kind: .released, text: isVersion ? "\(name) \(version) is out" : "\(name) has a new release", url: release.url, subject: .release(repo: repo.name, tag: release.tag)))
            }
            let mine = repo.runs.filter(\.isMine)
            /// Ended since the last look.
            let ended = mine.filter { run in
                guard run.outcome != .running else { return false }
                guard let old = was?.runs.first(where: { $0.id == run.id }) else { return run.updated > since }
                return old.outcome == .running
            }
            let failed = ended.filter { $0.outcome == .failing }
            if let first = failed.first {
                out.append(News(kind: .failed, text: "\(names(failed)) failed on \(name)", url: first.url, thread: "\(repo.name) \(names(failed))",
                                subject: .workflows(repo: repo.name, names: failed.map(\.workflow), failed: failed.compactMap(\.number))))
                continue
            }
            // Once they're all done, rather than one at a time.
            guard let start = ended.filter({ $0.outcome == .passing }).map(\.started).min(), !mine.contains(where: { $0.isGoing(date) }) else { continue }
            let together = mine.filter { $0.updated > start }
            // Told already: one failed, or what they were for is out.
            guard let last = together.last, !together.contains(where: { $0.outcome == .failing }), repo.release.map({ $0.published > start }) != true else { continue }
            let fine = together.filter { $0.outcome == .passing }, passed = names(fine)
            out.append(News(kind: .passed, text: "\(passed) passed on \(name)", url: last.url, thread: "\(repo.name) \(passed)",
                            subject: .workflows(repo: repo.name, names: fine.map(\.workflow), failed: [])))
        }
        // There can be more than are asked for, so an old one can turn up here too.
        for pull in now.asked where pull.updated > since && !before.asked.contains(where: { $0.id == pull.id }) {
            out.append(News(kind: .asked, text: "\(quoted(pull.title)) needs your review", url: pull.url, subject: .pull(repo: pull.repo, number: pull.number)))
        }
        return out.enumerated().sorted { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }.map(\.element)
    }

    private static func quoted(_ title: String) -> String { "\u{201C}\(title.count > 50 ? title.prefix(49) + "\u{2026}" : title[...])\u{201D}" }

    /// "owner/name", lowercase, of a page on GitHub; nil for one that's somewhere else.
    public static func repo(of page: URL) -> String? {
        let parts = page.path.split(separator: "/")
        return page.host()?.lowercased() == "github.com" && parts.count >= 2 ? parts.prefix(2).joined(separator: "/").lowercased() : nil
    }
}

extension GitHubActivity.Run {
    func isGoing(_ now: Date) -> Bool { outcome == .running && now.timeIntervalSince(started) < GitHubActivity.longest }
}
