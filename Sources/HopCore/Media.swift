import Foundation

/// A song or video that's playing (or paused) in another app.
public struct Media: Equatable, Sendable, Identifiable {
    public enum Source: Hashable, Sendable {
        case music, spotify, mediaPlayer
        /// One of Eclipse's tabs, by its id.
        case eclipse(tab: String)
    }

    public enum Control: String, Sendable { case toggle, next, previous, seek }

    public var id: Source
    public var title: String
    public var artist: String?
    public var album: String?
    public var isPlaying: Bool
    /// Seconds; nil for a live stream.
    public var duration: Double?
    /// Where it was at `asOf`; nil when that isn't known.
    public var position: Double?
    public var asOf: Date
    /// How fast it's playing: 2 at double speed.
    public var speed = 1.0
    public var cover: URL?
    /// Names this one song, so its cover is fetched once.
    public var track: String
    public var can: Set<Control>
    public var isVideo = false

    public init(id: Source, title: String, artist: String? = nil, album: String? = nil, isPlaying: Bool, duration: Double? = nil, position: Double? = nil,
                asOf: Date = .now, cover: URL? = nil, track: String, can: Set<Control> = [.toggle, .next, .previous, .seek]) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.duration = duration
        self.position = position
        self.asOf = asOf
        self.cover = cover
        self.track = track
        self.can = can
    }

    public func position(at date: Date) -> Double? {
        guard let position else { return nil }
        let now = max(0, position + (isPlaying ? date.timeIntervalSince(asOf) * speed : 0))
        return duration.map { min(now, $0) } ?? now
    }

    private static func text(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }

    /// What Music tells every app as it plays, pauses or changes song. Nil once it's stopped.
    /// It doesn't say where in the song it is.
    public init?(music info: [AnyHashable: Any], now: Date = .now) {
        guard let state = info["Player State"] as? String, state == "Playing" || state == "Paused", let name = Self.text(info["Name"]) else { return nil }
        let length = (info["Total Time"] as? NSNumber).map { $0.doubleValue / 1000 }
        // A signed number here, and the same one in hex in its scripting.
        let track = (info["PersistentID"] as? NSNumber).map { String(format: "%016llX", $0.int64Value) } ?? name
        self.init(id: .music, title: name, artist: Self.text(info["Artist"]), album: Self.text(info["Album"]), isPlaying: state == "Playing",
                  duration: length.flatMap { $0 > 0 ? $0 : nil }, asOf: now, track: track)
    }

    /// What Spotify tells every app.
    public init?(spotify info: [AnyHashable: Any], now: Date = .now) {
        guard let state = info["Player State"] as? String, state == "Playing" || state == "Paused", let name = Self.text(info["Name"]) else { return nil }
        self.init(id: .spotify, title: name, artist: Self.text(info["Artist"]), album: Self.text(info["Album"]), isPlaying: state == "Playing",
                  duration: (info["Duration"] as? NSNumber).map { $0.doubleValue / 1000 }, position: (info["Playback Position"] as? NSNumber)?.doubleValue,
                  asOf: now, track: Self.text(info["Track ID"]) ?? name)
    }

    /// One of the tabs in Eclipse's answer to "now playing", by its four-letter codes.
    public init?(eclipse info: [String: String], now: Date = .now) {
        func said(_ code: String) -> String? { Self.text(info[code]) }
        guard let tab = said("ID  "), let title = said("Ettl") else { return nil }
        func seconds(_ code: String) -> Double? { said(code).flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
        // The address is the page's say: only one it's safe to fetch.
        let cover = said("Eimg").flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        self.init(id: .eclipse(tab: tab), title: title, artist: said("Eart"), album: said("Ealb"), isPlaying: said("Esta") == "playing",
                  duration: seconds("Edur"), position: seconds("Epos"), asOf: now, cover: cover, track: cover?.absoluteString ?? tab + title,
                  can: Set((said("Ecan") ?? "").split(separator: " ").compactMap { Control(rawValue: String($0)) }))
        if let speed = seconds("Erat"), speed > 0 { self.speed = speed }
    }

    /// Media Player's answer to "now playing", by the same codes. Its `track` is what it calls
    /// the file, to be sent back with a command; the file itself it keeps to itself.
    public init?(mediaPlayer info: [String: String], now: Date = .now) {
        var info = info
        info["Eimg"] = nil
        guard let media = Media(eclipse: info, now: now), let item = Self.text(info["ID  "]) else { return nil }
        self = media
        id = .mediaPlayer
        track = item
        isVideo = info["Ekin"] != "audio"
    }

    /// Whether nothing happened between these two but time passing.
    public func isSame(as later: Media) -> Bool {
        var moved = self
        moved.position = later.position
        moved.asOf = later.asOf
        guard moved == later, (position == nil) == (later.position == nil) else { return false }
        return abs((position(at: later.asOf) ?? 0) - (later.position ?? 0)) < 2
    }

    /// The one to show: the one you picked, while it's there; else one that's playing. The
    /// list has the latest to start first.
    public static func shown(_ all: [Media], chosen: Source?) -> Media? {
        all.first { $0.id == chosen } ?? all.first(where: \.isPlaying) ?? all.first
    }

    /// `all` with what one player says now in place of what it said before. One that starts
    /// playing goes first; the rest keep their places.
    public static func updated(_ all: [Media], with new: [Media], from isTheirs: (Source) -> Bool) -> [Media] {
        let started = new.filter { item in item.isPlaying && all.first { $0.id == item.id }?.isPlaying != true }
        var rest = all.compactMap { old in isTheirs(old.id) ? new.first { $0.id == old.id } : old }
        rest += new.filter { item in !rest.contains { $0.id == item.id } }
        return started + rest.filter { item in !started.contains { $0.id == item.id } }
    }

    /// "3:07", "1:02:45"
    public static func clock(_ seconds: Double) -> String {
        let all = Int(max(0, seconds)), hours = all / 3600
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
    }
}

