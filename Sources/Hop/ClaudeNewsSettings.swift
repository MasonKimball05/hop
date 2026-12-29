import HopCore
import SwiftUI

/// Settings ▸ Island ▸ GitHub: which news a Claude Code session gets, and up to how much of your plan.
struct ClaudeNewsSettings: View {
    private var mailbox = ClaudeMailbox()
    @AppStorage(ClaudeTeller.onKey) private var isOn = false
    @AppStorage(ClaudeTeller.rulesKey) private var saved = Data()
    @State private var problem = false
    @State private var isSetUp = true
    @State private var usage: ClaudeNews.Usage?
    @State private var hasAsked = false
    @State private var repos: [String] = []
    @State private var quiet = Set(UserDefaults.standard.stringArray(forKey: ClaudeTeller.quietKey) ?? [])

    var body: some View {
        Toggle(isOn: Binding { isOn } set: { set($0) }) {
            Text("Tell Claude Code how checks and releases went")
            Text("The session in that repo gets a message once it\u{2019}s at rest, and starts working on it, which uses some of your plan. For this, Hop adds a hook to Claude Code\u{2019}s settings on this Mac. Sessions that are open already join in after their next answer.")
        }
        .task(id: isOn) { await look() }
        if problem { note("Hop couldn\u{2019}t change ~/.claude/settings.json, so it left it as it is. Check that it\u{2019}s valid JSON.") }
        if isOn {
            if !isSetUp {
                LabeledContent {
                    Button("Put It Back") { set(true) }
                } label: { note("Hop\u{2019}s hook isn\u{2019}t in Claude Code\u{2019}s settings any more, or hooks are turned off there, so sessions aren\u{2019}t told.") }
            }
            ForEach(ClaudeNews.Kind.allCases, id: \.self) { kind in
                let rule = rule(kind)
                LabeledContent {
                    HStack(spacing: 8) {
                        if rule.wrappedValue.isOn {
                            Picker("Up to", selection: rule.limit) { ForEach(Array(stride(from: 10, through: 100, by: 10)), id: \.self) { Text("Up to \($0)%").tag($0) } }.labelsHidden().fixedSize()
                            Picker("After that", selection: rule.waits) {
                                Text("Then wait").tag(true)
                                Text("Then skip").tag(false)
                            }.labelsHidden().fixedSize()
                        }
                        Toggle(kind.name, isOn: rule.isOn).labelsHidden()
                    }
                } label: { Text(kind.name) }
            }
            note("The percentage is how much of your Claude plan is used, 5-hour or weekly, whichever is higher. What waits is sent once there\u{2019}s room, if it\u{2019}s still true, the session is still open and Hop hasn\u{2019}t been quit. Failed releases are told apart by the workflow\u{2019}s name: release, publish or deploy.")
            LabeledContent("Used now") {
                Text(usage?.words ?? (hasAsked ? "Hop can\u{2019}t tell. Sign in to Claude Code again, and update it" : "Looking\u{2026}")).foregroundStyle(.secondary)
            }
            if !(repos + quiet).isEmpty {
                LabeledContent("Repos") {
                    Menu(quiet.isEmpty ? "All" : "All but \(quiet.count)") {
                        ForEach(Set(repos + quiet).sorted(), id: \.self) { repo in Toggle(repo, isOn: Binding { !quiet.contains(repo) } set: { count(repo, $0) }) }
                    }.fixedSize()
                }
            }
        }
    }

    private func rule(_ kind: ClaudeNews.Kind) -> Binding<ClaudeNews.Rule> {
        Binding { ClaudeNews.rules(from: saved)[kind] ?? kind.usual } set: { rule in
            var rules = ClaudeNews.rules(from: saved)
            rules[kind] = rule
            saved = ClaudeNews.data(rules) ?? saved
        }
    }

    private func set(_ on: Bool) {
        problem = !mailbox.set(on)
        // Off is off, also when the hook couldn't be taken out: it does nothing by itself.
        if !on || !problem { isOn = on }
        isSetUp = mailbox.isSetUp
    }

    private func count(_ repo: String, _ counts: Bool) {
        if counts { quiet.remove(repo) } else { quiet.insert(repo) }
        UserDefaults.standard.set(quiet.sorted(), forKey: ClaudeTeller.quietKey)
    }

    private func look() async {
        guard isOn else { return }
        isSetUp = mailbox.isSetUp
        var found: Set<String> = []
        for session in ClaudeWatcher.read(ClaudeWatcher.folder) ?? [] { if let place = await ClaudeTeller.place(of: session) { found.insert(place.repo) } }
        repos = found.sorted()
        usage = await ClaudeUsage.shared.read()
        hasAsked = true
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }
}
