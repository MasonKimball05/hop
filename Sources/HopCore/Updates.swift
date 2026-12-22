import Foundation

/// New versions of Hop, from its GitHub releases. Each release carries Hop-<version>.zip,
/// signed with a Developer ID and notarized; the app checks the latest one and offers it.
public enum Updates {
    /// The latest published release (drafts and pre-releases aren't "latest").
    public static let latestURL = URL(string: "https://api.github.com/repos/MasonKimball05/hop/releases/latest")!

    public struct Release: Equatable, Sendable {
        public let version: String
        /// What's new, as written in the release (Markdown), without the download
        /// instructions every release starts with.
        public let notes: String
        public let zipURL: URL
        public let pageURL: URL
    }

    /// The release GitHub's API describes, or nil when it has no Hop zip to install.
    public static func parse(_ data: Data) -> Release? {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String
            let html_url: URL
            let body: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.draft != true, payload.prerelease != true else { return nil }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        guard let zip = payload.assets.first(where: { $0.name.hasPrefix("Hop") && $0.name.hasSuffix(".zip") }) else { return nil }
        return Release(version: version, notes: notes(from: payload.body ?? ""), zipURL: zip.browser_download_url, pageURL: payload.html_url)
    }

    /// The release text from its first heading on: what comes before is how to install
    /// it by hand, which someone updating doesn't need.
    static func notes(from body: String) -> String {
        let text = body.replacingOccurrences(of: "\r\n", with: "\n")
        let start = text.range(of: "\n#").map { text.index(after: $0.lowerBound) } ?? (text.hasPrefix("#") ? text.startIndex : nil)
        return String(start.map { text[$0...] } ?? Substring(text)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the release workflow puts over the short list from CHANGELOG.md.
    static let glanceHeading = "At a Glance"

    /// The release's changes as plain lines for the update window: the bullets of
    /// GitHub's generated notes without "by @someone in <link>", Markdown links and
    /// bold reduced to their text, and the headings, "New Contributors" and
    /// "Full Changelog" left out. With Hop's own short list in them, only that.
    public static func changes(from notes: String) -> [String] {
        var out: [String] = []
        var skipping = false
        let glance = notes.components(separatedBy: "## \(glanceHeading)\n").dropFirst().first?.components(separatedBy: "\n#").first
        for raw in (glance ?? notes).split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                skipping = line.localizedCaseInsensitiveContains("New Contributors")
                continue
            }
            if skipping || line.isEmpty || line.contains("Full Changelog") { continue }
            for bullet in ["* ", "- ", "+ "] where line.hasPrefix(bullet) { line.removeFirst(bullet.count) }
            line = line.replacingOccurrences(of: #"\s+by @[\w-]+ in https?://\S+$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+in https?://\S+$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { out.append(line) }
        }
        return out
    }

    /// Whether `version` is later than `current`, comparing the numbers in order
    /// ("0.10.0" is later than "0.9.2"; "1.0" is the same as "1.0.0"). Anything after a
    /// hyphen ("0.7.0-dev") is left out.
    public static func isNewer(_ version: String, than current: String) -> Bool {
        func numbers(_ text: String) -> [Int] {
            let core = text.split(separator: "-", maxSplits: 1).first.map(String.init) ?? text
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = numbers(version), b = numbers(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0, y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }
}
