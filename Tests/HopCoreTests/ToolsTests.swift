import Foundation
import Testing
@testable import HopCore

@Suite struct FileConversionTests {
    @Test func choicesLeaveOutWhatItAlreadyIs() {
        #expect(FileConversion.choices(for: URL(filePath: "/a/Trip.MOV")) == [.mp4, .smallerVideo, .gif, .m4a, .mp3])
        #expect(FileConversion.choices(for: URL(filePath: "/a/t.mp4")) == [.smallerVideo, .gif, .m4a, .mp3])
        #expect(FileConversion.choices(for: URL(filePath: "/a/t.mp3")) == [.m4a, .wav])
        #expect(FileConversion.choices(for: URL(filePath: "/a/t.heic")) == [.jpeg, .png, .smallerPicture])
        #expect(FileConversion.choices(for: URL(filePath: "/a/t.jpeg")) == [.png, .heic, .smallerPicture])
        // A TypeScript file isn't a video.
        for name in ["a.txt", "a", "index.ts", "index.mts"] { #expect(FileConversion.choices(for: URL(filePath: "/" + name)).isEmpty) }
    }

    /// A file can't pass for an option, or have ffmpeg go to the network.
    @Test func onlyTheFileIsRead() {
        let file = URL(filePath: "/a/-y.mov"), out = URL(filePath: "/b/-y.mp4")
        for choice in FileConversion.Choice.allCases where choice.needsFFmpeg {
            let arguments = FileConversion.arguments(choice, from: file, to: out, x264: true)
            #expect(arguments.last == "file:/b/-y.mp4")
            let input = arguments.firstIndex(of: "-i")!
            #expect(Array(arguments[(input - 2)...(input + 1)]) == ["-protocol_whitelist", "file", "-i", "file:/a/-y.mov"])
        }
        #expect(FileConversion.arguments(.mp4, from: file, to: out, x264: true).contains("libx264"))
        #expect(FileConversion.arguments(.mp4, from: file, to: out, x264: false).contains("h264_videotoolbox"))
    }

    @Test func progressAndProblems() {
        #expect(FileConversion.percent(line: "out_time_us=5000000", of: 20) == 25)
        #expect(FileConversion.percent(line: "out_time_us=25000000", of: 20) == 100)
        #expect(FileConversion.percent(line: "out_time_us=N/A", of: 20) == nil)
        #expect(FileConversion.percent(line: "out_time_us=5000000", of: nil) == nil)
        #expect(FileConversion.percent(line: "speed=2x", of: 20) == nil)
        #expect(FileConversion.error(in: "Stream map '0:a:0' matches no streams.\nError opening output") == "It has no sound to save")
        #expect(FileConversion.error(in: "Stream map '0:v:0' matches no streams.") == "It has no picture, only sound")
        #expect(FileConversion.error(in: "") == "ffmpeg couldn\u{2019}t convert it")
    }
}

@Suite struct ConvertibleSearchTests {
    @Test func otherFilesDontCrowdOutTheOnesMeant() {
        let hits = (0..<20).map { FileSearch.Hit(name: "report\($0).pdf", path: "/a/report\($0).pdf", lastUsed: .now) }
            + [FileSearch.Hit(name: "the report.mov", path: "/a/the report.mov", lastUsed: nil)]
        #expect(FileSearch.rank(hits, query: "report") { FileConversion.kind(of: URL(filePath: $0.path)) != nil }.map(\.name) == ["the report.mov"])
    }
}

@Suite struct AwakeTests {
    @Test func lengths() {
        #expect(Awake.command("awake") == .choose)
        #expect(Awake.command("awake 2h") == .minutes(120))
        #expect(Awake.command("Awake for 1h 30m") == .minutes(90))
        #expect(Awake.command("awake 45") == .minutes(45))
        for text in ["awake 0", "awake 25h", "awake soon", "awaken", "stay awake", ""] { #expect(Awake.command(text) == nil, "\(text)") }
    }
}

@Suite struct CleanLinkTests {
    @Test(arguments: [
        ("https://a.com/p?utm_source=x&id=7&fbclid=abc", "https://a.com/p?id=7", 2),
        ("https://www.youtube.com/watch?v=abc&si=XYZ&t=40", "https://www.youtube.com/watch?v=abc&t=40", 1),
        ("https://youtu.be/abc?si=XYZ", "https://youtu.be/abc", 1),
        ("https://x.com/a/status/1?s=20&t=abc", "https://x.com/a/status/1", 2),
        // Those names mean something elsewhere, and what stays isn't rewritten.
        ("https://shop.com/?s=shoes&t=1&q=a%2Bb+c&utm_medium=m#top", "https://shop.com/?s=shoes&t=1&q=a%2Bb+c#top", 1),
        ("https://notx.com/?s=1", "https://notx.com/?s=1", 0),
        ("https://a.com/p", "https://a.com/p", 0),
    ]) func cleans(_ link: String, _ clean: String, _ removed: Int) {
        let out = CleanLink.clean(link)
        #expect(out?.link == clean && out?.removed == removed)
    }

