import AppKit
import HopCore

/// Tells the Claude Code session in a repo how its checks and releases went, when you've turned
/// that on: once the session is at rest, and while enough of your plan is left for that kind.
@MainActor
final class ClaudeTeller {
    static let onKey = "claudeNews.on", rulesKey = "claudeNews.rules", quietKey = "claudeNews.quietRepos"

    /// What it needs from outside, so it can be tried without any of it.
    struct Outside {
        var sessions: @Sendable () async -> [ClaudeSession] = { ClaudeWatcher.read(ClaudeWatcher.folder) ?? [] }
        var place: @Sendable (ClaudeSession) async -> ClaudeNews.Place? = { await ClaudeTeller.place(of: $0) }
        var usage: @Sendable () async -> ClaudeNews.Usage? = { await ClaudeUsage.shared.read() }
        var isWaiting: @Sendable (String) -> Bool = { ClaudeMailbox().isWaiting($0) }
        var send: @Sendable (String, String) async -> Bool = { await ClaudeMailbox().send($0, to: $1) }
    }

    private struct Item {
        let news: GitHubActivity.News
        let kind: ClaudeNews.Kind
        let session: ClaudeSession
        var until = Date.distantPast
        /// Said on the island that it's waiting.
        var isSaid = false
    }

    enum Said: Equatable {
        case sent(ClaudeSession, count: Int)
        /// For your plan to have room again, or for Hop to be able to tell.
        case waits(ClaudeSession, usage: ClaudeNews.Usage?)
    }

    private let outside: Outside
    private let defaults: UserDefaults
    private var items: [Item] = []
    private var looking: Task<Void, Never>?
    private var isLooking = false
    /// GitHub as it is now; nil while it can't be reached.
    var activity: () -> GitHubActivity? = { nil }
    var said: (Said) -> Void = { _ in }

    init(_ outside: Outside = Outside(), defaults: UserDefaults = .standard) { (self.outside, self.defaults) = (outside, defaults) }

    var isOn: Bool { defaults.bool(forKey: Self.onKey) }
    var count: Int { items.count }
    private var rules: [ClaudeNews.Kind: ClaudeNews.Rule] { ClaudeNews.rules(from: defaults.data(forKey: Self.rulesKey)) }
    private func isQuiet(_ repo: String) -> Bool { (defaults.stringArray(forKey: Self.quietKey) ?? []).contains(repo.lowercased()) }

    func take(_ news: [GitHubActivity.News]) async {
        let rules = rules
        let wanted = news.compactMap { item in ClaudeNews.Kind(item).flatMap { rules[$0]?.isOn == true && item.subject.repo.map(isQuiet) == false ? (item, $0) : nil } }
        guard isOn, !wanted.isEmpty else { return }
        var places: [ClaudeNews.Place] = []
        for session in await outside.sessions() { if let place = await outside.place(session) { places.append(place) } }
        for (item, kind) in wanted {
            guard let repo = item.subject.repo else { continue }
            var branch: String?
            if case .pull(_, let number) = item.subject { branch = activity()?.pulls.first { $0.repo == repo && $0.number == number }?.branch }
            guard let session = ClaudeNews.session(for: repo, branch: branch, in: places) else { continue }
            // Only the latest about the same thing.
            items.removeAll { $0.news.subject.isSame(as: item.subject) }
            items.append(Item(news: item, kind: kind, session: session))
        }
        await look()
        watch()
    }

    /// Now and then, for as long as something waits.
    private func watch() {
        guard looking == nil, !items.isEmpty else { return }
        looking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20), tolerance: .seconds(5))
                guard let self, !self.items.isEmpty else { break }
                await self.look()
            }
            self?.looking = nil
        }
    }

    func look(at now: Date = .now) async {
        guard !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        guard isOn else { return items = [] }
        let rules = rules
        items.removeAll { item in rules[item.kind]?.isOn != true || item.news.subject.repo.map(isQuiet) != false }
        // What's so now can't be told without it.
        guard !items.isEmpty, let activity = activity() else { return }
        items.removeAll { !ClaudeNews.isStillTrue($0.news, in: activity) }
        let open = await outside.sessions()
        items.removeAll { item in !open.contains { $0.id == item.session.id } }
        // Not in the middle of something, and not one that can't be reached yet.
        let ready = open.filter { session in session.state == .idle && items.contains { $0.session.id == session.id && $0.until <= now } && outside.isWaiting(session.id) }
        guard !ready.isEmpty else { return }
        let usage = await outside.usage()
        for session in ready {
            var send: [GitHubActivity.News] = [], mustWait = false
            for index in items.indices.reversed() where items[index].session.id == session.id && items[index].until <= now {
                switch rules[items[index].kind].map({ ClaudeNews.decide($0, usage: usage, now: now) }) ?? .skip {
                case .send: send.insert(items[index].news, at: 0)
                case .skip: items.remove(at: index)
                case .hold(let until):
                    if !items[index].isSaid { mustWait = true }
                    (items[index].until, items[index].isSaid) = (until, true)
                }
            }
            if mustWait { said(.waits(session, usage: usage)) }
            guard let text = ClaudeNews.text(send) else {
                items.removeAll { send.contains($0.news) }
                continue
            }
            // One that wasn't picked up is tried again.
            guard await outside.send(text, session.id) else { continue }
            items.removeAll { $0.session.id == session.id && send.contains($0.news) }
            said(.sent(session, count: send.count))
        }
    }

    /// Asks git, so that a worktree counts as its repo.
    nonisolated static func place(of session: ClaudeSession) async -> ClaudeNews.Place? {
        let folder = session.location.path
        let remote = await Shell.output("/usr/bin/git", ["-C", folder, "config", "--get", "remote.origin.url"], timeout: 5).text
        guard let page = Repos.webURL(fromRemote: remote), let repo = GitHubActivity.repo(of: page) else { return nil }
        let branch = await Shell.output("/usr/bin/git", ["-C", folder, "branch", "--show-current"], timeout: 5).text
        return ClaudeNews.Place(session: session, repo: repo, branch: branch.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