/// How a player goes through its songs, and whether the one it's on is a favorite. Nil for
/// what it doesn't say.
public struct PlayModes: Equatable, Sendable {
    public enum Repeat: String, Sendable { case off, all, one }
    public enum Change: Equatable, Sendable { case shuffle(Bool), repeats(Repeat), favorite(Bool) }

    public var shuffles: Bool?
    public var repeats: Repeat?
    public var isFavorite: Bool?
    /// The song `isFavorite` is about.
    public var track: String?

    public init(shuffles: Bool? = nil, repeats: Repeat? = nil, isFavorite: Bool? = nil, track: String? = nil) {
        self.shuffles = shuffles
        self.repeats = repeats
        self.isFavorite = isFavorite
        self.track = track
    }

    /// As Media Player says with what it's playing.
    public init(mediaPlayer info: [String: String]) {
        self.init(shuffles: info["Eshf"].map { $0 == "on" }, repeats: info["Erpt"].flatMap(Repeat.init(rawValue:)))
    }

    /// What its button does next. Spotify only lets other apps turn repeat on or off.
    public static func next(after now: Repeat, in source: Media.Source) -> Repeat {
        switch now {
        case .off: .all
        case .all: source == .spotify ? .off : .one
        case .one: .off
        }
    }

    public mutating func apply(_ change: Change) {
        switch change {
        case .shuffle(let isOn): shuffles = isOn
        case .repeats(let mode): repeats = mode
        case .favorite(let isOne): isFavorite = isOne
        }
    }
}

/// Since when each thing has been paused, so one that's left that way goes after a while,
/// and doesn't come back each time its player is asked again.
public struct PausedMedia: Sendable {
    public static let longest = 600.0
    private var since: [Media.Source: Date] = [:]

    public init() {}

    /// What one player says now, without what was paused too long ago.
    public mutating func keeping(_ new: [Media], from isTheirs: (Media.Source) -> Bool, now: Date) -> [Media] {
        since = since.filter { id, _ in !isTheirs(id) || new.contains { $0.id == id && !$0.isPlaying } }
        for item in new where !item.isPlaying && since[item.id] == nil { since[item.id] = now }
        return new.filter { !isOver($0, now: now) }
    }

    public func isOver(_ item: Media, now: Date) -> Bool {
        !item.isPlaying && since[item.id].map { now.timeIntervalSince($0) >= Self.longest } ?? false
    }

    /// When the next of `all` is to go.
    public func next(_ all: [Media]) -> Date? {
        all.filter { !$0.isPlaying }.compactMap { since[$0.id] }.min()?.addingTimeInterval(Self.longest)
    }

    /// You've come to look: what was paused can show again.
    public mutating func startOver() { since = [:] }
}
