import AppKit
import HopCore

// Download Video: what's at a link, as which file, and how the downloads are going.
extension LauncherModel {
    static let downloadPage = CommandPage(name: "Download Video", word: "download ", prompt: "Paste a link to a video or playlist",
                                          symbol: "arrow.down.circle.fill")

    private var isOnDownloadPage: Bool { mode == .command(Self.downloadPage) }

    /// Starts (or stops) looking up the link on the page. Only there: a link typed in
    /// the main search is asked about once you choose to.
    func lookUpVideoIfAsked() {
        downloads.lookUp(isOnDownloadPage && downloads.isReady ? VideoDownload.link(fromCommand: searchText) : nil)
    }

    func downloadsChanged() {
        guard isOnDownloadPage || mode == .search && query.isEmpty else { return }
        // Not under an open ⌘K list, whose actions would move; once it closes.
        if actionsShown { downloadsWaiting = true } else { refreshKeepingSelection() }
    }

    // MARK: The main search

    /// "download <link>", or just a link: opens the page with it.
    func downloadRow(for text: String) -> Row? {
        guard let url = VideoDownload.link(fromCommand: text) ?? (downloads.isInstalled ? VideoDownload.link(text) : nil) else { return nil }
        return Row(id: "download", title: "Download Video from \(VideoDownload.site(url))", subtitle: "Choose the quality, or just the sound",
                   icon: .symbol(Self.downloadPage.symbol, .systemBlue), actionName: "See What\u{2019}s There") { [unowned self] in
            enter(.command(Self.downloadPage))
            query = url.absoluteString
        }
    }

    /// With nothing typed, while anything's downloading.
    func downloadingRow() -> Row? {
        let active = downloads.active
        guard let first = active.first(where: { $0.state != .waiting }) ?? active.first else { return nil }
        return Row(id: "downloading", title: active.count == 1 ? "Downloading \u{201C}\(first.video.title)\u{201D}" : "Downloading \(active.count) Videos",
                   subtitle: active.count == 1 ? Self.stage(first) : "\(Self.stage(first)): \(first.video.title)",
                   icon: .symbol(Self.downloadPage.symbol, .systemBlue), accessory: Self.percent(first), actionName: "Show Downloads") { [unowned self] in
            enter(.command(Self.downloadPage))
        }
    }

    // MARK: The page

    func downloadPageRows() -> [Row] {
        guard downloads.isReady else {
            return [Row(id: "download-tools", title: downloads.isInstalled ? "Downloading needs ffmpeg too" : "Downloading needs yt-dlp and ffmpeg",
                        subtitle: "Return copies \u{201C}\(VideoDownload.installCommand)\u{201D}, to run in Terminal",
                        icon: .symbol("shippingbox"), actionName: "Copy Command",
                        action: { [unowned self] in copyAndClose(VideoDownload.installCommand) }, copyText: VideoDownload.installCommand)]
        }
        if let url = VideoDownload.link(fromCommand: searchText) { return foundRows(at: url) }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var out: [Row] = []
        if let copied = clipboard.entries.max(by: { $0.copiedAt < $1.copiedAt }).flatMap({ VideoDownload.link($0.text) }),
           !downloads.jobs.contains(where: { $0.video.url == copied }) {
            out.append(Row(id: "download-copied", title: "Use the Link You Copied", subtitle: copied.absoluteString,
                           icon: .symbol("doc.on.clipboard"), actionName: "See What\u{2019}s There") { [unowned self] in query = copied.absoluteString })
        }
        return out + downloadRows
    }

    private func foundRows(at url: URL) -> [Row] {
        guard let found = downloads.lookUp, found.url == url, found.state != .looking else {
            return [Row(id: "download-wait", title: "Seeing what\u{2019}s there\u{2026}", subtitle: VideoDownload.site(url), icon: .symbol("hourglass"))]
        }
        switch found.state {
        case .looking: return []
        case .failed(let problem):
            return [Row(id: "download-problem", title: problem, subtitle: "If other links fail too, update yt-dlp: \(VideoDownload.updateCommand)",
                        icon: .symbol("exclamationmark.triangle"), actionName: "Try Again",
                        action: { [unowned self] in downloads.lookUpAgain(); refresh() }, actions: [copyUpdateCommand])]
        case .found(.video(let video)):
            guard !video.isLive else {
                return [Row(id: "download-live", title: "\u{201C}\(video.title)\u{201D} is live", subtitle: "It can be downloaded once it\u{2019}s over",
                            icon: .symbol("dot.radiowaves.left.and.right"))]
            }
            var rows = video.choices.map { choiceRow($0, title: Self.title($0, of: video), [video]) }
            rows[0].section = [video.title, video.details].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            return rows
        case .found(.playlist(let list)):
            let count = list.videos.count, all = count == 1 ? "the Video" : "All \(count) Videos"
            var rows = [choiceRow(.video(maxHeight: nil), title: "Download \(all)", list.videos),
                        choiceRow(.video(maxHeight: 720), title: "Download \(all), up to 720p", list.videos),
                        choiceRow(.audio(.m4a), title: "Just the Sound of \(all)", list.videos)]
            rows[0].section = list.title
            // The list is laid out in full, so not a whole channel of them.
            var each = list.videos.prefix(60).enumerated().map { index, video in
                Row(id: "download-in:\(index)", title: video.title, subtitle: video.details, icon: .symbol("film"), actionName: "Choose This One") { [unowned self] in
                    query = video.url.absoluteString
                }
            }
            each[0].section = count > each.count ? "Or One of Them (the First \(each.count))" : "Or One of Them"
            rows += each
            return rows
        }
    }

