import AppKit
import HopCore

/// Converts files for the Convert File page, one at a time, and keeps going with the
/// launcher closed. Each is made in a temporary folder and put next to the original
/// once it's whole; the original is never changed.
@MainActor
final class FileConverter {
    struct Setup {
        /// Folders with ffmpeg; a stand-in's in tests.
        var tools = VideoDownload.toolFolders
        var work = FileManager.default.temporaryDirectory
            .appending(path: (Bundle.main.bundleIdentifier ?? "hop-tests") + ".conversions")
    }

    struct Job: Identifiable {
        enum State: Equatable {
            case waiting
            case running(percent: Int?)
            case finished(URL)
            case failed(String)
        }

        let id = UUID()
        let file: URL
        let choice: FileConversion.Choice
        var state = State.waiting

        var isActive: Bool {
            switch state {
            case .waiting, .running: true
            case .finished, .failed: false
            }
        }
    }

    let setup: Setup
    /// Newest first.
    private(set) var jobs: [Job] = []
    var changed: () -> Void = {}
    var finished: (Job) -> Void = { _ in }

    private var current: Job.ID?
    private var process: Process?
    /// Whether this ffmpeg has the better H.264 encoder, once asked.
    private var x264: Bool?

    init(_ setup: Setup = Setup()) { self.setup = setup }

    var hasFFmpeg: Bool { ["ffmpeg", "ffprobe"].allSatisfy { VideoDownload.tool($0, in: setup.tools) != nil } }
    var active: [Job] { jobs.filter(\.isActive) }

    func convert(_ file: URL, as choice: FileConversion.Choice) {
        jobs.insert(Job(file: file, choice: choice), at: 0)
        startNext()
    }

    func retry(_ id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), case .failed = jobs[index].state else { return }
        jobs[index].state = .waiting
        startNext()
    }

    /// Stops it if it's going, and takes it off the list. A finished file stays.
    func remove(_ id: Job.ID) {
        jobs.removeAll { $0.id == id }
        if id == current, let process { ToolRunner.stop(process) } // the next starts once it has ended
        changed()
    }

    func clearEnded() {
        jobs.removeAll { !$0.isActive }
        changed()
    }

    /// Hop is quitting.
    func stopAll() {
        if let process { ToolRunner.stop(process) }
        try? FileManager.default.removeItem(at: setup.work)
    }

    private func startNext() {
        // The oldest first.
        if current == nil, let job = jobs.last(where: { $0.state == .waiting }) {
            current = job.id
            update(job.id, .running(percent: nil))
            Task {
                let state = await make(job)
                try? FileManager.default.removeItem(at: folder(job.id))
                current = nil
                process = nil
                update(job.id, state)
                if case .finished = state, let job = jobs.first(where: { $0.id == job.id }) { finished(job) }
                startNext()
            }
        }
        changed()
    }

    private func make(_ job: Job) async -> Job.State {
        let work = folder(job.id)
        let output = work.appending(path: job.file.deletingPathExtension().lastPathComponent + "." + job.choice.fileExtension)
        let choice = job.choice, file = job.file
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            if choice.needsFFmpeg {
                if x264 == nil {
                    let (_, encoders, _) = try await tool("ffmpeg", ["-hide_banner", "-encoders"], for: job.id)
                    x264 = String(decoding: encoders, as: UTF8.self).contains(" libx264 ")
                }
                let (_, length, _) = try await tool("ffprobe", FileConversion.lengthArguments(file), for: job.id)
                let seconds = Double(String(decoding: length, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                let (status, _, errors) = try await tool("ffmpeg", FileConversion.arguments(choice, from: file, to: output, x264: x264 == true), for: job.id) { [weak self] line in
                    if let percent = FileConversion.percent(line: line, of: seconds) { self?.update(job.id, .running(percent: percent)) }
                }
                guard status == 0 else { return .failed(FileConversion.error(in: errors)) }
            } else {
                try await Task.detached { try PictureConverter.convert(file, as: choice, to: output) }.value
            }
            // Cancelled just as it finished.
            guard jobs.contains(where: { $0.id == job.id }) else { return .waiting }
            let saved = try await Task.detached { try SafeSave.move(output, into: file.deletingLastPathComponent()) }.value
            return .finished(saved)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func tool(_ name: String, _ arguments: [String], for id: Job.ID,
                      line: (@MainActor @Sendable (String) -> Void)? = nil) async throws -> (Int32, Data, String) {
        guard jobs.contains(where: { $0.id == id }) else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { done in
            do {
                process = try ToolRunner.run(name, arguments, in: setup.tools, line: line) { status, output, errors in
                    done.resume(returning: (status, output, errors))
                }
            } catch {
                done.resume(throwing: error)
            }
        }
    }

    private func folder(_ id: Job.ID) -> URL { setup.work.appending(path: id.uuidString) }

    private func update(_ id: Job.ID, _ state: Job.State) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state != state else { return }
        jobs[index].state = state
        changed()
    }
}
