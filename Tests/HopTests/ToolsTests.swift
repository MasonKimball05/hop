import AppKit
import Foundation
import Testing
@testable import Hop
@testable import HopCore

/// 1.4's commands, with stand-ins for ffmpeg, the clipboard, other apps' menus and
/// Sweep, and files only in a temporary folder.
@MainActor
@Suite(.serialized) final class ToolsTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "hop-tests-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func model(ffmpeg: Bool = true) throws -> LauncherModel {
        let bin = root.appending(path: "bin")
        let script = #"""
        #!/bin/sh
        case "$*" in *-encoders*) echo ' V..... libx264 x'; exit;; esac
        for last; do :; done
        case "$*" in *silent*) echo "Stream map '0:a:0' matches no streams." >&2; exit 1;; esac
        echo half > "${last#file:}"; echo 'out_time_us=5000000'
        case "$*" in *slow*) exec sleep 30;; esac
        """#
        for (name, text) in [("ffmpeg", script), ("ffprobe", "#!/bin/sh\necho 10.0\n")] where ffmpeg {
            let file = bin.appending(path: name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let model = LauncherModel()
        model.conversions = FileConverter(.init(tools: [bin.path], work: root.appending(path: "work")))
        model.copiedFile = { nil }
        model.readClipboard = { nil }
        model.frontApp = { nil }
        model.writeClipboard = { _ in }
        model.sweepFile = root.appending(path: "hop.json")
        model.sweepTakesLinks = { true }
        model.refresh()
        return model
    }

    private func file(_ name: String) throws -> URL {
        let url = root.appending(path: name)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "\(what)")
    }

    private func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != "bin" && $0 != "work" }.sorted()
    }

    // MARK: Convert

    @Test func convertsNextToTheOriginalAndReplacesNothing() async throws {
        let model = try model(), movie = try file("Trip.mov")
        _ = try file("Trip.mp4")
        model.enter(.convert(movie))
        #expect(model.rows.map(\.title).first == "MP4 Video" && model.rows.count == 5)
        model.performSelected()
        #expect(model.mode == .command(LauncherModel.convertPage))
        try await wait("the file") { model.conversions.active.isEmpty }
        #expect(names(root) == ["Trip 2.mp4", "Trip.mov", "Trip.mp4"])
        #expect(try String(contentsOf: root.appending(path: "Trip.mp4"), encoding: .utf8) == "x")
        #expect(model.rows.first { $0.id.hasPrefix("conversion:") }?.title == "Trip 2.mp4")
        #expect(names(root.appending(path: "work")).isEmpty)
    }

    @Test func cancellingStopsItAndTheNextStarts() async throws {
        let model = try model(), slow = try file("slow.mov"), next = try file("next.mov")
        model.conversions.convert(slow, as: .mp3)
        model.conversions.convert(next, as: .mp3)
        try await wait("halfway") { model.conversions.jobs.last?.state == .running(percent: 50) }
        #expect(model.conversions.jobs.first?.state == .waiting)
        #expect(model.rows.first?.title == "Converting \u{201C}slow.mov\u{201D} and 1 more")
        model.conversions.remove(model.conversions.jobs.last!.id)
        try await wait("the next") { model.conversions.active.isEmpty }
        #expect(names(root) == ["next.mov", "next.mp3", "slow.mov"])
    }

    @Test func sayWhyItFailed() async throws {
        let model = try model()
        model.conversions.convert(try file("silent.mov"), as: .mp3)
        try await wait("the end") { model.conversions.active.isEmpty }
        #expect(model.conversions.jobs.first?.state == .failed("It has no sound to save"))
        #expect(names(root) == ["silent.mov"])
    }

    @Test func picturesNeedNoFFmpeg() async throws {
        let model = try model(ffmpeg: false)
        // See-through, so as a JPEG it goes on white.
        let context = try #require(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
        let picture = root.appending(path: "Logo.png")
        try #require(image.representation(using: .png, properties: [:])).write(to: picture)
        model.enter(.convert(picture))
        #expect(model.rows.map(\.title) == ["JPEG", "HEIC", "Smaller JPEG"])
        model.performSelected()
        try await wait("the picture") { model.conversions.active.isEmpty }
        let made = try #require(NSBitmapImageRep(data: Data(contentsOf: root.appending(path: "Logo.jpg"))))
        #expect(made.pixelsWide == 60 && made.pixelsHigh == 40)
        #expect(try #require(made.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)).redComponent > 0.95)
        model.enter(.convert(root.appending(path: "a.mov")))
        #expect(model.rows.map(\.id) == ["convert-tools"])
    }

    @Test func typedInTheMainSearch() throws {
        let model = try model()
        model.query = "convert holiday"
        #expect(model.rows.contains { $0.id == "convert" })
        model.query = "convert 5 km in mi"
        #expect(!model.rows.contains { $0.id == "convert" })
        model.query = "heic to jpg"
        #expect(model.rows.first?.title == "Convert File")
    }

    // MARK: Menus

    @Test func menusAreReadWhenThePageOpens() async throws {
        let model = try model()
        model.query = "menu export"
        #expect(model.rows.first?.id == "menus")
        model.enter(.command(LauncherModel.menuPage))
        #expect(model.rows.map(\.id) == ["menus-none"])
        // As if read, since that needs Accessibility.
        model.menus.app = (1, "Pages")
        model.menus.found.items = [AppMenuItem(path: ["File", "Export To", "PDF\u{2026}"], id: 0), AppMenuItem(path: ["File", "Print\u{2026}"], isEnabled: false, id: 1)]
        model.query = "export pdf"
        #expect(model.rows.map(\.title) == ["PDF\u{2026}"] && model.rows[0].section == "Pages" && model.rows[0].subtitle == "File \u{25B8} Export To")
        model.query = "print"
        #expect(model.rows.first?.subtitle?.contains("greyed out") == true)
    }

    // MARK: Keep Awake

    @Test func keepsAwakeUntilToldOrTime() throws {
        let model = try model()
        defer { model.awake.stop() }
        model.query = "awake 2h"
        #expect(model.rows.first?.title == "Keep Awake for 2 hours")
        model.performSelected()
        #expect(model.awake.isOn)
        model.query = ""
        #expect(model.rows.first?.id == "awake-on")
        model.awake.check(now: .now.addingTimeInterval(7100))
        #expect(model.awake.isOn)
        model.awake.check(now: .now.addingTimeInterval(7300))
        #expect(!model.awake.isOn)
        final class Going { var isOver = false }
        let going = Going()
        model.awake.start(.done("it ends") { going.isOver })
        model.awake.check()
        #expect(model.awake.isOn && model.awake.summary == "until it ends")
        going.isOver = true
        model.awake.check()
        #expect(!model.awake.isOn)
        model.query = "awake"
        #expect(model.rows.first?.title == "Keep Awake" && model.rows.first?.id == "cmd:Keep Awake")
        model.performSelected()
        #expect(model.rows.map(\.id) == ["awake:30", "awake:60", "awake:120", "awake:300", "awake-on-until"])
    }

    // MARK: The rest

    @Test func cleansTheCopiedLink() throws {
        let model = try model()
        var copied: String?
        model.writeClipboard = { copied = $0 }
        model.cleanCopiedLink()
        #expect(copied == nil && model.message == "Copy a link first, then run this")
        model.readClipboard = { "https://a.com/?utm_source=x&id=1" }
        model.cleanCopiedLink()
        #expect(copied == "https://a.com/?id=1")
    }

    @Test func aPickedColorCopiesEachWay() throws {
        let model = try model()
        var copied: String?
        model.writeClipboard = { copied = $0 }
        model.enter(.color(PickedColor(red: 1, green: 1, blue: 1)))
        #expect(model.rows.compactMap(\.accessory) == ["HEX", "RGB", "HSL", "SwiftUI"])
        model.performSelected()
        #expect(copied == "#FFFFFF")
    }

    @Test func sweepShowsWhatItFoundAndOnlyWhenInstalled() throws {
        defer { Integrations.refresh() }
        let model = try model()
        Integrations.pretend([])
        #expect(!model.commands.contains { $0.name == "Sweep" })
        Integrations.pretend([.sweep])
        #expect(model.commands.contains { $0.name == "Sweep" })
        model.enter(.sweep)
        #expect(model.rows.map(\.title) == ["Open Sweep"])
        let summary = Sweep.Summary(scanned: .now, safeBytes: 5_000_000, sections: [
            .init(id: "logs", title: "Logs", symbol: "text.alignleft", bytes: 1_000_000, items: 1),
            .init(id: "dupes", title: "Duplicates", symbol: "doc.on.doc", bytes: 0, items: 0),
            .init(id: "caches", title: "App Caches", symbol: "internaldrive", bytes: 4_000_000, items: 3),
        ])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(summary).write(to: model.sweepFile)
        model.refresh()
        #expect(model.rows.map(\.id) == ["sweep-open", "sweep:caches", "sweep:logs", "sweep-scan"])
        #expect(model.rows[0].title == "5 MB safe to clean up")
        model.sweepTakesLinks = { false }
        model.refresh()
        #expect(!model.rows.contains { $0.id == "sweep-scan" })
    }

    @Test func showsUmbrasAlertsAndTakesThemDown() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hop-umbra-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ alerts: [(id: String, age: Double)], app: Int = 50) throws {
            let all = alerts.map { #"{"id":"\#($0.id)","tab":"hop","kind":"finished","time":\#(Int(1000 - $0.age)),"link":"umbra://tab?id=\#($0.id)"}"# }
            try Data(#"{"version":1,"app":\#(app),"alerts":[\#(all.joined(separator: ","))]}"#.utf8).write(to: folder.appending(path: Umbra.alertsFile), options: .atomic)
        }
        func shown() -> String { (try? String(contentsOf: folder.appending(path: Umbra.shownFile), encoding: .utf8)) ?? "" }
        let watcher = UmbraWatcher(folder: folder)
        var said: [String] = [], taken: Set<String> = [], canShow = false
        watcher.isOn = { true }
        watcher.isUmbra = { $0 == 50 }
        watcher.now = { Date(timeIntervalSince1970: 1000.5) }
        watcher.show = { if canShow { said.append($0.id) }; return canShow }
        watcher.gone = { taken.formUnion($0) }
        // Hidden, too old, or from something else: Umbra isn't told it was shown.
        try write([("hidden", 0)]); watcher.look()
        canShow = true
        try write([("hidden", 0), ("old", 60)]); watcher.look()
        try write([("fake", 0)], app: 51); watcher.look()
        #expect(said.isEmpty && shown().isEmpty)
        // As Umbra does it: the file is replaced, and the folder says so.
        watcher.update(true)
        defer { watcher.update(false) }
        try write([("new", 0)])
        for _ in 0..<200 where !shown().contains("new") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(said == ["new"] && shown().contains(#""new""#))
        #expect(try FileManager.default.attributesOfItem(atPath: folder.appending(path: Umbra.shownFile).path)[.posixPermissions] as? Int == 0o600)
        let tab = Umbra.Tab(process: 1, name: "hop", link: URL(string: "umbra://tab?id=new")!)
        #expect(watcher.justShown(tab) == "new" && watcher.justShown(nil) == nil)
        try write([])
        for _ in 0..<200 where taken.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(taken == ["new"] && said == ["new"])
    }

    @Test func alertsLeaveTheListOnceLookedAt() {
        let watcher = NotificationWatcher(watchesBanners: false, defaults: UserDefaults(suiteName: "hop-test-\(UUID().uuidString)")!)
        watcher.update(true)
        watcher.add(.umbra, "one", about: .terminal(id: "1"))
        watcher.add(.umbra, "two", about: .terminal(id: "2"))
        watcher.settle(terminals: ["1", "9"])
        #expect(watcher.items.map(\.title) == ["two"] && watcher.items.first?.sender == "Umbra")
        #expect(NotificationRule(key: "umbra")?.name == "Umbra")
    }

    @Test func aProgramsLineGoesUpToWhatStartedIt() {
        let line = ClaudeWatcher.line(from: getpid())
        #expect(line.first == getpid() && line.dropFirst().first == getppid() && ClaudeWatcher.line(from: 0).isEmpty)
    }

    @Test func opensFoldersInTheTerminalYouChose() {
        #expect(TerminalApp.current(chosen: nil) { _ in true } == .wezterm && TerminalApp.current(chosen: "umbra") { _ in true } == .umbra)
        #expect(TerminalApp.current(chosen: nil) { $0 != .wezterm } == .terminal)
        // Gone since, or nonsense.
        #expect(TerminalApp.current(chosen: "umbra") { $0 != .umbra } == .wezterm && TerminalApp.current(chosen: "x") { _ in true } == .wezterm)
    }

    @Test func umbraListsWhatItWroteAndOnlyWhenInstalled() throws {
        defer { Integrations.refresh() }
        let model = try model()
        var opened: [String?] = []
        model.umbraFile = root.appending(path: "links.json")
        model.openUmbra = { opened.append($0?.absoluteString) }
        let repo = Repo(name: "a b", url: URL(filePath: "/tmp/a b & c+d", directoryHint: .isDirectory))
        Integrations.pretend([])
        #expect(!model.commands.contains { $0.name == "Umbra" } && !model.repoActionRows(repo).contains { $0.id == "open-umbra" })
        Integrations.pretend([.umbra])
        #expect(model.commands.contains { $0.name == "Umbra" })
        model.enter(.umbra)
        #expect(model.rows.map(\.title) == ["Open Umbra"])
        try Data(#"""
        {"version":1,"new":true,"devices":[{"name":"box","online":true,"link":"umbra://open?device=box"},{"name":"old","link":"umbra://open?device=old","x":1}],
         "workspaces":[{"name":"Morning","detail":"3 tabs","link":"umbra://workspace?id=1"}]}
        """#.utf8).write(to: model.umbraFile)
        model.refresh()
        #expect(model.rows.map(\.title) == ["Morning", "box", "old"] && model.rows.map(\.accessory) == [nil, "On", nil])
        model.rows[1].action?()
        model.rows[1].actions.first?.run()
        try #require(model.repoActionRows(repo).first { $0.id == "open-umbra" }).action?()
        #expect(opened.prefix(2) == ["umbra://open?device=box", "umbra://files?device=box"])
        // From the main search, and when a focus session starts.
        #expect(model.umbraRows(for: "morn").map(\.title) == ["Morning"] && model.umbraRows(for: "box").map(\.title) == ["box"])
        #expect(model.umbraRows(for: "b").isEmpty && model.umbraRows(for: "zzz").isEmpty)
        var behind: [String] = []
        model.openUmbraBehind = { behind.append($0.absoluteString) }
        model.openUmbraWorkspace(forFocus: "morning", setting: "")
        model.openUmbraWorkspace(forFocus: "morning", setting: Umbra.fromLabel)
        #expect(behind == ["umbra://workspace?id=1"])
        #expect(opened.last??.hasPrefix("umbra://open?folder=/tmp/a%20b%20%26%20c%2Bd") == true)
    }

    @Test func readsAQRCode() async throws {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://hop.test/1".utf8)]))
        let big = try #require(filter.outputImage).transformed(by: .init(scaleX: 12, y: 12))
        let image = try #require(CIContext().createCGImage(big.clampedToExtent(), from: big.extent.insetBy(dx: -60, dy: -60)))
        #expect(await TextRecognition.codes(in: image) == ["https://hop.test/1"])
    }
}
