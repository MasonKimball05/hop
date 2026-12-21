import Foundation

/// Converting a file you have ("convert holiday.mov"): what it can become, and what to
/// ask ffmpeg for. Pictures don't need ffmpeg; macOS converts those.
public enum FileConversion {
    public enum Kind: Sendable { case video, audio, picture }

    static let extensions: [Kind: Set<String>] = [
        .video: ["mp4", "mov", "m4v", "mkv", "webm", "avi", "mpg", "mpeg", "wmv", "flv", "3gp", "m2ts"],
        .audio: ["mp3", "m4a", "wav", "aif", "aiff", "flac", "aac", "ogg", "opus", "wma", "caf"],
        .picture: ["heic", "heif", "jpg", "jpeg", "png", "tif", "tiff", "webp", "gif", "bmp", "avif"],
    ]

    public static func kind(of file: URL) -> Kind? {
        let type = file.pathExtension.lowercased()
        return extensions.first { $0.value.contains(type) }?.key
    }

    public enum Choice: String, CaseIterable, Sendable {
        case mp4, smallerVideo, gif, m4a, mp3, wav, jpeg, png, heic, smallerPicture

        public var fileExtension: String {
            switch self {
            case .mp4, .smallerVideo: "mp4"
            case .gif: "gif"
            case .m4a: "m4a"
            case .mp3: "mp3"
            case .wav: "wav"
            case .jpeg, .smallerPicture: "jpg"
            case .png: "png"
            case .heic: "heic"
            }
        }

        public var title: String {
            switch self {
            case .mp4: "MP4 Video"
            case .smallerVideo: "Smaller MP4, up to 720p"
            case .gif: "GIF"
            case .m4a: "M4A Sound"
            case .mp3: "MP3 Sound"
            case .wav: "WAV Sound"
            case .jpeg: "JPEG"
            case .png: "PNG"
            case .heic: "HEIC"
            case .smallerPicture: "Smaller JPEG"
            }
        }

        public var detail: String {
            switch self {
            case .mp4: "Plays anywhere"
            case .smallerVideo: "To send or upload"
            case .gif: "No sound, 480 pixels wide; best for a few seconds"
            case .m4a: "Good quality in a small file"
            case .mp3: "For anything that only takes MP3"
            case .wav: "Uncompressed, for editing"
            case .jpeg: "Opens anywhere; leaves out where it was taken"
            case .png: "Keeps every detail and see-through parts"
            case .heic: "About half the size of a JPEG"
            case .smallerPicture: "Up to 2048 pixels, to send or upload"
            }
        }

        public var needsFFmpeg: Bool { ![.jpeg, .png, .heic, .smallerPicture].contains(self) }
        /// The longest side a picture is brought down to.
        public var longestSide: Int? { self == .smallerPicture ? 2048 : nil }
    }

    /// What this file can become; not what it already is.
    public static func choices(for file: URL) -> [Choice] {
        let type = file.pathExtension.lowercased()
        let all: [Choice] = switch kind(of: file) {
        case .video: [.mp4, .smallerVideo, .gif, .m4a, .mp3]
        case .audio: [.m4a, .mp3, .wav]
        case .picture: [.jpeg, .png, .heic, .smallerPicture]
        case nil: []
        }
        return all.filter { choice in
            if [.smallerVideo, .smallerPicture].contains(choice) { return true }
            return choice.fileExtension != (type == "jpeg" ? "jpg" : type)
        }
    }

    // MARK: ffmpeg

    /// Prints a file's length in seconds.
    public static func lengthArguments(_ file: URL) -> [String] {
        ["-v", "error", "-protocol_whitelist", "file", "-show_entries", "format=duration", "-of", "csv=p=0", "file:" + file.path]
    }

