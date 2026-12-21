import HopCore
import SwiftUI

/// Downloads videos without leaving the island. It never takes the keyboard, so links are
/// pasted with a button and everything else is picked from menus.
struct IslandDownload: View {
    let model: IslandModel
    let desk: DownloadDesk
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if !desk.videos.isEmpty { options } else { start }
        }
        .onAppear { desk.refresh() }
    }

    // MARK: A link, and how the downloads are going

    private var start: some View {
        VStack(spacing: Island.cardGap) {
            if desk.jobs.isEmpty {
                let (title, detail) = said
                VStack(spacing: 6) {
                    if desk.state == .looking { ProgressView().controlSize(.small).frame(height: 22) } else {
                        Image(systemName: "arrow.down.circle").font(.system(size: 22)).foregroundStyle(.secondary)
                    }
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).frame(height: 96)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) { ForEach(desk.jobs) { IslandDownloadRow(model: model, job: $0, downloads: desk.downloads) } }
                }
            }
            HStack(spacing: 8) { buttons }.frame(height: Island.githubButtons)
        }
        .padding(.bottom, Island.underPage)
    }

    private var said: (String, String) {
        if !desk.isReady { return ("Downloading needs yt-dlp and ffmpeg", "They\u{2019}re free. Run this in a terminal:") }
        switch desk.state {
        case .looking: return ("Seeing what\u{2019}s there\u{2026}", site)
        case .failed(let problem): return (problem, site)
        case .found: return ("That\u{2019}s live", "It can be downloaded once it\u{2019}s over.")
        case nil: return (desk.problem ?? "Download a video", "Copy its link, or a playlist\u{2019}s, then paste it here.")
        }
    }
    private var site: String { desk.link.map(VideoDownload.site) ?? "" }

    @ViewBuilder private var buttons: some View {
        if !desk.isReady {
            IslandButton(title: "Copy \u{201C}\(VideoDownload.installCommand)\u{201D}") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(VideoDownload.installCommand, forType: .string)
                model.close()
                Toast.show("Copied. Paste it in a terminal", symbol: "doc.on.doc")
            }
        } else if desk.state != nil {
            // With downloads above, this is the only place that says how it went.
            if !desk.jobs.isEmpty {
                Text(said.0).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(said.0).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            }
            if case .failed = desk.state { IslandButton(title: "Try Again") { desk.tryAgain() }.modifier(Snug(isOn: !desk.jobs.isEmpty)) }
            IslandButton(title: desk.state == .looking ? "Cancel" : "Another Link") { desk.look(at: nil) }.modifier(Snug(isOn: !desk.jobs.isEmpty))
        } else {
            IslandButton(title: desk.jobs.isEmpty ? "Paste Link" : desk.problem ?? "Paste Another Link") { desk.paste() }
            if desk.jobs.contains(where: { !$0.isActive }) { IslandButton(title: "Clear Finished") { desk.downloads.clearEnded() } }
        }
    }

    private struct Snug: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View { if isOn { content.fixedSize() } else { content } }
    }

    // MARK: What to save

    private var options: some View {
        VStack(spacing: 10) {
            heading
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    tile("Save As", desk.usedFormat.title) {
                        ForEach(DownloadOptions.Format.allCases.filter { !$0.isVideo || desk.isPlaylist || desk.videos[0].hasVideo }, id: \.self) { format in
                            check(format.title, desk.usedFormat == format) { desk.format = format }
                        }
                    }
                    tile("Quality", quality) {
                        check(best, desk.height == nil) { desk.height = nil }
                        ForEach(desk.isPlaylist ? desk.heights : Array(desk.heights.dropFirst()), id: \.self) { height in
                            check((desk.isPlaylist ? "Up to " : "") + DownloadOptions.size(height), desk.height == height) { desk.height = height }
                        }
                    }
                    .disabled(!desk.usedFormat.isVideo)
                    tile("Subtitles", hasSubtitles ? desk.usedSubtitles.summary : "None Here") { languages }.disabled(!hasSubtitles)
                }
                GridRow {
                    tile("Save Subtitles", desk.usedFormat.isVideo ? DownloadOptions.title(desk.subtitles.saving) : "As Separate Files") {
                        ForEach(VideoDownload.Subtitles.Saving.allCases, id: \.self) { saving in
                            check(DownloadOptions.title(saving), desk.subtitles.saving == saving) { desk.subtitles.saving = saving }
                        }
                    }
                    .disabled(desk.usedSubtitles.isEmpty || !desk.usedFormat.isVideo)
                    tile("Folder", desk.folder.lastPathComponent) {
                        Button("Choose\u{2026}") { desk.chooseFolder() }
                        Button("Show in Finder") { model.close(); NSWorkspace.shared.open(desk.folder) }
                    }
                    tile("When Done", after) {
                        if DownloadOptions.canPlay { check("Play in Media Player", desk.after.plays) { desk.after.plays.toggle() } }
                        if DownloadOptions.canSend { check("Send a Copy to the Library", desk.after.isSent) { desk.after.isSent.toggle() } }
                    }
                    .disabled(!DownloadOptions.canPlay && !DownloadOptions.canSend)
                }
            }
            if desk.isPlaylist { playlist }
            IslandButton(title: desk.isPlaylist ? "Download \(desk.picked.count) \(desk.picked.count == 1 ? "Video" : "Videos")" : "Download") { desk.download() }
                .disabled(desk.isPlaylist && desk.picked.isEmpty)
                .opacity(desk.isPlaylist && desk.picked.isEmpty ? 0.4 : 1)
                .frame(height: 32)
        }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            AsyncImage(url: desk.videos[0].picture) { $0.resizable().scaledToFill() } placeholder: {
                Image(systemName: desk.videos[0].hasVideo || desk.isPlaylist ? "film" : "music.note").font(.system(size: 20)).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.accent.opacity(0.17))
            }
            .frame(width: 92, height: 52).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { desk.look(at: nil) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Not This One").accessibilityLabel("Not This One")
        }
        .frame(height: 52)
    }

    private var title: String { if case .found(.playlist(let list)) = desk.state { list.title } else { desk.videos[0].title } }
    private var detail: String { desk.isPlaylist ? "\(desk.videos.count) videos" : desk.videos[0].details }

    private var best: String { desk.isPlaylist ? "Best" : desk.heights.first.map { "Best, \(DownloadOptions.size($0))" } ?? "Best" }
    private var quality: String { !desk.usedFormat.isVideo ? "Best" : desk.height.map { (desk.isPlaylist ? "Up to " : "") + DownloadOptions.size($0) } ?? best }
    private var after: String {
        switch (desk.after.plays, desk.after.isSent) {
        case (true, true): "Play and Send"
        case (true, false): "Play"
        case (false, true): "Send to Library"
        case (false, false): "Just Save"
        }
    }

    private var hasSubtitles: Bool { desk.isPlaylist || !desk.videos[0].subtitles.isEmpty || !desk.videos[0].captions.isEmpty }

    @ViewBuilder private var languages: some View {
        let video = desk.isPlaylist ? nil : desk.videos.first
        if video?.hasSpoken != false { check("Spoken Language, Auto-Generated", desk.subtitles.spoken) { desk.subtitles.spoken.toggle() } }
        if let video {
            ForEach(video.subtitles) { language($0.code, $0.name) }
            let made = video.captions.filter { caption in !caption.code.hasSuffix("-orig") && !video.subtitles.contains { $0.code == caption.code } }
            if made.count > 3 {
                Menu("Translated") { ForEach(made) { language($0.code, $0.name) } }
            } else {
                ForEach(made) { language($0.code, "\($0.name), Auto-Generated") }
            }
        } else {
            let more = desk.subtitles.languages.subtracting(VideoDownload.commonLanguages).sorted()
            ForEach(VideoDownload.commonLanguages + more, id: \.self) { language($0, VideoDownload.language($0)) }
        }
    }

    private func language(_ code: String, _ name: String) -> some View {
        check(name, desk.subtitles.languages.contains(code)) { desk.subtitles.languages.formSymmetricDifference([code]) }
    }

    private func check(_ name: String, _ isOn: Bool, _ change: @escaping () -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { isOn }, set: { _ in change() }))
    }

    private func tile(_ name: String, _ value: String, @ViewBuilder _ choices: () -> some View) -> some View {
        Menu(content: choices) { IslandMenuTile(name: name, value: value) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(name).accessibilityValue(value)
    }

    private var playlist: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 2) {
                row(desk.picked.count == desk.videos.count ? "All of Them" : "Pick All", nil, desk.picked.count == desk.videos.count) {
                    desk.picked = desk.picked.count == desk.videos.count ? [] : Set(desk.videos.indices)
                }
                ForEach(desk.videos.indices, id: \.self) { index in
                    row(desk.videos[index].title, desk.videos[index].seconds.map(VideoDownload.length), desk.picked.contains(index)) { desk.picked.formSymmetricDifference([index]) }
                }
            }
        }
        .frame(height: Island.downloadListHeight - Island.downloadHeight - 10)
    }

    private func row(_ name: String, _ length: String?, _ isOn: Bool, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.secondary))
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let length { Text(length).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What a menu in the island looks like: what it's for, and what's picked.
struct IslandMenuTile: View {
    let name: String
    let value: String
    @State private var isPointed = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 12, weight: .semibold)).minimumScaleFactor(0.85)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity).frame(height: 44)
        .background(.white.opacity(isPointed && isEnabled ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .onHover { isPointed = $0 }
    }
}

