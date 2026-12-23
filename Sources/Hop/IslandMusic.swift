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

/// Previous, play or pause, and next; big, also ten seconds back or forward in a video.
struct IslandPlayerButtons: View {
    let player: MediaController
    let media: Media
    var isBig = false

    var body: some View {
        let jumps = isBig && media.canJump
        HStack(spacing: jumps ? 6 : isBig ? 14 : 2) {
            button("Previous", "backward.fill", .previous)
            if jumps { jump("Back 10 Seconds", "gobackward.10", -Media.jump) }
            button(media.isPlaying ? "Pause" : "Play", media.isPlaying ? "pause.fill" : "play.fill", .toggle)
            if jumps { jump("Forward 10 Seconds", "goforward.10", Media.jump) }
            button("Next", "forward.fill", .next)
        }
    }

    private func jump(_ name: String, _ symbol: String, _ seconds: Double) -> some View {
        Button { if let place = media.jumped(by: seconds, at: .now) { player.send(.seek, to: media, seconds: place) } } label: {
            Image(systemName: symbol).font(.system(size: 18)).frame(width: 42, height: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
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
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(media.chapters.isEmpty ? 2 : 1)
                    if !media.chapters.isEmpty { chapters(media) }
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
                HStack(spacing: 2) {
                    let modes = player.modes(media)
                    if let shuffles = modes.shuffles {
                        IslandModeButton(name: "Shuffle", symbol: "shuffle", isOn: shuffles, edge: .leading) { player.change(.shuffle(!shuffles), for: media) }
                    }
                    if media.extras.contains(.like) {
                        let isLiked = media.isLiked ?? false
                        IslandModeButton(name: isLiked ? "Remove Like" : "Like", symbol: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", isOn: isLiked, edge: .leading) {
                            player.set(.like, to: isLiked ? "off" : "on", for: media)
                        }
                    }
                    if media.extras.contains(.captions) {
                        let isOn = media.hasCaptions ?? false
                        IslandModeButton(name: isOn ? "Turn Off Captions" : "Captions", symbol: isOn ? "captions.bubble.fill" : "captions.bubble", isOn: isOn, edge: .leading) {
                            player.set(.captions, to: isOn ? "off" : "on", for: media)
                        }
                    }
                    Spacer()
                    if media.extras.contains(.speed) { speed(media) }
                    if let repeats = modes.repeats {
                        IslandModeButton(name: repeats == .one ? "Repeat One" : "Repeat", symbol: repeats == .one ? "repeat.1" : "repeat", isOn: repeats != .off, edge: .trailing) {
                            player.change(.repeats(PlayModes.next(after: repeats, in: media.id)), for: media)
                        }
                    }
                    more(media)
                }
            }
            .frame(height: 38)
        }
    }

    /// The one it's in; a click lists them all.
    private func chapters(_ media: Media) -> some View {
        let now = media.chapter(at: .now)
        return Menu {
            ForEach(Array(media.chapters.enumerated()), id: \.offset) { _, chapter in
                Toggle("\(Media.clock(chapter.start))  \(chapter.title)", isOn: Binding(get: { chapter == now }, set: { _ in player.send(.seek, to: media, seconds: chapter.start) }))
            }
        } label: {
            HStack(spacing: 4) {
                Text(now?.title ?? "Chapters").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.accent).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Chapters").accessibilityLabel("Chapters").accessibilityValue(now?.title ?? "")
    }

    private func more(_ media: Media) -> some View {
        Menu {
            if let link = media.link {
                Button("Download This Video\u{2026}") {
                    model.go(.download)
                    model.desk?.look(at: link)
                }
                if media.link(at: .now) != nil { Button("Copy Link at This Time") { media.link(at: .now).map { copy($0) } } }
                Button("Copy Link") { copy(link) }
                Divider()
            }
            if media.extras.contains(.mini) {
                let isMini = media.isMini ?? false
                Button(isMini ? "Close Mini Player" : "Open in Mini Player") { player.set(.mini, to: isMini ? "off" : "on", for: media) }
                Divider()
            }
            Menu("Pause Later") {
                if media.duration != nil, media.position != nil { Button("When This Ends") { player.pauseLater(.ending(media.id, title: media.title)) } }
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Button("In \(minutes) Minutes") { player.pauseLater(.at(.now + Double(minutes) * 60)) }
                }
            }
            if let when = pauses { Button("Don\u{2019}t Pause \(when)") { player.pauseLater(nil) } }
        } label: {
            Image(systemName: pauses == nil ? "ellipsis" : "moon.zzz.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(pauses == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.accent))
                .frame(width: 30, height: 34, alignment: .trailing).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(pauses.map { "Pauses \($0)" } ?? "More").accessibilityLabel("More").accessibilityValue(pauses.map { "Pauses \($0)" } ?? "")
    }

    private var pauses: String? {
        switch player.pausing {
        case .at(let date): "at \(date.formatted(date: .omitted, time: .shortened))"
        case .ending: "when this ends"
        case nil: nil
        }
    }

    private func copy(_ link: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
        model.close()
        Toast.show("Link copied", symbol: "link")
    }

    private func speed(_ media: Media) -> some View {
        Menu {
            ForEach(Media.speeds.reversed(), id: \.self) { speed in
                Toggle(speed == 1 ? "Normal" : "\(speed.formatted())\u{00D7}", isOn: Binding(get: { media.speed == speed }, set: { _ in player.set(.speed, to: speed.description, for: media) }))
            }
        } label: {
            Text("\(media.speed.formatted())\u{00D7}").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(media.speed == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.accent))
                .frame(width: 52, height: 34, alignment: .trailing).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Speed").accessibilityLabel("Speed").accessibilityValue("\(media.speed.formatted())\u{00D7}")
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
