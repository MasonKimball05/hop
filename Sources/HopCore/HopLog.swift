import Foundation

/// Hop's own log, for bug reports: `~/Library/Logs/Hop/Hop.log` (Hop Dev writes
/// `Hop Dev.log`). It records what happened and what went wrong, never what you were
/// working on: no questions to Claude, clipboard or selected text, page addresses or
/// titles, or what extensions printed. Your home folder is written as `~`.
///
/// Kept small: past `limit` bytes it starts over, keeping the previous one as `.1`.
public final class HopLog: @unchecked Sendable {
    public static let shared = HopLog(folder: defaultFolder, name: defaultName)

    /// `~/Library/Logs/Hop` for the app; a temporary folder for anything else (the
    /// tests), so they never write to the real log.
    public static var defaultFolder: URL {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return FileManager.default.temporaryDirectory.appending(path: "HopLogs")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Hop")
    }

    static var defaultName: String {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev") ? "Hop Dev" : "Hop"
    }

    public let file: URL
    private let limit: Int
    private let lock = NSLock()
    private let home = NSHomeDirectory()

    public init(folder: URL, name: String = "Hop", limit: Int = 512 * 1024) {
        file = folder.appending(path: name + ".log")
        self.limit = limit
    }

    public func info(_ message: String) { write("INFO", message) }
    public func error(_ message: String) { write("ERROR", message) }

    private func write(_ level: String, _ message: String) {
        let clean = message.replacingOccurrences(of: home, with: "~")
            .replacingOccurrences(of: "\n", with: " \u{21B5} ")
        let line = "\(Self.timestamp.string(from: Date())) \(level) \(clean)\n"
        lock.withLock {
            let manager = FileManager.default
            try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? manager.attributesOfItem(atPath: file.path))?[.size] as? Int, size > limit {
                let old = file.appendingPathExtension("1")
                try? manager.removeItem(at: old)
                try? manager.moveItem(at: file, to: old)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }

    /// The last `count` lines.
    public func tail(_ count: Int) -> [String] {
        lock.withLock {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return Array(text.split(separator: "\n").suffix(count).map(String.init))
        }
    }

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

/// macOS's crash reports (`~/Library/Logs/DiagnosticReports/*.ips`), to notice that Hop
/// quit unexpectedly last time. A Swift error that stops the app only ends up there.
public enum CrashReports {
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports")
    }

    public struct Report: Equatable, Sendable {
        public let file: URL
        public let version: String?
        public let date: Date
    }

    /// The newest report for the app with `bundleID` written after `since`. Each
    /// report's first line is a JSON header naming the app's bundle identifier; Hop and
    /// Hop Dev share a process name, so that's what tells them apart.
    public static func latest(for bundleID: String, since: Date, in folder: URL = folder) -> Report? {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        var best: Report?
        for file in files where file.pathExtension == "ips" && file.lastPathComponent.hasPrefix("Hop") {
            guard let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  date > since, date > (best?.date ?? .distantPast),
                  let header = header(of: file), header["bundleID"] as? String == bundleID else { continue }
            best = Report(file: file, version: header["app_version"] as? String, date: date)
        }
        return best
    }

    static func header(of file: URL) -> [String: Any]? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4096)) ?? Data()
        guard let line = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
    }
}

/// What a bug report starts with: a GitHub issue filled in with Hop's version and the
/// Mac's, and headings to answer. Nothing from the log goes in it; the person attaches
/// that themselves, after looking at it.
public enum ProblemReport {
    public static let issuesURL = "https://github.com/MasonKimball05/hop/issues/new"

    public static func body(hopVersion: String, build: String, macOS: String, chip: String, crashed: Bool) -> String {
        """
        **What happened?**


        **What did you expect to happen?**


        **Steps to make it happen again**
        1.

        ---
        Hop \(hopVersion) (\(build)) \u{00B7} macOS \(macOS) \u{00B7} \(chip)\(crashed ? "\nHop quit unexpectedly (a crash report is in ~/Library/Logs/DiagnosticReports)" : "")
        <!-- Hop's log (~/Library/Logs/Hop/Hop.log) can help. Look it over, then drag it here if you're happy to share it. -->
        """
    }

    public static func url(title: String = "", body: String) -> URL? {
        var components = URLComponents(string: issuesURL)
        components?.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body)]
        return components?.url
    }
}