/// One download. Click it once it's done to play it.
private struct IslandDownloadRow: View {
    let model: IslandModel
    let job: VideoDownloader.Job
    let downloads: VideoDownloader
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 11) {
            mark.font(.system(size: 14, weight: .semibold)).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(job.video.title).fontWeight(.semibold).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).help(detail)
            }
            Spacer(minLength: 8)
            switch job.state {
            case .waiting: button("Cancel", "xmark.circle.fill") { downloads.remove(job.id) }
            case .running(let progress):
                if let percent = progress.percent { Text("\(percent)%").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary) }
                button("Cancel", "xmark.circle.fill") { downloads.remove(job.id) }
            case .finished(let file):
                button("Show in Finder", "folder") { model.close(); NSWorkspace.shared.activateFileViewerSelecting([file]) }
            case .failed:
                button("Try Again", "arrow.clockwise") { downloads.retry(job.id) }
                button("Remove", "xmark.circle.fill") { downloads.remove(job.id) }
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: Island.sessionHeight)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Play", play)
    }

    private func play() {
        guard case .finished(let file) = job.state else { return }
        model.close()
        if FileManager.default.fileExists(atPath: file.path) { MediaPlayerApp.play(file) } else { Toast.show("That file has been moved or deleted", symbol: "questionmark.folder") }
    }

    private var detail: String {
        switch job.state {
        case .waiting: "Waiting its turn"
        case .running(let progress): progress.stage
        case .finished(let file): "In \(file.deletingLastPathComponent().lastPathComponent)" + (job.sending.map { " \u{00B7} " + $0.words } ?? "")
        case .failed(let problem): problem
        }
    }

    @ViewBuilder private var mark: some View {
        switch job.state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .running: Image(systemName: "arrow.down").foregroundStyle(theme.accent)
        case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func button(_ name: String, _ symbol: String, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 28, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
