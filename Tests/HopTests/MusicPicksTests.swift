import AppKit
import Testing
@testable import Hop
@testable import HopCore

@MainActor @Suite struct MusicPicksTests {
    private let id = "37i9dQZF1DXcBWIGoYBM5M"

    @Test func spotifyLinksAndNothingElse() {
        #expect(MusicPick.spotify("https://open.spotify.com/playlist/\(id)?si=abc") == "spotify:playlist:\(id)")
        #expect(MusicPick.spotify(" https://open.spotify.com/intl-de/album/\(id)\n") == "spotify:album:\(id)")
        #expect(MusicPick.spotify("spotify:track:\(id)") == "spotify:track:\(id)")
        for bad in ["", id, "https://example.com/playlist/\(id)", "https://open.spotify.com/user/\(id)", "spotify:playlist:short",
                    "spotify:playlist:\" & quit & \"0000000000", "spotify:ad:\(id)"] {
            #expect(MusicPick.spotify(bad) == nil, "\(bad)")
        }
    }

    @Test func theLatestPlayedFirst() {
        let day = { Date(timeIntervalSince1970: $0 * 86400) }
        #expect(MusicPick.latest([day(1), nil, day(9), day(4)], most: 2) == [2, 3])
        #expect(MusicPick.latest([nil, nil], most: 5).isEmpty)
    }

    @Test func songsSpotifyPlaysAreRemembered() throws {
        let name = "music-picks-test", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func song(_ letter: Character, playing: Bool = true, from: Media.Source = .spotify) -> Media {
            Media(id: from, title: "\(letter)", artist: "X", album: nil, isPlaying: playing, duration: nil, position: nil, track: "spotify:track:" + String(repeating: letter, count: 22))
        }
        for media in [song("a"), song("b"), song("b"), song("a"), song("c", playing: false), song("d", from: .music)] { MusicPicks.heard(media, defaults) }
        #expect(MusicPicks.saved(MusicPicks.spotifyRecentKey, defaults).map(\.title) == ["a", "b"])
        for letter in "efghijklmnopqrstuvwxyz" { MusicPicks.heard(song(letter), defaults) }
        #expect(MusicPicks.saved(MusicPicks.spotifyRecentKey, defaults).count == MusicPicks.mostRecent)
    }
}
