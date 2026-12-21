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
        // Always a way to get the next one, above what's been downloaded.
        let copied = clipboard.entries.max(by: { $0.copiedAt < $1.copiedAt }).flatMap { VideoDownload.link($0.text) }
        if let copied {
            let isAgain = downloads.jobs.contains { $0.video.url == copied }
            return [Row(id: "download-next", title: isAgain ? "Download the Link You Copied Again" : "Use the Link You Copied", subtitle: copied.absoluteString,
                        icon: .symbol("doc.on.clipboard"), actionName: "See What\u{2019}s There") { [unowned self] in query = copied.absoluteString }] + downloadRows
        }
        guard !downloads.jobs.isEmpty else { return [] }
        return [Row(id: "download-next", title: "Download Another", subtitle: "Paste its link above, or copy it and press Return",
                    icon: .symbol("plus", .systemBlue), actionName: "Paste Link") { [unowned self] in
            if let url = readClipboard().flatMap({ VideoDownload.link($0) }) { query = url.absoluteString } else { message = "Copy a link to a video first" }
        }] + downloadRows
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
            var rows = video.choices.map { choiceRow($0, title: Self.title($0, of: video), [video], of: video) }
            rows[0].section = [video.title, video.details].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            return rows + optionRows([video], of: video)
        case .found(.playlist(let list)):
            let count = list.videos.count, all = count == 1 ? "the Video" : "All \(count) Videos"
            var rows = [choiceRow(.video(maxHeight: nil), title: "Download \(all)", list.videos),
                        choiceRow(.video(maxHeight: 720), title: "Download \(all), up to 720p", list.videos),
                        choiceRow(.audio(.m4a), title: "Just the Sound of \(all)", list.videos)]
            rows[0].section = list.title
            rows += optionRows(list.videos, of: nil)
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
        case .mkv(let height): "Video, \(height ?? video.heights.first ?? 0)p"
        case .audio(let format): "Just the Sound, \(format.rawValue.uppercased())"
        }
    }

    /// What else can be asked for. Return opens a list of it.
    private func optionRows(_ videos: [VideoDownload.Video], of video: VideoDownload.Video?) -> [Row] {
        func row(_ id: String, _ title: String, _ now: String, _ symbol: String, _ actions: [RowAction]) -> Row {
            Row(id: "download-" + id, title: title, subtitle: now, icon: .symbol(symbol), actionName: "", action: { [unowned self] in toggleActions() }, actions: actions)
        }
        func option(_ title: String, _ isOn: Bool, _ set: @escaping @MainActor () -> Void) -> RowAction {
            RowAction(title: title, symbol: isOn ? "checkmark" : "circle") { [unowned self] in set(); refreshKeepingSelection() }
        }
        var formats: [RowAction] = []
        if video?.hasVideo != false {
            let sizes = video.map { Array($0.heights.filter { $0 >= 360 }.prefix(5)) } ?? [2160, 1440, 1080, 720]
            formats += sizes.map { size in
                RowAction(title: "MKV, \(video == nil ? "up to " : "")\(DownloadOptions.size(size))", symbol: "film") { [unowned self] in start(videos, .mkv(maxHeight: size), of: video) }
            }
        }
        formats += (video == nil ? VideoDownload.AudioFormat.allCases.dropFirst() : VideoDownload.AudioFormat.allCases.dropFirst(2)).map { format in
            RowAction(title: "Sound, \(DownloadOptions.Format(rawValue: format.rawValue)?.title.dropFirst(7) ?? "")", symbol: "music.note") { [unowned self] in start(videos, .audio(format), of: video) }
        }
        var rows = [row("formats", "Other Formats\u{2026}", "MKV, \(video == nil ? "MP3, " : "")Opus, FLAC or WAV", "square.stack", formats)]

        let wanted = DownloadOptions.subtitles, used = video.map(wanted.inside) ?? wanted
        if video.map({ !$0.subtitles.isEmpty || !$0.captions.isEmpty }) ?? true {
            var languages: [RowAction] = []
            if video?.hasSpoken != false {
                languages.append(option("Spoken Language, Auto-Generated", wanted.spoken) { DownloadOptions.subtitles.spoken.toggle() })
            }
            for track in Self.languages(of: video, wanted: used.languages) {
                languages.append(option(track.name, wanted.languages.contains(track.code)) { DownloadOptions.subtitles.languages.formSymmetricDifference([track.code]) })
            }
            if !used.isEmpty {
                languages += VideoDownload.Subtitles.Saving.allCases.map { saving in
                    option("Save \(DownloadOptions.title(saving))", wanted.saving == saving) { DownloadOptions.subtitles.saving = saving }
                }
            }
            rows.append(row("subtitles", "Subtitles\u{2026}", used.summary, "captions.bubble", languages))
        }
        var after: [RowAction] = []
        let now = DownloadOptions.after
        if DownloadOptions.canPlay { after.append(option("Play in Media Player", now.plays) { DownloadOptions.after.plays.toggle() }) }
        if DownloadOptions.canSend { after.append(option("Send a Copy to the Library", now.isSent) { DownloadOptions.after.isSent.toggle() }) }
        if !after.isEmpty {
            let on = [now.plays ? "Play it in Media Player" : nil, now.isSent ? "Send a copy to the library" : nil].compactMap { $0 }
            rows.append(row("after", "When It\u{2019}s Done\u{2026}", on.isEmpty ? "Just save it" : on.joined(separator: ", "), "checkmark.circle", after))
        }
        rows[0].section = "Options"
        return rows
    }

    /// A list short enough for ⌘K: those uploaded with it, those picked before, and your
    /// own languages. The island has the rest.
    private static func languages(of video: VideoDownload.Video?, wanted: Set<String>) -> [VideoDownload.Track] {
        func track(_ code: String) -> VideoDownload.Track { .init(code: code, name: VideoDownload.language(code)) }
        guard let video else {
            let common = VideoDownload.commonLanguages.prefix(8)
            return common.map(track) + wanted.subtracting(common).sorted().map(track)
        }
        var out = Array(video.subtitles.prefix(8))
        let yours = Set(Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }).union(wanted)
        out += (video.subtitles + video.captions).filter { yours.contains($0.code) }
        var seen: Set<String> = []
        return out.filter { seen.insert($0.code).inserted }
    }

    private func start(_ videos: [VideoDownload.Video], _ choice: VideoDownload.Choice, of video: VideoDownload.Video?) {
        let subtitles = DownloadOptions.subtitles
        downloads.download(videos, as: choice, subtitles: video.map(subtitles.inside) ?? subtitles, after: DownloadOptions.after)
        query = ""
        // On it rather than on the way to another, so ⌘K cancels it.
        selection = rows.firstIndex { $0.id.hasPrefix("job:") } ?? 0
        message = "Saving to \(downloads.setup.folder().lastPathComponent) \u{00B7} it carries on with Hop\u{2019}s window closed"
    }

    private func choiceRow(_ choice: VideoDownload.Choice, title: String, _ videos: [VideoDownload.Video], of video: VideoDownload.Video? = nil) -> Row {
        let (subtitle, symbol) = switch choice {
        case .video(nil): ("The best that plays anywhere", "film")
        case .video: ("A smaller file", "film")
        case .mkv: ("The sharpest there is, as MKV; QuickTime can\u{2019}t play it", "film.stack")
        case .audio(.m4a): ("Plays anywhere, in the best quality", "music.note")
        case .audio: ("For anything that only takes MP3", "music.note")
        }
        return Row(id: "download-as:\(choice)", title: title, subtitle: subtitle, icon: .symbol(symbol, .systemBlue), actionName: "Download") { [unowned self] in
            start(videos, choice, of: video)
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
            return Row(id: id, title: job.video.title, subtitle: "In \(file.deletingLastPathComponent().lastPathComponent) \u{00B7} \(file.pathExtension.uppercased())" + (job.sending.map { " \u{00B7} " + $0.words } ?? ""),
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
        MediaPlayerApp.play(file)
    }
}

extension VideoDownloader.Job.Sending {
    var words: String {
        switch self {
        case .going: "Sending to the library"
        case .done: "In the library"
        case .failed(let why): "Not in the library: \(why)"
        }
    }
}
