import AppKit
import HopCore

/// Runs yt-dlp for the Download Video page, and keeps going with the launcher closed.
/// Each download goes to a folder of its own and is moved into yours once it's whole,
/// so one that's cancelled or fails leaves nothing there.
@MainActor
final class VideoDownloader {
    struct Setup {
        /// Folders with yt-dlp and ffmpeg; a stand-in's in tests.
        var tools = VideoDownload.toolFolders
        /// Hop and Hop Dev share the temporary folder, so each has its own in it.
        var work = FileManager.default.temporaryDirectory
            .appending(path: (Bundle.main.bundleIdentifier ?? "hop-tests") + ".downloads")
        var folder: @MainActor () -> URL = { VideoDownloader.folder }
        var lookUpPause = Duration.milliseconds(500)
    }

    struct Job: Identifiable {
        enum State: Equatable {
            case waiting
            case running(VideoDownload.Progress)
            case finished(URL)
            case failed(String)
        }

        let id = UUID()
        let video: VideoDownload.Video
        let choice: VideoDownload.Choice
        var state = State.waiting

        var isActive: Bool {
            switch state {
            case .waiting, .running: true
            case .finished, .failed: false
            }
        }
    }

    enum LookUp: Equatable {
        case looking
        case found(VideoDownload.Found)
        case failed(String)
    }

    static let folderKey = "videosFolder"
    static var folder: URL {
        let chosen = UserDefaults.standard.string(forKey: folderKey) ?? ""
        return chosen.isEmpty ? .downloadsDirectory : URL(filePath: chosen)
    }

    /// A long playlist mustn't start a hundred at once (or have the site turn it away).
    static let atOnce = 2

    let setup: Setup
    /// Newest first.
    private(set) var jobs: [Job] = []
    private(set) var lookUp: (url: URL, state: LookUp)?
    /// After anything a row shows changes.
    var changed: () -> Void = {}
    var finished: (Job) -> Void = { _ in }

    private var processes: [Job.ID: Process] = [:]
    private var moving: Set<Job.ID> = []
    private var looking: Process?
    private var lookUpTask: Task<Void, Never>?
    /// Counts look-ups, so one that was stopped can't answer for the next.
    private var lookUps = 0

    init(_ setup: Setup = Setup()) { self.setup = setup }

    var isInstalled: Bool { VideoDownload.tool("yt-dlp", in: setup.tools) != nil }
    /// Sites send video and sound apart; ffmpeg puts them together.
    var isReady: Bool { isInstalled && VideoDownload.tool("ffmpeg", in: setup.tools) != nil }
    var active: [Job] { jobs.filter(\.isActive) }

    // MARK: What's at a link

    /// Looks up this link once typing pauses; nil (or another link) stops the last one.
    func lookUp(_ url: URL?) {
        guard url != lookUp?.url else { return }
        lookUpTask?.cancel()
        if let looking { Self.stop(looking) }
        looking = nil
        lookUps += 1
        let number = lookUps
        lookUp = url.map { ($0, .looking) }
        guard let url else { return }
        lookUpTask = Task {
            try? await Task.sleep(for: setup.lookUpPause)
            guard !Task.isCancelled else { return }
            do {
                looking = try run(VideoDownload.lookUpArguments(url)) { [self] status, output, errors in
                    guard lookUps == number else { return }
                    looking = nil
                    lookUp = (url, Self.result(status, output, errors, url))
                    changed()
                }
            } catch {
                lookUp = (url, .failed("Couldn\u{2019}t start yt-dlp: \(error.localizedDescription)"))
                changed()
            }
        }
    }

    func lookUpAgain() {
        guard let url = lookUp?.url else { return }
        lookUp(nil)
        lookUp(url)
    }

    private static func result(_ status: Int32, _ output: Data, _ errors: String, _ url: URL) -> LookUp {
        guard status == 0 else { return .failed(VideoDownload.error(in: errors) ?? "yt-dlp couldn\u{2019}t read that link") }
        do throws(VideoDownload.Problem) {
            return .found(try VideoDownload.found(in: output, at: url))
        } catch {
            return .failed(error.message)
        }
    }

    // MARK: Downloads

    func download(_ videos: [VideoDownload.Video], as choice: VideoDownload.Choice) {
        // Newest first, but a playlist downloads (and lists) from its top.
        jobs.insert(contentsOf: videos.map { Job(video: $0, choice: choice) }, at: 0)
        startNext()
    }

