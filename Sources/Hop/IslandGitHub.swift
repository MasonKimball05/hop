import HopCore
import SwiftUI

/// Your pull requests and runs on GitHub; click one to open it there.
struct IslandGitHub: View {
    let model: IslandModel
    let github: GitHubWatcher
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Island.cardGap) {
            if groups.isEmpty { nothing } else { list }
            HStack(spacing: 8) {
                if github.isSignedOut {
                    IslandButton(title: "Copy \u{201C}gh auth login\u{201D}") {
                        copy("gh auth login", said: "Copied. Paste it in a terminal")
                    }
                    IslandButton(title: "Try Again") { github.refresh(now: true) }
                } else if github.hasFailed {
                    IslandButton(title: groups.isEmpty ? "Try Again" : "Couldn\u{2019}t reach GitHub. Try Again") { github.refresh(now: true) }
                } else {
                    IslandButton(title: "Pull Requests") { open("https://github.com/pulls") }
                    IslandButton(title: count(github.activity?.issues, "Issue", "Issues")) { open("https://github.com/issues/assigned") }
                    IslandButton(title: github.unread.map { $0 >= 50 ? "50+ Unread" : $0 == 0 ? "Notifications" : "\($0) Unread" } ?? "Notifications") { open("https://github.com/notifications") }
                }
            }
            .frame(height: Island.githubButtons)
        }
        .padding(.bottom, Island.underPage)
        .task {
            github.refresh()
            await github.findFolders()
        }
    }

    private var groups: [GitHubActivity.Group] { github.activity?.groups(now: .now) ?? [] }

    private var nothing: some View {
        let (title, detail) = if !GitHubWatcher.isOn { ("GitHub is off here", "Turn it on in Settings, under Island.") }
            else if github.isSignedOut { ("Not signed in to GitHub", "Hop uses the gh command\u{2019}s sign-in. Run this in a terminal:") }
            else if github.hasFailed { ("Couldn\u{2019}t reach GitHub", "Check that you\u{2019}re online.") }
            else if github.activity == nil { ("Asking GitHub\u{2026}", "Your pull requests and runs show here.") }
            else { ("Nothing open", "Your pull requests and this week\u{2019}s runs show here.") }
        return VStack(spacing: 6) {
            IslandSymbol(name: GitHubMark.standIn, size: 22).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).frame(height: 96)
    }

    private var list: some View {
        // Once a minute, for how long ago each was.
        TimelineView(.everyMinute) { now in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(groups) { group in
                        Text(group.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                            .frame(height: Island.sessionHeading)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row($0, now: now.date) }
                    }
                }
            }
        }
        .frame(height: Island.sessionsHeight(groups.reduce(0) { $0 + $1.rows.count }, headings: groups.count))
    }

    private func row(_ row: GitHubActivity.Row, now: Date) -> some View {
        Button { open(row.url) } label: {
            HStack(spacing: 11) {
                mark(row.mark).font(.system(size: 14, weight: .semibold)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).fontWeight(.semibold).lineLimit(1)
                    Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(row.words ?? GitHubActivity.ago(row.when, now: now)).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: Island.sessionHeight)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open on GitHub") { open(row.url) }
            Button("Copy Link") { copy(row.url.absoluteString, said: "Link copied") }
            GitHubChangeButtons(model: model, github: github, subject: row.subject, hasFailed: row.mark == .failed)
            if let folder = github.folders[row.repo.lowercased()] {
                Divider()
                Button("Show in Finder") { model.close(); NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                Button("Open in Terminal") { model.close(); LauncherModel.openTerminal(at: folder) }
            }
        }
    }

    @ViewBuilder private func mark(_ mark: GitHubActivity.Row.Mark) -> some View {
        switch mark {
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .attention: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(theme.accent)
        case .review: Image(systemName: "eye.circle.fill").foregroundStyle(theme.accent)
        case .running: Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative).foregroundStyle(theme.accent)
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .passed: Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    private func count(_ number: Int?, _ one: String, _ many: String) -> String {
        guard let number, number > 0 else { return many }
        return "\(number) \(number == 1 ? one : many)"
    }

    private func open(_ page: String) { if let url = URL(string: page) { open(url) } }
    private func open(_ url: URL) { model.close(); NSWorkspace.shared.open(url) }

    private func copy(_ text: String, said: String) {
        model.close()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show(said, symbol: "doc.on.doc")
    }
}

/// In the menus of what's from GitHub: the two things that change something there.
struct GitHubChangeButtons: View {
    let model: IslandModel
    let github: GitHubWatcher
    let subject: GitHubActivity.Subject
    let hasFailed: Bool

    var body: some View {
        Divider()
        if hasFailed { Button("Re-run Failed Checks") { model.close(); github.rerun(subject) } }
        Button("Mark as Read on GitHub") { model.close(); github.markRead(subject) }
    }
}
