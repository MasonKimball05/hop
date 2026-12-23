import HopCore
import SwiftUI

/// Your pull requests and runs on GitHub; click one for more about it.
struct IslandGitHub: View {
    let model: IslandModel
    let github: GitHubWatcher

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

    private var groups: [GitHubActivity.Group] { github.groups }

    private var nothing: some View {
        let (title, detail) = if !GitHubWatcher.isOn { ("GitHub is off here", "Turn it on in Settings, under Island.") }
            else if github.isSignedOut { ("Not signed in to GitHub", "Hop uses the gh command\u{2019}s sign-in. Run this in a terminal:") }
            else if github.hasFailed { ("Couldn\u{2019}t reach GitHub", "Check that you\u{2019}re online.") }
            else if github.activity == nil { ("Asking GitHub\u{2026}", "Your pull requests and runs show here.") }
            else if github.dismissedCount > 0 { ("All dismissed", "They come back when something changes.") }
            else { ("Nothing open", "Your pull requests and this week\u{2019}s runs show here.") }
        return VStack(spacing: 6) {
            IslandSymbol(name: GitHubMark.standIn, size: 22).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            if github.dismissedCount > 0 { bringBack }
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
                        ForEach(group.rows) { Row(row: $0, now: now.date, model: model, github: github, open: { open($0) }, copy: { copy($0, said: $1) }) }
                    }
                    if github.dismissedCount > 0 { bringBack.frame(height: Island.sessionHeading) }
                }
            }
        }
        .frame(height: Island.sessionsHeight(groups.reduce(0) { $0 + $1.rows.count }, headings: groups.count + (github.dismissedCount > 0 ? 1 : 0)))
    }

    private var bringBack: some View {
        Button("\(github.dismissedCount) dismissed. Show Again") { github.showDismissed() }
            .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(.secondary)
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

/// A click opens its page; with the pointer on it there's a cross that puts it away.
private struct Row: View {
    let row: GitHubActivity.Row
    let now: Date
    let model: IslandModel
    let github: GitHubWatcher
    let open: (URL) -> Void
    let copy: (String, String) -> Void
    @State private var isPointed = false

    var body: some View {
        Button {
            github.choose(row)
            model.go(.githubItem)
        } label: {
            HStack(spacing: 11) {
                GitHubRowMark(mark: row.mark).font(.system(size: 14, weight: .semibold)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).fontWeight(.semibold).lineLimit(1)
                    Text(row.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(row.words ?? GitHubActivity.ago(row.when, now: now)).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
                    .opacity(isPointed ? 0 : 1)
            }
            .padding(.horizontal, 12)
            .frame(height: Island.sessionHeight)
            .background(.white.opacity(isPointed ? 0.13 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Over the row's button rather than in it, which would take its click.
        .overlay(alignment: .trailing) {
            Button { github.dismiss(row) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss").accessibilityLabel("Dismiss")
            .padding(.trailing, 6)
            .opacity(isPointed ? 1 : 0)
            .allowsHitTesting(isPointed)
        }
        .onHover { isPointed = $0 }
        .contextMenu {
            Button("Open on GitHub") { open(row.url) }
            Button("Copy Link") { copy(row.url.absoluteString, "Link copied") }
            Button("Dismiss") { github.dismiss(row) }
            GitHubChangeButtons(model: model, github: github, subject: row.subject, hasFailed: row.mark == .failed)
            if let folder = github.folders[row.repo.lowercased()] {
                Divider()
                Button("Show in Finder") { model.close(); NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                Button("Open in Terminal") { model.close(); LauncherModel.openTerminal(at: folder) }
            }
        }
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