    @Test func onlyLinks() {
        for text in ["hello", "see https://a.com?utm_source=x", "file:///etc/passwd", ""] { #expect(CleanLink.clean(text) == nil) }
    }
}

@Suite struct PickedColorTests {
    @Test func formats() {
        let orange = PickedColor(red: 1, green: 0.5, blue: 0)
        #expect(orange.hex == "#FF8000" && orange.rgb == "rgb(255, 128, 0)" && orange.hsl == "hsl(30, 100%, 50%)")
        #expect(orange.swiftUI == "Color(red: 1.000, green: 0.500, blue: 0.000)")
        #expect(PickedColor(red: 0.5, green: 0.5, blue: 0.5).hsl == "hsl(0, 0%, 50%)")
        #expect(PickedColor(red: 1, green: 0, blue: 0.5).hsl == "hsl(330, 100%, 50%)")
        // A wide-gamut screen can give parts outside sRGB.
        #expect(PickedColor(red: 1.2, green: -0.1, blue: 0).hex == "#FF0000")
    }
}

@Suite struct TranscriptTests {
    @Test func keepsWhatCameBeforeAPause() {
        var said = Transcript()
        said.hear("Hello", ends: false)
        said.hear("Hello there.", ends: true)
        said.hear("How", ends: false)
        #expect(said.text == "Hello there. How")
        said.hear("How are you?", ends: true)
        #expect(said.text == "Hello there. How are you?")
    }

    @Test func aLastResultWithEverythingOrNothingDoesntRepeat() {
        var said = Transcript()
        said.hear("One.", ends: true)
        said.hear("Two", ends: false)
        said.hear("", ends: true)
        #expect(said.text == "One. Two")
        said.hear("One. Two three.", ends: true)
        #expect(said.text == "One. Two three.")
    }
}

@Suite struct AppMenuItemTests {
    private let items = [
        AppMenuItem(path: ["File", "Save"], shortcut: "\u{2318}S", id: 0),
        AppMenuItem(path: ["File", "Export As", "PDF\u{2026}"], id: 1),
        AppMenuItem(path: ["File", "Export\u{2026}"], id: 2),
        AppMenuItem(path: ["Edit", "Find", "Find\u{2026}"], isEnabled: false, id: 3),
        AppMenuItem(path: ["Edit", "Find", "Find Next"], id: 4),
    ]

    @Test func wordsMatchTheItemOrItsMenus() {
        #expect(AppMenuItem.matches("export pdf", in: items).map(\.id) == [1])
        #expect(AppMenuItem.matches("EXPORT", in: items).map(\.id) == [2, 1])
        #expect(AppMenuItem.matches("find", in: items).map(\.id) == [3, 4])  // (exact, though greyed out)
        #expect(AppMenuItem.matches("zoom", in: items).isEmpty)
        #expect(AppMenuItem.matches("", in: items).map(\.id) == [0, 1, 2, 4])
    }

    @Test func shortcuts() {
        #expect(AppMenuItem.shortcut(key: "s", flags: 0) == "\u{2318}S")
        #expect(AppMenuItem.shortcut(key: "S", flags: 1) == "\u{21E7}\u{2318}S")
        #expect(AppMenuItem.shortcut(key: "F", flags: 4 + 8) == "\u{2303}F")
        #expect(AppMenuItem.shortcut(key: nil, flags: 0) == nil)
        #expect(AppMenuItem.shortcut(key: "\u{1B}", flags: 0) == nil)
    }
}

@Suite struct SweepTests {
    @Test func readsItsSummary() throws {
        let json = #"{"scanned": "2026-12-19T15:00:00Z", "safeBytes": 2000000, "extra": 1, "sections": [{"id": "caches", "title": "App Caches", "symbol": "internaldrive", "bytes": 3000000, "items": 4}]}"#
        let summary = try #require(Sweep.summary(from: Data(json.utf8)))
        #expect(summary.sections.first?.id == "caches" && summary.safeBytes == 2_000_000)
        #expect(Sweep.summary(from: Data("{}".utf8)) == nil)
    }

    @Test func links() {
        #expect(Sweep.showLink().absoluteString == "sweep://show")
        #expect(Sweep.showLink("caches").absoluteString == "sweep://show?section=caches")
    }
}
