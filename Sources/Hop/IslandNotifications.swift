import AppKit
import HopCore
import SwiftUI

/// The last notifications: other apps' as they came up, and Hop's own.
struct IslandNotifications: View {
    let model: IslandModel
    let watcher: NotificationWatcher

    var body: some View {
        VStack(spacing: Island.cardGap) {
            if watcher.items.isEmpty {
                nothing
            } else {
                list
                HStack(spacing: 8) {
                    IslandButton(title: "Clear All") { watcher.clear() }
                    if watcher.canSeeBanners {
                        IslandButton(title: "Notification Settings") { open(Self.settings) }
                    } else {
                        IslandButton(title: "See Other Apps\u{2019} Too") { open(Self.accessibility) }
                    }
                }
                .frame(height: Island.githubButtons)
            }
        }
        .padding(.bottom, Island.underPage)
        .onAppear { watcher.markSeen() }
        .onDisappear { watcher.markSeen() }
        // For a repo's folder, in its rows' menus.
        .task { if watcher.items.contains(where: { $0.source == .github }) { await model.github?.findFolders() } }
    }

    static let settings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
    static let accessibility = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private func open(_ url: URL) {
        model.close()
        NSWorkspace.shared.open(url)
    }

    private var nothing: some View {
        let detail = watcher.canSeeBanners ? "Notifications show here as they come in, until Hop quits."
            : "Hop\u{2019}s own show here. Allow Hop under Accessibility to keep other apps\u{2019} too."
        return VStack(spacing: 6) {
            IslandSymbol(name: "bell", size: 22).foregroundStyle(.secondary)
            Text("No notifications yet").font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).frame(height: 96)
    }

    private var list: some View {
        // Once a minute, for how long ago each was.
        TimelineView(.everyMinute) { now in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(watcher.items) { Row(item: $0, now: now.date, model: model, watcher: watcher) }
                }
            }
        }
        .frame(height: Island.notificationsHeight(watcher.items.count))
    }

    static func symbol(_ source: RecentNotification.Source) -> String {
        switch source {
        case .app: "bell.fill"
        case .claudeCode: ClaudeMark.standIn
        case .askClaude: "sparkles"
        case .github: GitHubMark.standIn
        case .download: "arrow.down.circle.fill"
        case .focus: "timer"
        case .battery: "battery.25percent"
        case .miniPC: IslandTool.miniPC.symbol
        case .umbra: LauncherModel.umbraSymbol
        }
    }

    @MainActor private static var icons: [String: NSImage] = [:]

    /// The sending app's icon, from the running app or where apps are kept.
    @MainActor static func icon(for name: String) -> NSImage? {
        if let known = icons[name] { return known }
        let running = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }
        guard let path = (running?.bundleURL ?? NotificationWatcher.app(named: name))?.path else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[name] = image
        return image
    }
}

/// One of them: a click goes to it, and with the pointer on it there's a menu and a cross.
private struct Row: View {
    let item: RecentNotification
    let now: Date
    let model: IslandModel
    let watcher: NotificationWatcher
    @State private var isPointed = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button { model.close(); watcher.open(item) } label: {
            HStack(alignment: .top, spacing: 11) {
                icon.frame(width: 26, height: 26).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.sender).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(item.age(now: now)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                            .opacity(isPointed ? 0 : 1)
                    }
                    Text(item.title).fontWeight(.semibold).lineLimit(1)
                    if let more = [item.subtitle, item.body].compactMap(\.self).joined(separator: " \u{00B7} ").nilIfEmpty {
                        Text(more).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Island.notificationHeight)
            .background(.white.opacity(isPointed ? 0.13 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Over the row's button rather than in it, which would take their clicks.
        .overlay(alignment: .topTrailing) {
            // Always there, only unseen: a menu mustn't go when the pointer leaves the row for it.
            HStack(spacing: 0) {
                Menu { actions } label: { small("ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden)
                    .help("More").accessibilityLabel("More")
                Button { watcher.remove(item) } label: { small("xmark") }
                    .help("Remove").accessibilityLabel("Remove")
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6).padding(.top, 2)
            .opacity(isPointed ? 1 : 0)
            .allowsHitTesting(isPointed)
        }
        .onHover { isPointed = $0 }
        .contextMenu { actions }
    }

    private func small(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            .frame(width: 24, height: 22).contentShape(Rectangle())
    }

    @ViewBuilder private var actions: some View {
        switch item.about {
        case .github(let kind, let page, let subject):
            Button("Open on GitHub") { open() }
            Button("Copy Link") { copy(page.absoluteString, said: "Link copied") }
            if let subject, let github = model.github { GitHubChangeButtons(model: model, github: github, subject: subject, hasFailed: kind == .failed) }
            if let repo = GitHubActivity.repo(of: page), let folder = model.github?.folders[repo] { places(folder) }
        case .session(_, _, let folder):
            Button("Show Session") { open() }
            places(folder)
        case .terminal:
            Button("Show in Umbra") { open() }
        case nil:
            Button("Open") { open() }
        }
        Button("Copy Text") { copy(item.text, said: "Copied") }
        Divider()
        Button("Remove") { watcher.remove(item) }
        if watcher.items.count(where: { item.fromSender.covers($0) }) > 1 {
            Button("Clear All from \(item.sender)") { watcher.clear(item.fromSender) }
        }
        Divider()
        if let kind = item.ofItsKind {
            Button("Don\u{2019}t Keep \(kind.name)") { watcher.stopKeeping(kind) }
        }
        Button("Don\u{2019}t Keep Any from \(item.sender)") { watcher.stopKeeping(item.fromSender) }
        if case .app(let name) = item.source {
            Button("Notification Settings for \(name)") { model.close(); NSWorkspace.shared.open(NotificationWatcher.settings(for: name)) }
        }
    }

    @ViewBuilder private func places(_ folder: URL) -> some View {
        Divider()
        Button("Show in Finder") { model.close(); NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        Button("Open in Terminal") { model.close(); LauncherModel.openTerminal(at: folder) }
        Divider()
    }

    private func open() { model.close(); watcher.open(item) }

    private func copy(_ text: String, said: String) {
        model.close()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show(said, symbol: "doc.on.doc")
    }

    private var symbol: String {
        if case .github(let kind, _, _) = item.about { kind.symbol } else { IslandNotifications.symbol(item.source) }
    }

    @ViewBuilder
    private var icon: some View {
        switch item.source {
        case .app(let name):
            if let image = IslandNotifications.icon(for: name) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                IslandSymbol(name: "bell.fill", size: 13).foregroundStyle(theme.accent)
                    .frame(width: 26, height: 26).background(theme.accent.opacity(0.17), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        default:
            IslandSymbol(name: symbol, size: 13).foregroundStyle(theme.accent)
                .frame(width: 26, height: 26).background(theme.accent.opacity(0.17), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

extension GitHubActivity.News.Kind {
    var symbol: String {
        switch self {
        case .failed: "xmark.circle.fill"
        case .asked: "eye.circle.fill"
        case .released: "shippingbox.fill"
        case .passed: "checkmark.circle.fill"
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
