import AppKit
import UniformTypeIdentifiers

/// Media Player, my video player: plays a file from Hop right away, where it was left off.
@MainActor
enum MediaPlayerApp {
    static var url: URL? {
        UserDefaults.standard.bool(forKey: "integrationsHidden") ? nil
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.masonkimball.MediaPlayer")
    }

    /// Formats macOS doesn't all know are video, which it plays too.
    private static let others: Set<String> = ["mkv", "webm", "avi", "flv", "wmv", "vob", "ogv", "rm", "rmvb", "asf", "m2ts", "mts", "flac", "ogg", "opus", "wma"]

    /// By its name. Not .ts: here that's far more often TypeScript than video.
    static func canPlay(_ file: URL) -> Bool {
        let ending = file.pathExtension.lowercased()
        guard !ending.isEmpty, ending != "ts" else { return false }
        if others.contains(ending) { return true }
        guard let type = UTType(filenameExtension: ending) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audio)
    }

    /// Whether there's a player here for it.
    static func offers(_ file: URL) -> Bool { canPlay(file) && url != nil }

    /// In Media Player, or whatever opens it without that.
    static func play(_ file: URL) { play([file]) }

    static func play(_ files: [URL]) {
        guard let url else { files.first.map { _ = NSWorkspace.shared.open($0) }; return }
        NSWorkspace.shared.open(files, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}
