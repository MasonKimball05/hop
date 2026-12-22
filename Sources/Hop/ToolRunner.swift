import Foundation
import HopCore

/// Runs a command-line tool you've installed (yt-dlp, ffmpeg) that takes a while, with
/// its output as it comes.
@MainActor
enum ToolRunner {
    /// After the tool quits, how long what it printed last has to come through. Its output
    /// usually ends with it, but not always: something else can hold the pipe open, and
    /// waiting for the end then left a finished download looking stuck.
    nonisolated static let drain: Duration = .milliseconds(500)

    /// `line` gets each line it prints as it comes, and `ended` its exit status,
    /// everything it printed (unless `line` took it) and its errors.
    static func run(_ name: String, _ arguments: [String], in folders: [String], line: (@MainActor @Sendable (String) -> Void)? = nil,
                    ended: @escaping @MainActor @Sendable (Int32, Data, String) -> Void) throws -> Process {
        guard let tool = VideoDownload.tool(name, in: folders) else { throw CocoaError(.fileNoSuchFile) }
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["PATH": (folders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":"), "PYTHONUNBUFFERED": "1"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err

        // Both read as they fill, since a full pipe would stop it.
        let (events, tell) = AsyncStream<Event>.makeStream()
        let reading = [out.fileHandleForReading, err.fileHandleForReading]
        for (handle, isOutput) in zip(reading, [true, false]) {
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil }
                tell.yield(data.isEmpty ? .ended : isOutput ? .output(data) : .errors(data))
            }
        }
        process.terminationHandler = { tell.yield(.exited($0.terminationStatus)) }
        do { try process.run() } catch {
            for handle in reading { handle.readabilityHandler = nil }
            throw error
        }

        Task.detached {
            var output = Data(), problems = Data(), partial = Data(), open = 2, status: Int32?
            var late: Task<Void, Never>?
            loop: for await event in events {
                switch event {
                case .output(let data):
                    guard let line else { output.append(data); break }
                    partial.append(data)
                    while let end = partial.firstIndex(of: UInt8(ascii: "\n")) {
                        let text = String(decoding: partial[partial.startIndex..<end], as: UTF8.self)
                        partial.removeSubrange(partial.startIndex...end)
                        await line(text.hasSuffix("\r") ? String(text.dropLast()) : text)
                    }
                case .errors(let data): problems.append(data)
                case .ended: open -= 1
                case .exited(let code):
                    status = code
                    late = Task { try? await Task.sleep(for: drain); tell.yield(.late) }
                case .late: open = 0
                }
                if status != nil, open <= 0 { break loop }
            }
            late?.cancel()
            tell.finish()
            for handle in reading { handle.readabilityHandler = nil }
            if let line, !partial.isEmpty { await line(String(decoding: partial, as: UTF8.self)) }
            await ended(status ?? -1, output, String(decoding: problems, as: UTF8.self))
        }
        return process
    }

    private enum Event: Sendable {
        case output(Data), errors(Data), ended, exited(Int32), late
    }

    /// Stops it and any tool it started, which would otherwise carry on.
    static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let children = Process()
        children.executableURL = URL(filePath: "/usr/bin/pkill")
        children.arguments = ["-TERM", "-P", String(process.processIdentifier)]
        try? children.run()
        children.waitUntilExit()
        process.terminate()
    }
}
