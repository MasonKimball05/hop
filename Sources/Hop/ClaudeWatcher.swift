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

    /// The app at the top of what started this process.
    private static func app(running process: Int32) -> NSRunningApplication? {
        var process = process
        for _ in 0..<12 where process > 1 {
            if let app = NSRunningApplication(processIdentifier: process), app.activationPolicy == .regular { return app }
            var info = proc_bsdinfo()
            guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
            process = Int32(info.pbi_ppid)
        }
        return nil
    }
}
