import Foundation

/// Downloading a video or its audio with yt-dlp ("download <link>"): the link, what
/// yt-dlp says is there, what to ask it for and how far it's got. yt-dlp isn't part of
/// Hop: sites change constantly, and Homebrew keeps it current.
public enum VideoDownload {
    /// Where yt-dlp, ffmpeg and deno get installed, looked through in order: an app
    /// opened from Finder doesn't have the Terminal's PATH.
    public static let toolFolders = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "~/.local/bin"]
        .map { NSString(string: $0).expandingTildeInPath }
    public static let installCommand = "brew install yt-dlp ffmpeg"
    public static let updateCommand = "brew upgrade yt-dlp"

    public static func tool(_ name: String, in folders: [String] = toolFolders) -> URL? {
        folders.map { URL(filePath: $0).appending(path: name) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    // MARK: Links

    /// The web address in `text`, if that's all it is. Only http and https, so a file or
    /// one of yt-dlp's own search words can't be asked for.
    public static func link(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host?.contains(".") == true else { return nil }
        return url
    }

    /// What follows "download ", when it's a link ("youtube.com/watch?v=…" counts).
    public static func link(fromCommand text: String) -> URL? {
        guard text.lowercased().hasPrefix("download ") else { return nil }
        let rest = text.dropFirst("download ".count).trimmingCharacters(in: .whitespaces)
        if let url = link(rest) { return url }
        guard !rest.contains("://"), rest.contains("/") else { return nil }
        return link("https://" + rest)
    }

    /// "youtube.com", for rows.
    public static func site(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: What's there

    public struct Video: Equatable, Sendable {
        public let url: URL
        public let title: String
        public let uploader: String?
        public let seconds: Int?
        public let hasVideo: Bool
        /// Going out now: downloading it would go on until it ends.
        public let isLive: Bool
        /// Heights on offer, highest first; all of them, and those in H.264, which
        /// every player and Apple device can show.
        public let heights: [Int]
        public let h264Heights: [Int]
        public let picture: URL?
        /// Uploaded with it, and made by the site: what's said, and translations of it.
        public let subtitles: [Track]
        public let captions: [Track]
        public var hasSpoken: Bool { captions.contains { $0.code.hasSuffix(Track.spoken) } }

        init?(json: [String: Any], url asked: URL?) {
            guard let url = (json["webpage_url"] as? String ?? json["url"] as? String).flatMap({ VideoDownload.link($0) }) ?? asked else { return nil }
            self.url = url
            title = json["title"] as? String ?? "Untitled"
            uploader = json["uploader"] as? String ?? json["channel"] as? String
            seconds = (json["duration"] as? Double).flatMap { $0.isFinite && $0 > 0 && $0 < 1e7 ? Int($0) : nil }
            isLive = json["is_live"] as? Bool == true || json["live_status"] as? String == "is_upcoming"
            let video = (json["formats"] as? [[String: Any]] ?? [json]).filter {
                ($0["vcodec"] as? String).map { $0 != "none" } ?? ($0["height"] is Int)
            }
            hasVideo = !video.isEmpty
            heights = Set(video.compactMap { $0["height"] as? Int }).sorted(by: >)
            h264Heights = Set(video.filter { ($0["vcodec"] as? String)?.hasPrefix("avc") == true }
                .compactMap { $0["height"] as? Int }).sorted(by: >)
            // In a playlist there's a list of them, smallest first.
            let picture = json["thumbnail"] as? String ?? (json["thumbnails"] as? [[String: Any]])?.last?["url"] as? String
            self.picture = picture.flatMap { VideoDownload.link($0) }.flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
            subtitles = Track.all(json["subtitles"])
            captions = Track.all(json["automatic_captions"])
        }

        /// "jawed · 0:19"
        public var details: String {
            [uploader, seconds.map(VideoDownload.length)].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }

        /// What can be asked for: the best that plays anywhere, anything sharper, a few
        /// smaller sizes, then just the sound.
        public var choices: [Choice] {
            guard hasVideo else { return [.audio(.m4a), .audio(.mp3)] }
            var out: [Choice] = [.video(maxHeight: nil)]
            if let best = h264Heights.first, let sharpest = heights.first, sharpest > best { out.append(.mkv(maxHeight: nil)) }
            out += h264Heights.dropFirst().filter { $0 >= 360 }.prefix(3).map { .video(maxHeight: $0) }
            return out + [.audio(.m4a), .audio(.mp3)]
        }
    }

    public struct Playlist: Equatable, Sendable {
        public let title: String
        public let videos: [Video]
    }

    public enum Found: Equatable, Sendable {
        case video(Video)
        case playlist(Playlist)
    }

    public struct Problem: Error, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// Asks what's at a link without downloading it.
    public static func lookUpArguments(_ url: URL) -> [String] {
        common + ["--flat-playlist", "--no-warnings", "-J", "--", url.absoluteString]
    }

    /// Reads what that printed.
    public static func found(in data: Data, at url: URL) throws(Problem) -> Found {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Problem("Hop couldn\u{2019}t read what yt-dlp found there")
        }
        guard ["playlist", "multi_video"].contains(json["_type"] as? String) else {
            guard let video = Video(json: json, url: url) else { throw Problem("There\u{2019}s no video at that link") }
            return .video(video)
        }
        let videos = (json["entries"] as? [[String: Any]] ?? []).compactMap { entry -> Video? in
            // Not playlists within it, or a channel's tabs (Videos, Shorts, Live).
            guard entry["_type"] as? String != "playlist", entry["ie_key"] as? String != "YoutubeTab" else { return nil }
            return Video(json: entry, url: nil)
        }
        guard !videos.isEmpty else {
            throw Problem("There are no videos listed there. For a channel, use the link to its Videos tab")
        }
        return .playlist(Playlist(title: json["title"] as? String ?? "Playlist", videos: videos))
    }

    // MARK: Downloading

    public enum AudioFormat: String, CaseIterable, Sendable { case m4a, mp3, opus, flac, wav }

    public enum Choice: Equatable, Sendable {
        /// MP4 that plays anywhere, up to this height (nil: the best there is).
        case video(maxHeight: Int?)
        /// Whatever format is sharpest, up to this height, as MKV.
        case mkv(maxHeight: Int?)
        case audio(AudioFormat)
    }

    /// The user's own yt-dlp settings could change where files go or what's run.
    private static let common = ["--ignore-config", "--no-playlist"]
    static let marker = "HOPDL|"

    public static func arguments(for choice: Choice, of url: URL, subtitles: Subtitles = .none, into folder: URL) -> [String] {
        var out = common + [
            "--newline", "--progress",
            "--progress-template", "download:\(marker)%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(info.vcodec)s",
            // Dated when it was downloaded, so it sorts as new in Finder.
            "--no-mtime", "--embed-metadata",
            "-P", folder.path,
            // A long title can't pass the file system's limit on names.
            "-o", "%(title).180B [%(id)s].%(ext)s",
        ]
        switch choice {
        case .video(let height):
            let size = height.map { "[height<=?\($0)]" } ?? ""
            // H.264 and AAC first, which QuickTime plays; then whatever the site has.
            out += ["-f", "bv*\(size)[vcodec^=avc]+ba[ext=m4a]/bv*\(size)[vcodec^=avc]+ba/b\(size)[ext=mp4]/bv*\(size)+ba/b\(size)/bv*+ba/b",
                    "--merge-output-format", "mp4/mkv"]
        case .mkv(let height):
            let size = height.map { "[height<=?\($0)]" } ?? ""
            out += ["-f", "bv*\(size)+ba/b\(size)/bv*+ba/b", "--merge-output-format", "mkv"]
        case .audio(let format):
            out += ["-f", "ba/b", "-x", "--audio-format", format.rawValue, "--audio-quality", "0"]
            if format != .wav { out.append("--embed-thumbnail") } // which has nowhere for it
        }
        return out + subtitles.arguments(for: choice) + ["--", url.absoluteString]
    }

    /// How far a download is, from one line of what yt-dlp prints.
    public struct Progress: Equatable, Sendable {
        public let stage: String
        /// Nil when there's no telling, as while ffmpeg works.
        public let percent: Int?

        public init(stage: String, percent: Int?) {
            self.stage = stage
            self.percent = percent
        }

        public init?(line: String) {
            if line.hasPrefix(VideoDownload.marker) {
                let fields = line.dropFirst(VideoDownload.marker.count).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 5 else { return nil }
                stage = ["none", "NA"].contains(fields[4]) ? "Downloading audio" : "Downloading video"
                if fields[0] == "finished" {
                    percent = 100
                } else if let done = Double(fields[1]), let total = Double(fields[2]) ?? Double(fields[3]), total > 0, done >= 0 {
                    percent = Int(min(done / total, 1) * 100)
                } else {
                    percent = nil
                }
                return
            }
            let stages = ["[Merger]": "Putting video and audio together", "[ExtractAudio]": "Converting the audio",
                          "[Metadata]": "Adding details", "[EmbedThumbnail]": "Adding cover art", "[ThumbnailsConvertor]": "Adding cover art",
                          "[SubtitlesConvertor]": "Converting subtitles", "[EmbedSubtitle]": "Adding subtitles",
                          "[VideoRemuxer]": "Finishing up", "[FixupM3u8]": "Finishing up", "[FixupM4a]": "Finishing up"]
            guard let found = stages.first(where: { line.hasPrefix($0.key) }) else { return nil }
            stage = found.value
            percent = nil
        }
    }

    /// The last thing yt-dlp called an error, without its prefixes:
    /// "ERROR: [youtube] abc: Video unavailable" → "Video unavailable".
    public static func error(in output: String) -> String? {
        guard let line = output.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("ERROR:") }) else { return nil }
        var message = line.dropFirst("ERROR:".count).trimmingCharacters(in: .whitespaces)
        if message.hasPrefix("["), let colon = message.range(of: ": ") { message = String(message[colon.upperBound...]) }
        if message.contains("429"), message.localizedCaseInsensitiveContains("subtitle") {
            return "The site is turning away requests for subtitles. Try later, or without them"
        }
        return message.isEmpty ? nil : message
    }

    /// Moves what a download left in `work` into `folder`, without its partial files,
    /// and returns the video or sound file, then any subtitles being kept. One with that
    /// name already there stays; this one gets " 2", and its subtitles with it.
    public static func moveResult(from work: URL, to folder: URL, keepingSubtitles: Bool = false) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: [.fileSizeKey])
            .filter { !["part", "ytdl", "temp", "tmp", "jpg", "png", "webp"].contains($0.pathExtension.lowercased()) }
        func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        let isSubtitle = { (file: URL) in subtitleEndings.contains(file.pathExtension.lowercased()) }
        guard let file = files.filter({ !isSubtitle($0) }).max(by: { size($0) < size($1) }) else { throw Problem("yt-dlp finished without making a file") }
        let subtitles = keepingSubtitles ? files.filter(isSubtitle).sorted { $0.lastPathComponent < $1.lastPathComponent } : []
        for file in subtitles where file.pathExtension.lowercased() == "srt" {
            if let text = try? String(contentsOf: file, encoding: .utf8), let fixed = unscrolled(text) { try? Data(fixed.utf8).write(to: file) }
        }
        return try SafeSave.move(file, with: subtitles, into: folder)
    }

    /// "0:19", "1:02:03"
    public static func length(_ seconds: Int) -> String {
        let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
