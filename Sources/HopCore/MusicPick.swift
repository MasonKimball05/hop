import Foundation

/// Something to start playing: a playlist or a song.
public struct MusicPick: Equatable, Identifiable, Codable, Sendable {
    /// Music's number for it, or Spotify's address ("spotify:playlist:…").
    public let id: String
    public var title: String
    public var detail: String?
    /// Only for what's in Media Player.
    public var isVideo: Bool?

    public init(id: String, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    /// A file Media Player played lately, by its codes: with where it stopped, when it isn't done.
    public init?(recent info: [String: String]) {
        guard let id = info["ID  "], !id.isEmpty, let title = info["Ettl"], !title.isEmpty else { return nil }
        func seconds(_ code: String) -> Double? { info[code].flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        let length = seconds("Edur").map(Media.clock)
        let detail = seconds("Epos").map { at in "Stopped at \(Media.clock(at))" + (length.map { " of \($0)" } ?? "") } ?? length
        self.init(id: id, title: title, detail: detail)
        isVideo = info["Ekin"] != "audio"
    }

    /// A playlist saved in Media Player.
    public init?(playlist info: [String: String]) {
        guard let id = info["ID  "], !id.isEmpty, let title = info["Ettl"], !title.isEmpty else { return nil }
        self.init(id: id, title: title, detail: info["Ecnt"].flatMap(Int.init).map { $0 == 1 ? "1 item" : "\($0) items" })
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
