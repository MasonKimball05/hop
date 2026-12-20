import AppKit
import HopCore

/// The files in the island's shelf, remembered between launches. They're kept as bookmarks,
/// so one that's moved or renamed is still found.
@MainActor @Observable
final class ShelfStore {
    private struct Entry {
        /// Nil for one macOS wouldn't make a bookmark of, which lasts until Hop quits.
        var mark: Data?
        /// Nil while the disk it's on isn't connected.
        var file: URL?
    }

    private var entries: [Entry] = []
    var files: [URL] { entries.compactMap(\.file) }
    @ObservationIgnored var changed: () -> Void = {}
    /// Nil keeps nothing, for checks.
    @ObservationIgnored private let folder: URL?
    private static let name = "shelf.json"

    init(folder: URL?) {
        self.folder = folder
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: Self.name)),
              let marks = try? JSONDecoder().decode([Data].self, from: data) else { return }
        entries = marks.map { Entry(mark: $0) }
        look()
    }

    func add(_ new: [URL]) {
        let before = entries
        let files = Shelf.adding(new, to: files)
        entries = files.map { file in before.first { $0.file == file } ?? Entry(mark: try? file.bookmarkData(), file: file) }
            + before.filter { $0.file == nil }
        save()
    }

    func remove(_ file: URL) {
        entries.removeAll { $0.file == file }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    /// Follows files that have moved, and drops those that are gone, but not those on a
    /// disk that isn't connected.
    func look() {
        let before = files, count = entries.count
        entries = entries.compactMap { entry in
            guard let mark = entry.mark else { return entry }
            if let file = Self.find(mark) { return Entry(mark: mark, file: file) }
            return Self.isAway(mark) ? Entry(mark: mark) : nil
        }
        if entries.count != count { save() } else if files != before { changed() }
    }

    /// Without connecting a disk or asking anything.
    private static func find(_ mark: Data) -> URL? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: mark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private static func isAway(_ mark: Data) -> Bool {
        guard let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: mark)?.path else { return false }
        return Shelf.disk(of: path).map { !FileManager.default.fileExists(atPath: $0) } ?? false
    }

    private func save() {
        if let folder {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(entries.compactMap(\.mark)).write(to: folder.appending(path: Self.name), options: .atomic)
            } catch { HopLog.shared.error("Couldn't save the shelf: \(error.localizedDescription)") }
        }
        changed()
    }
}
