import Foundation

/// Something to start playing: a playlist or a song.
public struct MusicPick: Equatable, Identifiable, Codable, Sendable {
    /// Music's number for it, or Spotify's address ("spotify:playlist:…").
    public let id: String
    public var title: String
    public var detail: String?

    public init(id: String, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    /// Spotify's address for a playlist, album or song, from a link someone shared or the
    /// address itself. Nil for anything else, as it goes into a script.
    public static func spotify(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String]
        if text.hasPrefix("spotify:") {
            parts = text.split(separator: ":").dropFirst().map(String.init)
        } else if let url = URL(string: text), url.scheme == "https", url.host() == "open.spotify.com" {
            parts = url.pathComponents.filter { $0 != "/" && !$0.hasPrefix("intl-") }
        } else { return nil }
        guard parts.count == 2, ["playlist", "album", "track"].contains(parts[0]), parts[1].count == 22,
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return "spotify:\(parts[0]):\(parts[1])"
    }

    /// Where the latest played are, newest first, from when each was last played.
    public static func latest(_ played: [Date?], most: Int) -> [Int] {
        played.indices.filter { played[$0] != nil }.sorted { played[$0]! > played[$1]! }.prefix(most).map { $0 }
    }

    /// `picks` with `new` first, and once.
    public static func adding(_ new: MusicPick, to picks: [MusicPick], most: Int) -> [MusicPick] {
        Array(([new] + picks.filter { $0.id != new.id }).prefix(most))
    }
}
