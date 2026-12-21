import AppKit
import HopCore

/// The app Hop looks in for playlists and recent songs, as chosen in Settings.
enum MusicApp: String, CaseIterable, Identifiable {
    case music, spotify

    static let key = "island.musicApp"
    var id: String { rawValue }
    var name: String { self == .music ? "Music" : "Spotify" }
    var bundleID: String { self == .music ? PlayerEvents.musicID : PlayerEvents.spotifyID }
    var source: Media.Source { self == .music ? .music : .spotify }
    @MainActor var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    @MainActor static var chosen: MusicApp {
        let saved = UserDefaults.standard.string(forKey: key).flatMap(MusicApp.init(rawValue:)) ?? .music
        return saved.isInstalled ? saved : .music
    }
}

/// Playlists and recent songs, to start from the island.
///
/// Music says what it has. Spotify tells other apps neither, so there it's the songs Hop has
/// seen it play, and playlists added by their link in Settings.
@MainActor @Observable
final class MusicPicks {
    enum State { case loading, closed, blocked, ready }

    let app = MusicApp.chosen
    private(set) var state = State.loading
    private(set) var playlists: [MusicPick] = []
    private(set) var recent: [MusicPick] = []

    nonisolated static let mostRecent = 20

    func load() async {
        guard app == .music else {
            playlists = Self.saved(Self.spotifyPlaylistsKey)
            recent = Self.saved(Self.spotifyRecentKey)
            state = .ready
            return
        }
        switch await Task.detached(operation: { PlayerEvents.access(PlayerEvents.musicID) }).value {
        case .notRunning: state = .closed
        case .denied, .notAsked: state = .blocked
        case .allowed:
            let found = await Task.detached { (PlayerEvents.playlists(), PlayerEvents.recentSongs(most: Self.mostRecent)) }.value
            guard !Task.isCancelled else { return }
            (playlists, recent) = found
            state = .ready
        }
    }

    /// Opens the app without bringing it forward, and looks again once it answers.
    func openApp() async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return }
        state = .loading
        state = await Self.open(url) { [weak self] in await self?.load(); return self?.state ?? .closed }
    }

    /// `look` says how it is now, once a second until it's open.
    static func open(_ url: URL, _ look: () async -> State) async -> State {
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: quietly)
        for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { break }
            let now = await look()
            if now != .closed { return now }
        }
        return .closed
    }

    /// `shuffled` is nil for a song, which leaves the app's own setting alone.
    func play(_ pick: MusicPick, shuffled: Bool? = nil) {
        let app = app
        Task {
            do {
                if app == .music {
                    try await Task.detached { try PlayerEvents.playMusic(pick, shuffled: shuffled) }.value
                } else {
                    try await Self.playSpotify(pick, shuffled: shuffled)
                }
            } catch PlayerEvents.Failure.notAllowed {
                MediaController.explainPermission(app.name)
            } catch {
                HopLog.shared.error("\(app.name) wouldn't play a \(shuffled == nil ? "song" : "playlist")")
                Toast.show("\(app.name) couldn\u{2019}t play \u{201C}\(pick.title.prefix(50))\u{201D}", symbol: "exclamationmark.circle")
            }
        }
    }

    // MARK: Spotify

    static let spotifyPlaylistsKey = "island.spotifyPlaylists", spotifyRecentKey = "island.spotifyRecent"

    static func saved(_ key: String, _ defaults: UserDefaults = .standard) -> [MusicPick] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([MusicPick].self, from: $0) } ?? []
    }

    static func save(_ picks: [MusicPick], _ key: String, _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(picks), forKey: key)
    }

    /// A song Spotify said it's playing.
    static func heard(_ media: Media, _ defaults: UserDefaults = .standard) {
        guard media.isPlaying, media.id == .spotify, let id = MusicPick.spotify(media.track) else { return }
        let before = saved(spotifyRecentKey, defaults)
        guard before.first?.id != id else { return }
        save(MusicPick.adding(.init(id: id, title: media.title, detail: media.artist), to: before, most: mostRecent), spotifyRecentKey, defaults)
    }

    /// In the words Spotify offers scripts. The address has been checked to be only that.
    private static func playSpotify(_ pick: MusicPick, shuffled: Bool?) async throws {
        guard let address = MusicPick.spotify(pick.id) else { throw PlayerEvents.Failure.failed }
        var lines = ["with timeout of 60 seconds", "tell application id \"\(PlayerEvents.spotifyID)\""]
        if let shuffled { lines.append("set shuffling to \(shuffled)") }
        lines += ["play track \"\(address)\"", "end tell", "end timeout"]
        do { _ = try await Shell.run("/usr/bin/osascript", lines.flatMap { ["-e", $0] }) } catch let failure as Shell.Failure {
            throw failure.output.contains("-1743") ? PlayerEvents.Failure.notAllowed : .failed
        }
    }
}
