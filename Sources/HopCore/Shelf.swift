import Foundation

/// Files kept in the island for a while, to drag out again. Only where they are: the files
/// themselves stay put.
public enum Shelf {
    public static let most = 40

    /// `files` with `new` first; one that's there already moves to the front.
    public static func adding(_ new: [URL], to files: [URL]) -> [URL] {
        var seen: Set<String> = []
        return Array((new + files).filter { seen.insert($0.standardizedFileURL.path).inserted }.prefix(most))
    }

    /// What can be done with what's dragged onto the island.
    public enum Drop: String, CaseIterable, Sendable { case keep, convert, ask, send }

    /// A single file can be converted or asked about, if it's a kind that can; a folder or
    /// several files can only be kept, or the files sent to your mini PC.
    public static func drops(count: Int, canConvert: Bool, canAsk: Bool, canSend: Bool = false) -> [Drop] {
        guard count > 0 else { return [] }
        return [.keep] + (count == 1 && canConvert ? [.convert] : []) + (count == 1 && canAsk ? [.ask] : []) + (canSend ? [.send] : [])
    }

    /// Which of `count` side by side `x` is on, in a shape `width` wide.
    public static func place(at x: Double, width: Double, count: Int) -> Int? {
        guard count > 0, width > 0, x >= 0, x <= width else { return nil }
        return min(Int(x / width * Double(count)), count - 1)
    }

    /// "Trip.mov", "3 files"
    public static func name(_ files: [URL]) -> String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) files" }

    /// The disk a path is on, if it isn't the Mac's own: "/Volumes/Backup".
    public static func disk(of path: String) -> String? {
        let parts = path.split(separator: "/", maxSplits: 2)
        return parts.count > 1 && parts[0] == "Volumes" ? "/Volumes/" + parts[1] : nil
    }
}
