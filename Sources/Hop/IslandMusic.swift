import HopCore
import SwiftUI

/// A song's cover, or a note where there's none.
struct IslandCover: View {
    let image: NSImage?
    let size: CGFloat
    var symbol = "music.note"
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.accent.opacity(0.17))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Previous, play or pause, and next.
struct IslandPlayerButtons: View {
    let player: MediaController
    let media: Media
    var isBig = false

    var body: some View {
        HStack(spacing: isBig ? 14 : 2) {
            button("Previous", "backward.fill", .previous)
            button(media.isPlaying ? "Pause" : "Play", media.isPlaying ? "pause.fill" : "play.fill", .toggle)
            button("Next", "forward.fill", .next)
        }
    }

    private func button(_ name: String, _ symbol: String, _ control: Media.Control) -> some View {
        let isMain = control == .toggle, can = media.can.contains(control)
        return Button { player.send(control, to: media) } label: {
            Image(systemName: symbol).font(.system(size: isBig ? (isMain ? 24 : 17) : (isMain ? 17 : 12)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: isBig ? 42 : 30, height: isBig ? 38 : 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!can)
        .opacity(can ? 1 : 0.3)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Shuffle, repeat or favorite: in the theme's colour while it's on.
private struct IslandModeButton: View {
    let name: String
    let symbol: String
    let isOn: Bool
    /// The side it's at the end of, to line up with what's above and below.
    let edge: Alignment
    let press: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: press) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 34, alignment: edge).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Home's card for what's playing.
struct IslandMusicCard: View {
    let player: MediaController
    let media: Media
    let open: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 11) {
            IslandCover(image: player.cover(media), size: 38, symbol: media.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(media.title).fontWeight(.semibold).lineLimit(1)
                HStack(spacing: 6) {
                    if let artist = media.artist { Text(artist).foregroundStyle(.secondary).lineLimit(1) }
                    if let blocked = player.blocked(media) {
                        Button("Show Cover\u{2026}") { player.allow(blocked) }
                            .buttonStyle(.plain).foregroundStyle(theme.accent).fixedSize()
                            .help("macOS asks whether Hop can control \(blocked.name)")
                    }
                }
                .font(.system(size: 11.5))
            }
            Spacer(minLength: 0)
            IslandPlayerButtons(player: player, media: media)
        }
        .padding(.horizontal, 12)
        .frame(height: Island.cardHeight)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show Music", open)
    }
}

struct IslandMusic: View {
    let model: IslandModel
    let player: MediaController
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            if let media = player.shown { playing(media) } else { nothing }
            HStack(spacing: 8) {
                // Each thing playing, when there's a choice.
                if player.all.count > 1 {
                    ForEach(player.all.prefix(3)) { media in
                        let isShown = media.id == player.shown?.id
                        Button { player.choose(media) } label: {
                            Label(media.title, systemImage: media.symbol).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32)
                                .background(isShown ? AnyShapeStyle(theme.accent.opacity(0.3)) : AnyShapeStyle(.white.opacity(0.1)), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .help("\(media.title), in \(media.id.name)")
                        .accessibilityAddTraits(isShown ? .isSelected : [])
                    }
                } else if let blocked = player.blocked.first {
                    IslandButton(title: "Let Hop Control \(blocked.name)\u{2026}") { model.close(); player.allow(blocked) }
                }
                IslandButton(title: "Playlists") { model.go(.playlists) }
                if let media = player.shown, player.all.count < 3 {
                    IslandButton(title: media.id.opening) { model.close(); player.show(media) }
                }
            }
            .frame(height: 32)
        }
        .frame(height: Island.musicHeight, alignment: .top)
        .task { await player.watch() }
    }

    private var nothing: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(theme.accent)
            Text("Nothing\u{2019}s playing").fontWeight(.semibold)
            Text("\((["Music", "Spotify"] + (EclipseControl.canControlMedia ? ["Eclipse"] : []) + (MediaPlayerControl.isOffered ? ["Media Player"] : [])).formatted(.list(type: .and))) show here")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
            IslandButton(title: "Open \(MusicApp.chosen.name)") { model.close(); MediaController.open(MusicApp.chosen.bundleID) }.fixedSize()
        }
        .frame(height: 178)
        .frame(maxWidth: .infinity)
    }

    private func playing(_ media: Media) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                IslandCover(image: player.cover(media), size: 96, symbol: media.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Text([media.artist, media.album].compactMap { $0 }.joined(separator: " \u{2014} "))
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if let isFavorite = player.modes(media).isFavorite {
                    IslandModeButton(name: isFavorite ? "Remove from Favorites" : "Favorite", symbol: isFavorite ? "star.fill" : "star", isOn: isFavorite, edge: .trailing) {
                        player.change(.favorite(!isFavorite), for: media)
                    }
                }
            }
            .frame(height: 96)
            IslandSeekBar(media: media) { player.send(.seek, to: media, seconds: $0) }.id(media.id)
            // Play is in the middle of the island, whether or not the two at the ends are there.
            ZStack {
                IslandPlayerButtons(player: player, media: media, isBig: true)
                HStack {
                    let modes = player.modes(media)
                    if let shuffles = modes.shuffles {
                        IslandModeButton(name: "Shuffle", symbol: "shuffle", isOn: shuffles, edge: .leading) { player.change(.shuffle(!shuffles), for: media) }
                    }
                    Spacer()
                    if let repeats = modes.repeats {
                        IslandModeButton(name: repeats == .one ? "Repeat One" : "Repeat", symbol: repeats == .one ? "repeat.1" : "repeat", isOn: repeats != .off, edge: .trailing) {
                            player.change(.repeats(PlayModes.next(after: repeats, in: media.id)), for: media)
                        }
                    }
                }
            }
            .frame(height: 38)
        }
    }
}

extension Media {
    var symbol: String { if case .eclipse = id { "globe" } else { isVideo ? "film" : "music.note" } }
}

extension Media.Source {
    /// The button that goes to it.
    var opening: String {
        switch self {
        case .music, .spotify: "Open \(name)"
        case .eclipse: "Go to Tab"
        case .mediaPlayer: "Open Player"
        }
    }
    var name: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        case .eclipse: "Eclipse"
        case .mediaPlayer: "Media Player"
        }
    }
}

/// Where it is in the song. Drag it, or click, to go somewhere else.
private struct IslandSeekBar: View {
    let media: Media
    let seek: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: media.isPlaying ? 1 : 60)) { time in
            let duration = media.duration, position = dragged.flatMap { part in duration.map { $0 * part } } ?? media.position(at: time.date)
            HStack(spacing: 10) {
                Text(position.map(Media.clock) ?? "\u{2013}").frame(width: 46, alignment: .leading)
                GeometryReader { space in
                    IslandBar(progress: duration.flatMap { all in position.map { $0 / max(all, 1) } } ?? 0)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { dragged = min(max($0.location.x / max(space.size.width, 1), 0), 1) }
                            .onEnded { _ in
                                if let dragged, let duration { seek(dragged * duration) }
                                dragged = nil
                            }, isEnabled: media.can.contains(.seek) && duration != nil)
                }
                Text(duration.map(Media.clock) ?? (position == nil ? "\u{2013}" : "Live")).frame(width: 46, alignment: .trailing)
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(media.position(at: .now).map(Media.clock) ?? "Unknown")
        .accessibilityAdjustableAction { way in
            guard media.can.contains(.seek), let duration = media.duration, let now = media.position(at: .now) else { return }
            seek(min(max(now + (way == .increment ? 15 : -15), 0), duration))
        }
    }
}
