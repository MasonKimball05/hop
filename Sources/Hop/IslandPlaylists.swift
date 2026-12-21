import HopCore
import SwiftUI

/// Playlists and recent songs, and what you were watching, to start without going to the app they're in.
struct IslandPlaylists: View {
    let model: IslandModel
    let player: MediaController
    @State private var picks: MusicPicks
    /// Kept between openings.
    @AppStorage("island.playlistsTab") private var showsRecent = false
    @AppStorage("island.playlistsVideos") private var wantsVideos = false
    @State private var videos: VideoPicks
    /// A Media Player that can say what it has.
    private let hasVideos: Bool
    @Environment(\.theme) private var theme

    init(model: IslandModel, player: MediaController, picks: MusicPicks = MusicPicks(), videos: VideoPicks = VideoPicks(), hasVideos: Bool? = nil) {
        self.model = model
        self.player = player
        _picks = State(initialValue: picks)
        _videos = State(initialValue: videos)
        self.hasVideos = hasVideos ?? MediaPlayerControl.isOffered
    }

    private var showsVideos: Bool { wantsVideos && hasVideos }

    var body: some View {
        VStack(spacing: Island.cardGap) {
            HStack(spacing: 8) {
                tab("Playlists", isShown: !showsVideos && !showsRecent) { (showsRecent, wantsVideos) = (false, false) }
                tab("Recent", isShown: !showsVideos && showsRecent) { (showsRecent, wantsVideos) = (true, false) }
                if hasVideos { tab("Media Player", isShown: showsVideos) { wantsVideos = true } }
            }
            if showsVideos { videoPicks } else { musicPicks }
        }
        .frame(height: Island.playlistsHeight, alignment: .top)
        .task(id: showsVideos) { if showsVideos { await videos.load() } else { await picks.load() } }
    }

    @ViewBuilder private var videoPicks: some View {
        switch videos.state {
        case .loading: empty { ProgressView().controlSize(.small) }
        case .closed:
            empty {
                note("Media Player isn\u{2019}t open", "What you were watching shows here once it is.")
                IslandButton(title: "Open Media Player") { Task { await videos.openApp() } }.fixedSize()
            }
        case .blocked: blocked("Media Player", MediaPlayerControl.bundleID)
        case .ready:
            let found = videos.picks
            if found.recent.isEmpty, found.playlists.isEmpty {
                empty { note("Nothing here yet", "What you play and the playlists you save in Media Player show here.") }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        if !found.recent.isEmpty { heading("Recent") }
                        ForEach(found.recent) { MusicPickRow(pick: $0, isSong: true, play: watch) }
                        if !found.playlists.isEmpty { heading("Playlists \u{00B7} playing one replaces what\u{2019}s queued there") }
                        ForEach(found.playlists) { MusicPickRow(pick: $0, isSong: false, play: watch) }
                    }
                }
            }
        }
    }

    private func heading(_ name: String) -> some View {
        Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12).frame(height: Island.sessionHeading)
            .accessibilityAddTraits(.isHeader)
    }

    /// It comes forward, so the island gets out of its way.
    private func watch(_ pick: MusicPick, _ shuffled: Bool?) {
        model.close()
        videos.play(pick, shuffled: shuffled)
    }

    private func blocked(_ name: String, _ id: String) -> some View {
        empty {
            note("Hop can\u{2019}t see what\u{2019}s in \(name)", "macOS asks before one app can control another.")
            IslandButton(title: "Let Hop Control \(name)\u{2026}") {
                model.close()
                player.allow(.init(id: id, name: name))
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var musicPicks: some View {
        switch picks.state {
        case .loading: empty { ProgressView().controlSize(.small) }
        case .closed:
            empty {
                note("\(picks.app.name) isn\u{2019}t open", "Its playlists show here once it is.")
                IslandButton(title: "Open \(picks.app.name)") { Task { await picks.openApp() } }.fixedSize()
            }
        case .blocked: blocked(picks.app.name, picks.app.bundleID)
        case .ready:
            let shown = showsRecent ? picks.recent : picks.playlists
            if shown.isEmpty {
                empty {
                    if showsRecent {
                        note("No recent songs", picks.app == .spotify ? "Songs show here as you play them in Spotify." : "Songs in your library show here once you\u{2019}ve played them.")
                    } else {
                        note("No playlists", picks.app == .spotify ? "Add some by their link in Settings, under Island." : "The ones you have in Music show here.")
                    }
                }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) { ForEach(shown) { MusicPickRow(pick: $0, isSong: showsRecent, play: play) } }
                }
                .id(showsRecent)
            }
        }
    }

    private func play(_ pick: MusicPick, _ shuffled: Bool?) {
        picks.play(pick, shuffled: shuffled)
        model.go(.music)
    }

    private func tab(_ name: String, isShown: Bool, _ show: @escaping () -> Void) -> some View {
        Button(action: show) {
            Text(name).font(.system(size: 12.5, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(isShown ? AnyShapeStyle(theme.accent.opacity(0.3)) : AnyShapeStyle(.white.opacity(0.1)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func empty(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 10) { content() }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func note(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

/// Click it to play it in order; a playlist has a button to shuffle it too.
private struct MusicPickRow: View {
    let pick: MusicPick
    let isSong: Bool
    let play: (MusicPick, Bool?) -> Void
    @State private var isPointed = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Button { play(pick, isSong ? nil : false) } label: {
                HStack(spacing: 11) {
                    Image(systemName: isPointed ? "play.fill" : isSong ? (pick.isVideo == true ? "film" : "music.note") : "music.note.list")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(theme.accent).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pick.title).fontWeight(.semibold).lineLimit(1)
                        if let detail = pick.detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Play")
            .accessibilityHint("Plays it")
            if !isSong {
                Button { play(pick, true) } label: {
                    Image(systemName: "shuffle").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        .frame(width: 36).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Shuffle")
                .accessibilityLabel("Shuffle \(pick.title)")
            }
        }
        .padding(.leading, 12).padding(.trailing, isSong ? 12 : 4)
        .frame(height: Island.sessionHeight)
        .background(.white.opacity(isPointed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { isPointed = $0 }
    }
}
