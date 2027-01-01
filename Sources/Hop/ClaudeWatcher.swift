import AppKit
import HopCore

/// Keeps up with the Claude Code sessions open on this Mac, for the island.
@MainActor @Observable
final class ClaudeWatcher {
    static let onKey = "island.claude", newsKey = "island.claudeNews"
    private static func isSet(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var isOn: Bool { isSet(onKey) }

    private(set) var sessions: [ClaudeSession] = []
    @ObservationIgnored var changed: () -> Void = {}
    /// One finished, or needs you.
    @ObservationIgnored var news: (ClaudeSession) -> Void = { _ in }
    @ObservationIgnored private var watching: Task<Void, Never>?
    nonisolated static let folder = URL.homeDirectory.appending(path: ".claude/sessions")

    var working: [ClaudeSession] { sessions.filter { $0.state != .idle } }

    func update(_ isOn: Bool) {
        guard isOn != (watching != nil) else { return }
        watching?.cancel()
        watching = nil
        guard isOn else {
            sessions = []
            return changed()
        }
        watching = Task {
            while !Task.isCancelled {
                let now = await Task.detached { Self.read(Self.folder) }.value
                guard !Task.isCancelled else { return }
                set(now ?? [])
                // Claude Code rewrites these in place, which nothing announces. Few and tiny.
                try? await Task.sleep(for: .seconds(now == nil ? 60 : 3), tolerance: .seconds(1))
            }
        }
    }

    func set(_ read: [ClaudeSession]) {
        let now = ClaudeSession.sorted(ClaudeSession.carried(read, from: sessions))
        guard now != sessions else { return }
        let told = ClaudeSession.news(from: sessions, to: now)
        sessions = now
        changed()
        if Self.isSet(Self.newsKey) { told.prefix(1).forEach(news) }
    }

    /// Nil without Claude Code.
    nonisolated static func read(_ folder: URL) -> [ClaudeSession]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let all = names.filter { $0.hasSuffix(".json") }.compactMap { try? Data(contentsOf: folder.appending(path: $0)) }.compactMap(ClaudeSession.init(json:))
        // One that crashed leaves its file behind.
        return all.filter { kill($0.process, 0) == 0 || errno == EPERM }
    }

    /// Brings the app it's in forward: Claude, at that session, or a terminal or an editor.
    static func show(_ session: ClaudeSession) {
        if let tab = umbraTab(of: session) { return LauncherModel.openInUmbra(tab.link) }
        let app = app(running: session.process)
        guard let link = session.link, let claude = app?.bundleURL else { app?.activate(); return }
        NSWorkspace.shared.open([link], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { Task { @MainActor in app?.activate() } }
        }
    }

    /// Whether you're in that app already.
    static func isInFront(_ session: ClaudeSession) -> Bool {
        app(running: session.process).map { $0 == NSWorkspace.shared.frontmostApplication } ?? false
    }

    /// The tab it's in, when that's in Umbra on this Mac.
    static func umbraTab(of session: ClaudeSession, folder: URL = Umbra.defaultFile.deletingLastPathComponent()) -> Umbra.Tab? {
        guard Integrations.isOn(.umbra), app(running: session.process)?.bundleIdentifier.map(Umbra.bundleIDs.contains) == true,
              let written = (try? Data(contentsOf: folder.appending(path: Umbra.tabsFile))).flatMap(Umbra.tabs) else { return nil }
        return Umbra.tab(of: line(from: session.process), in: written)
    }

    /// The app at the top of what started this process.
    private static func app(running process: Int32) -> NSRunningApplication? {
        line(from: process).lazy.compactMap(NSRunningApplication.init).first { $0.activationPolicy == .regular }
    }

    /// This process, what started it, what started that, and so on.
    static func line(from process: Int32) -> [Int32] {
        var line: [Int32] = [], process = process
        while line.count < 12, process > 1 {
            line.append(process)
            var info = proc_bsdinfo()
            guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            process = Int32(info.pbi_ppid)
        }
        return line
    }
}
