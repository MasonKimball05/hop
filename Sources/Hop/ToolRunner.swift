import Foundation
import HopCore

/// Runs a command-line tool you've installed (yt-dlp, ffmpeg) that takes a while, with
/// its output as it comes.
@MainActor
enum ToolRunner {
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