    private static func title(_ choice: VideoDownload.Choice, of video: VideoDownload.Video) -> String {
        switch choice {
        case .video(nil): (video.h264Heights.first ?? video.heights.first).map { "Video, \($0)p" } ?? "Video"
        case .video(let height?): "Video, \(height)p"
        case .sharpest: "Video, \(video.heights.first ?? 0)p"
        case .audio(let format): "Just the Sound, \(format.rawValue.uppercased())"
        }
    }

    private func choiceRow(_ choice: VideoDownload.Choice, title: String, _ videos: [VideoDownload.Video]) -> Row {
        let (subtitle, symbol) = switch choice {
        case .video(nil): ("The best that plays anywhere", "film")
        case .video: ("A smaller file", "film")
        case .sharpest: ("The sharpest there is, as MKV; QuickTime can\u{2019}t play it", "film.stack")
        case .audio(.m4a): ("Plays anywhere, in the best quality", "music.note")
        case .audio(.mp3): ("For anything that only takes MP3", "music.note")
        }
        return Row(id: "download-as:\(choice)", title: title, subtitle: subtitle, icon: .symbol(symbol, .systemBlue), actionName: "Download") { [unowned self] in
            downloads.download(videos, as: choice)
            query = ""
            message = "Saving to \(downloads.setup.folder().lastPathComponent) \u{00B7} it carries on with Hop\u{2019}s window closed"
        }
    }

    private var copyUpdateCommand: RowAction {
        RowAction(title: "Copy \u{201C}\(VideoDownload.updateCommand)\u{201D}", symbol: "terminal") { [unowned self] in copyAndClose(VideoDownload.updateCommand) }
    }

    // MARK: Downloads

    private var downloadRows: [Row] {
        let jobs = downloads.jobs
        var rows = jobs.prefix(60).map { downloadRow($0) }
        if jobs.count > rows.count { rows.append(Row(id: "downloads-more", title: "And \(jobs.count - rows.count) more", icon: .symbol("ellipsis"))) }
        if !rows.isEmpty { rows[0].section = "Downloads" }
        return rows
    }

    private func downloadRow(_ job: VideoDownloader.Job) -> Row {
        let id = "job:" + job.id.uuidString
        var sweep: [RowAction] = []
        if downloads.active.count > 1 {
            sweep.append(RowAction(title: "Cancel All \(downloads.active.count)", symbol: "xmark.circle") { [unowned self] in downloads.cancelAll() })
        }
        if downloads.jobs.contains(where: { !$0.isActive }) {
            sweep.append(RowAction(title: "Clear Finished from List", symbol: "line.3.horizontal.decrease") { [unowned self] in downloads.clearEnded() })
        }
        switch job.state {
        case .waiting, .running:
            let cancel = RowAction(title: "Cancel", symbol: "xmark.circle") { [unowned self] in downloads.remove(job.id) }
            return Row(id: id, title: job.video.title, subtitle: Self.stage(job) + " \u{00B7} \u{2318}K to cancel", icon: .symbol("arrow.down", .systemBlue),
                       accessory: Self.percent(job), actions: [cancel] + sweep)
        case .finished(let file):
            return Row(id: id, title: job.video.title, subtitle: "In \(file.deletingLastPathComponent().lastPathComponent) \u{00B7} \(file.pathExtension.uppercased())",
                       icon: .symbol("checkmark", .systemGreen), actionName: "Play", action: { [unowned self] in play(file) },
                       actions: fileActions(file) + sweep, copyText: file.path, fileURL: file)
        case .failed(let problem):
            return Row(id: id, title: job.video.title, subtitle: problem, icon: .symbol("exclamationmark.triangle", .systemRed), actionName: "Try Again",
                       action: { [unowned self] in downloads.retry(job.id) }, actions: [copyUpdateCommand] + sweep, copyText: problem)
        }
    }

    private static func stage(_ job: VideoDownloader.Job) -> String {
        if case .running(let progress) = job.state { progress.stage } else { "Waiting its turn" }
    }

    private static func percent(_ job: VideoDownloader.Job) -> String? {
        if case .running(let progress) = job.state { progress.percent.map { "\($0)%" } } else { nil }
    }

    private func play(_ file: URL) {
        guard FileManager.default.fileExists(atPath: file.path) else {
            message = "That file has been moved or deleted"
            return
        }
        hide()
        if let player = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.masonkimball.MediaPlayer") {
            NSWorkspace.shared.open([file], withApplicationAt: player, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        } else {
            NSWorkspace.shared.open(file)
        }
    }
}
