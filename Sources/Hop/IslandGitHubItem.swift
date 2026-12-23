import HopCore
import SwiftUI

/// One row of the GitHub page in more depth: how it stands, each of its checks, and what
/// can be done about it.
struct IslandGitHubItem: View {
    let model: IslandModel
    let github: GitHubWatcher
    @Environment(\.theme) private var theme

    var body: some View {
        if let row = github.chosen {
            VStack(spacing: Island.cardGap) {
                heading(row).frame(height: Island.githubHeading)
                checks.frame(height: Island.githubChecks(github.detail?.checks.count ?? 0))
                HStack(spacing: 8) {
                    IslandButton(title: "Open on GitHub", isMain: true) { open(row.url) }
                    if row.mark == .failed { IslandButton(title: "Re-run Failed Checks") { model.close(); github.rerun(row.subject) } }
                    IslandButton(title: "Dismiss") {
                        github.dismiss(row)
                        model.go(.github)
                    }
                }
                .frame(height: Island.githubButtons)
            }
            .padding(.bottom, Island.underPage)
            .task(id: row.id) { await github.follow(row) }
        }
    }

    private func heading(_ row: GitHubActivity.Row) -> some View {
        HStack(alignment: .top, spacing: 11) {
            GitHubRowMark(mark: row.mark).font(.system(size: 18, weight: .semibold)).frame(width: 24, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(row.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(row.words ?? (row.mark == .ready ? "Ready to merge" : row.mark == .passed ? "Passed" : "Running")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                }
                Text("\(row.detail) \u{00B7} \(GitHubActivity.ago(row.when, now: .now))").foregroundStyle(.secondary).lineLimit(1)
                Text(github.detail?.facts.joined(separator: " \u{00B7} ") ?? " ").foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.system(size: 11.5))
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var checks: some View {
        if let detail = github.detail, !detail.checks.isEmpty {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) { ForEach(detail.checks) { check($0) } }
            }
        } else {
            Text(github.detail != nil ? "It has no checks" : github.hasNoDetail ? "Couldn\u{2019}t get its checks from GitHub" : "Asking GitHub\u{2026}")
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func check(_ check: GitHubDetail.Check) -> some View {
        Button { if let url = check.url { open(url) } } label: {
            HStack(spacing: 10) {
                Group {
                    switch check.outcome {
                    case .failing: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    case .running: Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative).foregroundStyle(theme.accent)
                    case .passing: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .none: Image(systemName: "minus.circle").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13, weight: .semibold)).frame(width: 18)
                Text(check.name).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                if let detail = check.detail ?? (check.outcome == .none ? "Skipped" : nil) { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 12)
            .frame(height: Island.checkHeight)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(check.url == nil)
        .accessibilityLabel("\(check.name), \(check.outcome == .none ? "skipped" : check.outcome.word)")
    }

    private func open(_ url: URL) { model.close(); NSWorkspace.shared.open(url) }
}

/// How a row stands, as a symbol.
struct GitHubRowMark: View {
    let mark: GitHubActivity.Row.Mark
    @Environment(\.theme) private var theme

    var body: some View {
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
}
