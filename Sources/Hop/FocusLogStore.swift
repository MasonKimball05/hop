import Foundation
import HopCore

/// Keeps finished focus sessions in a file on this Mac, for the launcher's Focus Time.
@MainActor
struct FocusLogStore {
    let file: URL

    /// Hop and Hop Dev share a folder, so each keeps its own file.
    static var defaultFile: URL { ConfigFile.folder.appending(path: Build.isDev ? "focus-log-dev.json" : "focus-log.json") }

    func load() -> FocusLog {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(FocusLog.self, from: $0) } ?? FocusLog()
    }

    func change(_ edit: (inout FocusLog) -> Void) {
        do {
            // One that's there but can't be read is left alone, not written over.
            var log = FocusLog()
            if FileManager.default.fileExists(atPath: file.path) {
                log = try JSONDecoder().decode(FocusLog.self, from: Data(contentsOf: file))
            }
            edit(&log)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: file, options: .atomic)
        } catch {
            HopLog.shared.error("Couldn\u{2019}t save focus time: \(error.localizedDescription)")
        }
    }
}
