import Foundation
import HopCore

/// Where Hop leaves a message for a Claude Code session, and the hook in Claude Code's settings that picks it up.
struct ClaudeMailbox: Sendable {
    var box = ConfigFile.folder.appending(path: "Claude Code")
    var settings = URL.homeDirectory.appending(path: ".claude/settings.json")

    private var script: URL { box.appending(path: "wait.sh") }
    private var on: URL { box.appending(path: "on") }

    var isSetUp: Bool {
        ClaudeNews.isIn(try? Data(contentsOf: settings), script: script.path) && FileManager.default.isExecutableFile(atPath: script.path) && FileManager.default.fileExists(atPath: on.path)
    }

    /// Puts the hook in or takes it out. False when Claude Code's settings couldn't be read or written; they're then as they were.
    func set(_ isOn: Bool) -> Bool {
        let files = FileManager.default
        do {
            if isOn {
                try files.createDirectory(at: box, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try Data(ClaudeNews.script.utf8).write(to: script, options: .atomic)
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
                try Data().write(to: on)
            } else if files.fileExists(atPath: on.path) {
                // Those waiting now go away by themselves.
                try files.removeItem(at: on)
            }
            // Where it really is, for one kept with other dotfiles.
            let file = settings.resolvingSymlinksInPath()
            let isThere = files.fileExists(atPath: file.path)
            guard isThere || isOn else { return true }
            let was = isThere ? try Data(contentsOf: file) : nil
            guard isOn || ClaudeNews.mentions(was, script: script.path) else { return true }
            guard let now = ClaudeNews.settings(was, script: script.path, isOn: isOn) else { return false }
            let mode = try? files.attributesOfItem(atPath: file.path)[.posixPermissions]
            if !isThere { try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true) }
            try now.write(to: file, options: .atomic)
            if let mode { try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
            return true
        } catch { return false }
    }

    /// Whether something of this session is waiting for a message now.
    func isWaiting(_ session: String) -> Bool {
        guard let file = file(session, "waiting"), let text = try? String(contentsOf: file, encoding: .utf8),
              let process = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), process > 1 else { return false }
        return kill(process, 0) == 0
    }

    /// Leaves it there and waits for it to be picked up. One that isn't is taken back, or the session would get it whenever it next stops, by when it may no longer be so.
    func send(_ text: String, to session: String, within seconds: Double = 15) async -> Bool {
        guard isWaiting(session), let message = file(session, "message") else { return false }
        let files = FileManager.default
        guard (try? Data(text.utf8).write(to: message, options: .atomic)) != nil else { return false }
        let end = Date.now + seconds
        while Date.now < end {
            try? await Task.sleep(for: .milliseconds(250))
            if !files.fileExists(atPath: message.path) { return true }
        }
        // It may be picked up this very moment.
        return (try? files.removeItem(at: message)) == nil
    }

    private func file(_ session: String, _ kind: String) -> URL? {
        guard !session.isEmpty, session.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return box.appending(path: "\(session).\(kind)")
    }
}

/// How much of your Claude plan is used, by asking Claude Code for its /usage. That's a report
/// rather than a question to Claude, so it uses none of it, and Hop doesn't see the sign-in.
actor ClaudeUsage {
    static let shared = ClaudeUsage()
    private var last: (usage: ClaudeNews.Usage?, at: Date)?
    /// The copy of Claude Code that could say: the report is newer than some, and there can be more than one.
    private var knows: URL?

    func read() async -> ClaudeNews.Usage? {
        if let last, Date.now.timeIntervalSince(last.at) < 60 { return last.usage }
        let all = ClaudeCLI.all(override: UserDefaults.standard.string(forKey: "claudePath"))
        var usage: ClaudeNews.Usage?
        for claude in all.filter({ $0 == knows }) + all.filter({ $0 != knows }) {
            let answer = await Shell.output(claude.path, ClaudeCLI.usageArguments, only: ClaudeCLI.environment(), in: FileManager.default.temporaryDirectory, timeout: 40)
            usage = ClaudeNews.Usage(output: answer.text)
            if usage != nil { knows = claude; break }
        }
        last = (usage, .now)
        return usage
    }
}
