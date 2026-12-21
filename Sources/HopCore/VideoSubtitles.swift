import Foundation

extension VideoDownload {
    /// Subtitles a video has in one language.
    public struct Track: Hashable, Identifiable, Sendable {
        /// The site's name for it: "en", "pt-BR"; "en-orig" for what's spoken, by YouTube's ear.
        public let code: String
        public let name: String
        public var id: String { code }

        static let spoken = "-orig"

        public init(code: String, name: String) { (self.code, self.name) = (code, name) }

        static func all(_ value: Any?) -> [Track] {
            (value as? [String: [[String: Any]]] ?? [:]).compactMap { code, files in
                // A stream's chat is listed with the subtitles.
                guard code != "live_chat", !files.isEmpty else { return nil }
                return Track(code: code, name: files.first?["name"] as? String ?? VideoDownload.language(code))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// "English", for "en".
    public static func language(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }

    /// Offered for a playlist, where what each video has isn't known until it's downloaded.
    public static let commonLanguages = ["en", "es", "fr", "de", "it", "pt", "nl", "pl", "ru", "uk", "tr", "ar", "hi", "id", "ja", "ko", "zh-Hans"]

    /// Which subtitles to save with a video, and how.
    public struct Subtitles: Equatable, Sendable {
        public enum Saving: String, CaseIterable, Sendable { case files, inside, both }

        /// By the site's codes. One that wasn't uploaded comes from the automatic ones.
        public var languages: Set<String>
        /// What's said, written down by the site.
        public var spoken: Bool
        public var saving: Saving

        public init(languages: Set<String> = [], spoken: Bool = false, saving: Saving = .files) {
            (self.languages, self.spoken, self.saving) = (languages, spoken, saving)
        }

        public static let none = Subtitles()
        public var isEmpty: Bool { languages.isEmpty && !spoken }

        /// Only what this video has.
        public func inside(_ video: Video) -> Subtitles {
            let has = Set((video.subtitles + video.captions).map(\.code))
            return Subtitles(languages: languages.intersection(has), spoken: spoken && video.hasSpoken, saving: saving)
        }

        /// "None", "English", "English and 2 more"
        public var summary: String {
            var names = languages.map(VideoDownload.language).sorted()
            if spoken { names.insert("Spoken Language", at: 0) }
            guard let first = names.first else { return "None" }
            return names.count == 1 ? first : "\(first) and \(names.count - 1) more"
        }

        /// Files stay beside the video, or beside a sound file, which can't hold them.
        public func keepsFiles(for choice: Choice) -> Bool { if case .audio = choice { true } else { saving != .inside } }

        func arguments(for choice: Choice) -> [String] {
            guard !isEmpty else { return [] }
            // These are patterns, matched against all of each code.
            let patterns = languages.sorted().map(NSRegularExpression.escapedPattern(for:)) + (spoken ? [".*" + Track.spoken] : [])
            var out = ["--write-subs", "--write-auto-subs", "--sub-langs", patterns.joined(separator: ","), "--sub-format", "srt/vtt/best", "--convert-subs", "srt"]
            if case .audio = choice {} else if saving != .files { out.append("--embed-subs") }
            return out
        }
    }

    static let subtitleEndings: Set<String> = ["srt", "vtt", "ass", "ssa", "ttml", "srv1", "srv2", "srv3", "json3"]

    /// YouTube's automatic captions scroll: each line is still up when the next comes, so a
    /// player shows two at once. This ends each as the next begins. Nil for subtitles that
    /// aren't like that, where an overlap now and then is two people talking.
    public static func unscrolled(_ srt: String) -> String? {
        var blocks = srt.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }.map { $0.components(separatedBy: "\n") }
        var times: [(line: Int, start: String, end: String)] = []
        for block in blocks {
            guard let line = block.firstIndex(where: { $0.contains(" --> ") }) else { return nil }
            let ends = block[line].components(separatedBy: " --> ")
            // "00:01:02,500", which sorts as it reads.
            guard ends.count == 2, ends.allSatisfy({ $0.count == 12 }) else { return nil }
            times.append((line, ends[0], ends[1]))
        }
        let overlaps = zip(times, times.dropFirst()).count { $0.end > $1.start && $1.start > $0.start }
        guard times.count >= 4, overlaps * 2 >= times.count - 1 else { return nil }
        for index in times.indices.dropLast() {
            let (now, next) = (times[index], times[index + 1])
            if now.end > next.start, next.start > now.start { blocks[index][now.line] = "\(now.start) --> \(next.start)" }
        }
        return blocks.map { $0.joined(separator: "\n") }.joined(separator: "\n\n") + "\n"
    }
}
