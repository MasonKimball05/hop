import HopCore
import SwiftUI

/// The Claude Code sessions open on this Mac; click one to go to the app it's in.
struct IslandClaude: View {
    let model: IslandModel
    let claude: ClaudeWatcher
    @Environment(\.theme) private var theme

    var body: some View {
        if claude.sessions.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "apple.terminal").font(.system(size: 22)).foregroundStyle(.secondary)
                Text(ClaudeWatcher.isOn ? "No sessions open" : "Claude Code is off here").font(.system(size: 14, weight: .semibold))
                Text(ClaudeWatcher.isOn ? "Claude Code sessions show here while they\u{2019}re open." : "Turn it on in Settings, under Island.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 96)
        } else {
            // Once a minute, for how long each has been at it.
            TimelineView(.everyMinute) { now in
                VStack(spacing: 6) {
                    ForEach(claude.sessions.prefix(Island.mostSessions)) { row($0, now: now.date) }
                }
            }
        }
    }

    private func row(_ session: ClaudeSession, now: Date) -> some View {
        Button { model.close(); ClaudeWatcher.show(session) } label: {
            HStack(spacing: 11) {
                Group {
                    switch session.state {
                    case .working: Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative).foregroundStyle(theme.accent)
                    case .waiting: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(theme.accent)
                    case .idle: Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 14, weight: .semibold)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).fontWeight(.semibold).lineLimit(1)
                    if session.title != session.folder { Text(session.folder).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(session.words(now: now)).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: Island.sessionHeight)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
