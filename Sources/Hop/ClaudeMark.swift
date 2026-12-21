import AppKit
import SwiftUI

/// Claude's own mark, for Claude Code in the island. It's read from the Claude app on this
/// Mac rather than kept in Hop; without the app, a terminal stands in for it.
@MainActor
enum ClaudeMark {
    nonisolated static let standIn = "apple.terminal"
    static let image: NSImage? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop").flatMap { read(from: $0) }

    /// The menu bar icon, without the space around it, to be drawn in any color.
    static func read(from app: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Resources/TrayIconTemplate@3x.png")),
              let icon = NSBitmapImageRep(data: data), icon.hasAlpha, let whole = icon.cgImage else { return nil }
        var box = CGRect.null
        for x in 0..<icon.pixelsWide {
            for y in 0..<icon.pixelsHigh where (icon.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        guard !box.isNull, let mark = whole.cropping(to: box) else { return nil }
        let image = NSImage(cgImage: mark, size: NSSize(width: 14 * box.width / box.height, height: 14))
        image.isTemplate = true
        return image
    }
}

/// A symbol in the island, `size` points like the text beside it.
struct IslandSymbol: View {
    let name: String
    let size: CGFloat
    var weight = Font.Weight.regular

    /// For those drawn with their own mark rather than one of Apple's symbols.
    static func mark(_ name: String) -> NSImage? {
        switch name {
        case ClaudeMark.standIn: ClaudeMark.image
        case GitHubMark.standIn: GitHubMark.image
        default: nil
        }
    }

    var body: some View {
        if let mark = Self.mark(name) {
            Image(nsImage: mark).renderingMode(.template).resizable().scaledToFit().frame(width: size * 1.15, height: size * 1.15)
        } else {
            Image(systemName: name).font(.system(size: size, weight: weight))
        }
    }
}
