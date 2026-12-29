import AppKit
import HopCore

/// Keeps up with your pull requests, runs and releases on GitHub, for the island. `gh` does
/// the asking with its own sign-in, which Hop never sees.
@MainActor @Observable
final class GitHubWatcher {
    static let onKey = "island.github", newsKey = "island.githubNews"
    private static func isSet(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var isOn: Bool { isSet(onKey) && isThere }
    /// Whether this Mac has `gh`.
    nonisolated static var isThere: Bool { GitHubStatus.locateGH() != nil }

    enum Answer: Sendable {
        case found(GitHubActivity)
        case signedOut
        /// No internet, or GitHub is having trouble.
        case failed
    }

    private(set) var activity: GitHubActivity?
    private(set) var unread: Int?
    private(set) var isSignedOut = false
    private(set) var hasFailed = false
    /// Where your repos are on this Mac, by "owner/name" in lowercase.
    private(set) var folders: [String: URL] = [:]
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var news: ([GitHubActivity.News]) -> Void = { _ in }
    /// All of it, also when the island isn't to say so.
    @ObservationIgnored var everyNews: ([GitHubActivity.News]) -> Void = { _ in }
    @ObservationIgnored private let ask: @Sendable () async -> Answer
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var isLooking = false
    /// When the last answer came.
    @ObservationIgnored private var looked = Date.distantPast
    @ObservationIgnored private var searched = Date.distantPast

    @ObservationIgnored private let count: @Sendable () async -> Int?
    @ObservationIgnored private var counted = Date.distantPast

    /// How something you picked to change on GitHub went.
    @ObservationIgnored var said: (GitHubChanges.Result) -> Void = { _ in }
    @ObservationIgnored private let changes: GitHubChanges
    /// What's being changed, so a second click doesn't do it twice.
    @ObservationIgnored private var changing: Set<GitHubActivity.Subject> = []
    /// Something was started again: look often until then, as GitHub takes a moment to say so.
    @ObservationIgnored private var closely = Date.distantPast

    init(ask: @escaping @Sendable () async -> Answer = { await GitHubWatcher.askGitHub() }, count: @escaping @Sendable () async -> Int? = { await GitHubWatcher.countUnread() },
         changes: GitHubChanges = GitHubChanges(), defaults: UserDefaults = .standard) {
        (self.ask, self.count, self.changes, self.defaults) = (ask, count, changes, defaults)
        dismissed = defaults.dictionary(forKey: Self.dismissedKey) as? [String: String] ?? [:]
    }

    // MARK: Putting rows away

    nonisolated static let dismissedKey = "island.githubDismissed"
    @ObservationIgnored private let defaults: UserDefaults
    /// How each stood then, by its id: it's back once that's different.
    private var dismissed: [String: String] = [:]

    var groups: [GitHubActivity.Group] { activity?.groups(now: .now, dismissed: dismissed) ?? [] }
    private var everything: [GitHubActivity.Row] { activity?.groups(now: .now).flatMap(\.rows) ?? [] }
    var dismissedCount: Int { everything.count { dismissed[$0.id] == $0.stamp } }

    /// Only here: nothing changes on GitHub.
    func dismiss(_ row: GitHubActivity.Row) {
        // Those that aren't there any more are forgotten, so it doesn't grow for good.
        let there = Set(everything.map(\.id))
        dismissed = dismissed.filter { there.contains($0.key) }
        dismissed[row.id] = row.stamp
        keepDismissed()
    }

    func showDismissed() {
        dismissed = [:]
        keepDismissed()
    }

    private func keepDismissed() {
        defaults.set(dismissed, forKey: Self.dismissedKey)
        changed()
    }

    // MARK: One of them

    private var picked: GitHubActivity.Row?
    /// The row whose page is open, as it stands now; as it was, once it's gone from the list.
    var chosen: GitHubActivity.Row? { picked.map { picked in everything.first { $0.id == picked.id } ?? picked } }
    private(set) var detail: GitHubDetail?
    private(set) var hasNoDetail = false

    func choose(_ row: GitHubActivity.Row) {
        if row.id != picked?.id { (detail, hasNoDetail) = (nil, false) }
        picked = row
    }

    /// Keeps up with its checks while its page is open.
    func follow(_ row: GitHubActivity.Row) async {
        while !Task.isCancelled {
            let runs = if case .workflows(let repo, _, _) = row.subject { activity?.runs(in: repo, now: .now) ?? [] } else { [Int]() }
            let found = await changes.detail(row.subject, runs: runs)
            guard !Task.isCancelled, picked?.id == row.id else { return }
            // What it last knew is still worth showing.
            if let found { detail = found }
            hasNoDetail = found == nil && detail == nil
            changed()
            try? await Task.sleep(for: .seconds(detail?.isRunning == true || closely > .now ? 10 : 60))
        }
    }

    // MARK: Changing something

    @discardableResult
    func markRead(_ subject: GitHubActivity.Subject) -> Task<Void, Never>? {
        change(subject) { [changes] in await changes.markRead(subject) } then: { $0.counted = .distantPast }
    }

    @discardableResult
    func rerun(_ subject: GitHubActivity.Subject) -> Task<Void, Never>? {
        change(subject) { [changes] in await changes.rerun(subject) } then: { $0.closely = .now + 120 }
    }

    private func change(_ subject: GitHubActivity.Subject, _ act: @escaping @Sendable () async -> GitHubChanges.Result, then: @escaping @MainActor (GitHubWatcher) -> Void) -> Task<Void, Never>? {
        guard changing.insert(subject).inserted else { return nil }
        return Task {
            let result = await act()
            changing.remove(subject)
            said(result)
            guard result.isDone else { return }
            then(self)
            refresh(now: true)
        }
    }

    func update(_ isOn: Bool) {
        guard isOn != (watching != nil) else { return }
        if isOn { return watch() }
        watching?.cancel()
        watching = nil
        (activity, unread, isSignedOut, hasFailed, counted) = (nil, nil, false, false, .distantPast)
        (picked, detail, hasNoDetail) = (nil, nil, false)
        changed()
    }

    private func watch() {
        watching?.cancel()
        watching = Task {
            while !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 10))
            }
        }
    }

    /// Often while you're waiting on something; otherwise now and then.
    var wait: Double {
        if isSignedOut { return 600 }
        if closely > .now { return 10 }
        return activity?.going(now: .now).isEmpty == false ? 20 : 120
    }

    /// The page was opened, or Try Again pressed.
    func refresh(now: Bool = false) {
        guard watching != nil, !isLooking else { return }
        if now || Date.now.timeIntervalSince(looked) > 15 { watch() }
    }

    private func look() async {
        isLooking = true
        defer { isLooking = false }
        let answer = await ask()
        guard !Task.isCancelled else { return }
        take(answer)
        // GitHub wants a minute or more between these, however often the rest is asked for.
        guard case .found = answer, Date.now.timeIntervalSince(counted) > 90 else { return }
        counted = .now
        let unread = await count()
        if !Task.isCancelled { self.unread = unread }
    }

    func take(_ answer: Answer, at date: Date = .now) {
        let was = (activity, isSignedOut, hasFailed)
        var told: [GitHubActivity.News] = []
        switch answer {
        case .found(let now):
            if let activity { told = GitHubActivity.news(from: activity, looked: looked, to: now, at: date) }
            (activity, isSignedOut, hasFailed) = (now, false, false)
            looked = date
        case .signedOut: (activity, unread, isSignedOut, hasFailed) = (nil, nil, true, false)
        // What it last knew is still worth showing.
        case .failed: hasFailed = true
        }
        if was != (activity, isSignedOut, hasFailed) { changed() }
        if !told.isEmpty { everyNews(told) }
        if !told.isEmpty, Self.isSet(Self.newsKey) { news(told) }
    }

    /// Looks through your projects folder for where each repo is, now and then.
    func findFolders() async {
        guard Date.now.timeIntervalSince(searched) > 600 else { return }
        searched = .now
        let found = await Task.detached {
            var all: [String: URL] = [:]
            for repo in Repos.scan() {
                guard let remote = try? await Shell.run("/usr/bin/git", ["-C", repo.url.path, "config", "--get", "remote.origin.url"]),
                      let page = Repos.webURL(fromRemote: remote), let name = GitHubActivity.repo(of: page), all[name] == nil else { continue }
                all[name] = repo.url
            }
            return all
        }.value
        if found != folders { folders = found }
    }

    nonisolated static func askGitHub() async -> Answer {
        guard let gh = GitHubStatus.locateGH() else { return .failed }
        let answer = await Shell.output(gh.path, ["api", "graphql", "-f", "query=\(GitHubActivity.query)"], environment: quiet, timeout: 30)
        guard let found = GitHubActivity(json: Data(answer.text.utf8)) else {
            // What gh ends with when it isn't signed in; a sign-in that was taken back says so instead.
            return answer.status == 4 || answer.text.contains("\"Bad credentials\"") ? .signedOut : .failed
        }
        return .found(found)
    }

    /// How many notifications haven't been read; nil when it can't tell.
    nonisolated static func countUnread() async -> Int? {
        guard let gh = GitHubStatus.locateGH() else { return nil }
        let count = await Shell.output(gh.path, ["api", "notifications?per_page=50", "--jq", "length"], environment: quiet, timeout: 20)
        return Int(count.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    nonisolated static let quiet = ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "NO_COLOR": "1"]
}