    /// `x264`: whether this ffmpeg has the better encoder; every Mac build has Apple's.
    /// Only local files are read, whatever a file says is inside it.
    public static func arguments(_ choice: Choice, from file: URL, to output: URL, x264: Bool) -> [String] {
        var out = ["-nostdin", "-hide_banner", "-v", "error", "-y", "-progress", "pipe:1", "-protocol_whitelist", "file", "-i", "file:" + file.path]
        // H.264 needs even sides.
        let even = "scale=trunc(iw/2)*2:trunc(ih/2)*2"
        // The shorter side to 720, whichever way up it is, and never bigger than it was.
        let small = "scale='if(gt(iw,ih),-2,trunc(min(720,iw)/2)*2)':'if(gt(iw,ih),trunc(min(720,ih)/2)*2,-2)'"
        func video(_ filter: String, crf: Int, bitrate: String) -> [String] {
            ["-map", "0:v:0", "-map", "0:a:0?", "-vf", filter, "-pix_fmt", "yuv420p"]
                + (x264 ? ["-c:v", "libx264", "-preset", "medium", "-crf", String(crf)] : ["-c:v", "h264_videotoolbox", "-allow_sw", "1", "-b:v", bitrate])
                + ["-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart"]
        }
        switch choice {
        case .mp4: out += video(even, crf: 20, bitrate: "8M")
        case .smallerVideo: out += video(small, crf: 26, bitrate: "2M")
        case .gif:
            out += ["-filter_complex", "[0:v:0]fps=12,scale='min(480,iw)':-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse", "-an"]
        case .m4a: out += ["-map", "0:a:0", "-vn", "-c:a", "aac", "-b:a", "192k"]
        case .mp3: out += ["-map", "0:a:0", "-vn", "-c:a", "libmp3lame", "-q:a", "2"]
        case .wav: out += ["-map", "0:a:0", "-vn", "-c:a", "pcm_s16le"]
        case .jpeg, .png, .heic, .smallerPicture: break
        }
        return out + ["file:" + output.path]
    }

    /// How far it is, from a line of ffmpeg's -progress output.
    public static func percent(line: String, of length: Double?) -> Int? {
        guard let length, length > 0, line.hasPrefix("out_time_us="), let done = Double(line.dropFirst("out_time_us=".count)), done >= 0 else { return nil }
        return Int(min(done / 1_000_000 / length, 1) * 100)
    }

    /// Why ffmpeg gave up, in a line.
    public static func error(in output: String) -> String {
        if output.contains("0:v:0"), output.contains("matches no streams") { return "It has no picture, only sound" }
        if output.contains("matches no streams") { return "It has no sound to save" }
        if output.contains("Invalid data found") || output.contains("moov atom not found") { return "It\u{2019}s damaged, or isn\u{2019}t really that kind of file" }
        if output.contains("No space left") { return "The disk is full" }
        if output.contains("not permitted") || output.contains("Permission denied") {
            return "Hop isn\u{2019}t allowed to read it: see System Settings \u{25B8} Privacy & Security \u{25B8} Files & Folders"
        }
        return output.split(whereSeparator: \.isNewline).last.map { String($0.prefix(140)) } ?? "ffmpeg couldn\u{2019}t convert it"
    }
}

/// Puts finished files in place without ever replacing one that's there.
public enum SafeSave {
    private static let saving = NSLock()

    /// Moves `file` into `folder`; when its name is taken it gets " 2", " 3"…
    public static func move(_ file: URL, into folder: URL) throws -> URL { try move(file, with: [], into: folder)[0] }

    /// With files named after it ("Film.en.srt"), which keep matching its name.
    public static func move(_ file: URL, with others: [URL], into folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = file.deletingPathExtension().lastPathComponent
        // One at a time: two finishing together could find the same name free, and the
        // second move would replace the first one's file.
        return try saving.withLock {
            let all = [file] + others
            func targets(_ count: Int) -> [URL] {
                all.map { file in
                    let own = file.lastPathComponent
                    return folder.appending(path: count > 1 && own.hasPrefix(name) ? "\(name) \(count)" + own.dropFirst(name.count) : own)
                }
            }
            var count = 1
            while targets(count).contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { count += 1 }
            let moved = targets(count)
            for (file, target) in zip(all, moved) { try FileManager.default.moveItem(at: file, to: target) }
            return moved
        }
    }
}