    func retry(_ id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), case .failed = jobs[index].state else { return }
        // Downloaded, but it couldn't be saved: only the saving is tried again.
        if FileManager.default.fileExists(atPath: work(id).path) { return save(id) }
        jobs[index].state = .waiting
        startNext()
    }

    /// Stops it if it's going, and takes it off the list. A finished file stays.
    func remove(_ id: Job.ID) {
        guard !moving.contains(id) else { return }
        jobs.removeAll { $0.id == id }
        if let process = processes[id] {
            Self.stop(process) // its folder goes once it has ended
        } else {
            try? FileManager.default.removeItem(at: work(id))
        }
        startNext()
    }

    func cancelAll() { for job in active { remove(job.id) } }
    func clearEnded() { for job in jobs where !job.isActive { remove(job.id) } }

    /// Hop is quitting.
    func stopAll() {
        if let looking { Self.stop(looking) }
        processes.values.forEach(Self.stop)
        try? FileManager.default.removeItem(at: setup.work)
    }

    private func startNext() {
        for job in active where processes.count < Self.atOnce {
            guard case .waiting = job.state else { continue }
            start(job)
        }
        changed()
    }

    private func start(_ job: Job) {
        let id = job.id, work = work(id)
        do {
            try? FileManager.default.removeItem(at: work)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            update(id, .running(.init(stage: "Starting", percent: nil)))
            processes[id] = try run(VideoDownload.arguments(for: job.choice, of: job.video.url, into: work), line: { [weak self] line in
                guard let progress = VideoDownload.Progress(line: line) else { return }
                self?.update(id, .running(progress))
            }, ended: { [weak self] status, _, errors in
                self?.ended(id, status, errors)
            })
        } catch {
            update(id, .failed("Couldn\u{2019}t start yt-dlp: \(error.localizedDescription)"))
        }
    }

    private func ended(_ id: Job.ID, _ status: Int32, _ errors: String) {
        processes[id] = nil
        if jobs.contains(where: { $0.id == id }), status == 0 {
            save(id)
        } else {
            try? FileManager.default.removeItem(at: work(id))
            update(id, .failed(VideoDownload.error(in: errors) ?? "yt-dlp stopped (exit \(status))"))
        }
        startNext()
    }

    /// Off the main thread: it can be a long copy to another disk, or wait while macOS
    /// asks whether Hop may use the Downloads folder.
    private func save(_ id: Job.ID) {
        let work = work(id), folder = setup.folder()
        update(id, .running(.init(stage: "Saving to \(folder.lastPathComponent)", percent: nil)))
        moving.insert(id)
        Task {
            let result = await Task.detached { Result { try VideoDownload.moveResult(from: work, to: folder) } }.value
            moving.remove(id)
            switch result {
            case .success(let file):
                try? FileManager.default.removeItem(at: work)
                update(id, .finished(file))
                if let job = jobs.first(where: { $0.id == id }) { finished(job) }
            case .failure(let problem as VideoDownload.Problem):
                try? FileManager.default.removeItem(at: work)
                update(id, .failed(problem.message))
            case .failure(let error):
                let denied = [.fileWriteNoPermission, .fileReadNoPermission].contains((error as? CocoaError)?.code)
                update(id, .failed(denied ? "Hop isn\u{2019}t allowed to save in \(folder.lastPathComponent): see System Settings \u{25B8} Privacy & Security \u{25B8} Files & Folders"
                    : "Couldn\u{2019}t save it in \(folder.lastPathComponent): \(error.localizedDescription)"))
            }
        }
    }

    private func work(_ id: Job.ID) -> URL { setup.work.appending(path: id.uuidString) }

    private func update(_ id: Job.ID, _ state: Job.State) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state != state else { return }
        jobs[index].state = state
        changed()
    }

    // MARK: yt-dlp

    /// Starts yt-dlp; `line` gets each line it prints as it comes, and `ended` its exit
    /// status, everything it printed (unless `line` took it) and its errors.
    private func run(_ arguments: [String], line: (@MainActor @Sendable (String) -> Void)? = nil,
                     ended: @escaping @MainActor @Sendable (Int32, Data, String) -> Void) throws -> Process {
        guard let tool = VideoDownload.tool("yt-dlp", in: setup.tools) else { throw CocoaError(.fileNoSuchFile) }
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        // Where it finds ffmpeg, and deno for YouTube.
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["PATH": (setup.tools + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":"), "PYTHONUNBUFFERED": "1"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        try process.run()

        // Both read as they fill, since a full pipe would stop it.
        let reading = out.fileHandleForReading, readingErrors = err.fileHandleForReading
        Task.detached {
            async let errors = Self.readAll(readingErrors)
            var output = Data()
            if let line {
                do {
                    for try await text in reading.bytes.lines { await line(text) }
                } catch {}
            } else {
                output = await Self.readAll(reading)
            }
            let problems = await errors
            process.waitUntilExit()
            await ended(process.terminationStatus, output, String(decoding: problems, as: UTF8.self))
        }
        return process
    }

    private nonisolated static func readAll(_ handle: FileHandle) async -> Data {
        await withCheckedContinuation { done in
            DispatchQueue.global().async { done.resume(returning: handle.readDataToEndOfFile()) }
        }
    }

    /// Stops it and the ffmpeg it may have started, which would otherwise carry on.
    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let children = Process()
        children.executableURL = URL(filePath: "/usr/bin/pkill")
        children.arguments = ["-TERM", "-P", String(process.processIdentifier)]
        try? children.run()
        children.waitUntilExit()
        process.terminate()
    }
}
