import Foundation
import HopCore

/// Runs an extension's script off the main thread: in its own folder, with the argument
/// and HOP_ variables, a PATH that finds Homebrew's tools, no input, a time limit and a
/// cap on how much output is kept.
enum ExtensionRunner {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let errorOutput: String
        let timedOut: Bool
        /// It printed more than `outputLimit` and was stopped.
        var overflowed = false

        var succeeded: Bool { status == 0 && !timedOut && !overflowed }

        /// What went wrong, for a toast or the launcher's footer.
        var failure: String? {
            if timedOut { return "It took too long and was stopped" }
            if overflowed { return "It printed too much (over 1 MB) and was stopped" }
            guard status != 0 else { return nil }
            let detail = (errorOutput.isEmpty ? output : errorOutput).trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLine = detail.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return firstLine.isEmpty ? "It failed (exit \(status))" : firstLine
        }
    }

    static let outputLimit = 1 << 20

    static func run(_ command: ExtensionCommand, argument: String?) async -> Result {
        await Task.detached { runNow(command, argument: argument) }.value
    }

    private static func runNow(_ command: ExtensionCommand, argument: String?) -> Result {
        let process = Process()
        process.executableURL = command.script
        process.arguments = argument.map { [$0] } ?? []
        process.currentDirectoryURL = command.folder

        let data = Extensions.dataFolder(for: command.extensionID)
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        environment["HOP_ARGUMENT"] = argument ?? ""
        environment["HOP_EXTENSION_DIR"] = command.folder.path
        environment["HOP_DATA_DIR"] = data.path
        environment["HOP_VERSION"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        process.environment = environment

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let collected = Collected()
        // Signalled once per pipe at its end. A semaphore (unlike a group) can be given
        // up on safely when something the script started keeps a pipe open.
        let ended = DispatchSemaphore(value: 0)
        let pid = Locked<pid_t>(0)
        for (pipe, isError) in [(out, false), (err, true)] {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    ended.signal()
                } else if !collected.append(chunk, isError: isError) {
                    let running = pid.value
                    if running > 0 { kill(running, SIGTERM) } // Printed far too much.
                }
            }
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            return Result(status: -1, output: "", errorOutput: "Couldn\u{2019}t start \(command.script.lastPathComponent): \(error.localizedDescription)", timedOut: false)
        }

        pid.value = process.processIdentifier

        var timedOut = false
        if exited.wait(timeout: .now() + command.spec.resolvedTimeout) == .timedOut {
            timedOut = true
            stopChildren(of: process.processIdentifier)
            process.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                exited.wait()
            }
        }
        pid.value = 0
        // Something the script started may still hold the pipes open; don't wait on it.
        let deadline = DispatchTime.now() + 0.5
        if ended.wait(timeout: deadline) == .timedOut || ended.wait(timeout: deadline) == .timedOut {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
        }
        let (output, errorOutput, overflowed) = collected.strings()
        return Result(status: process.terminationStatus, output: output, errorOutput: errorOutput, timedOut: timedOut,
                      overflowed: overflowed)
    }

    /// Stops what a timed-out script started (a `curl`, a `sleep`), which would
    /// otherwise outlive it.
    private static func stopChildren(of pid: pid_t) {
        let pkill = Process()
        pkill.executableURL = URL(filePath: "/usr/bin/pkill")
        pkill.arguments = ["-TERM", "-P", String(pid)]
        try? pkill.run()
        pkill.waitUntilExit()
    }

    /// Output gathered from two pipes' handlers, which run on their own queues.
    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var output = Data()
        private var errorOutput = Data()
        private var overflowed = false

        /// False once there's more than the limit.
        func append(_ chunk: Data, isError: Bool) -> Bool {
            lock.withLock {
                if isError {
                    if errorOutput.count < 65536 { errorOutput.append(chunk) }
                    return true
                }
                guard output.count + chunk.count <= ExtensionRunner.outputLimit else {
                    output.append(chunk.prefix(max(ExtensionRunner.outputLimit - output.count, 0)))
                    overflowed = true
                    return false
                }
                output.append(chunk)
                return true
            }
        }

        func strings() -> (String, String, Bool) {
            lock.withLock { (String(decoding: output, as: UTF8.self), String(decoding: errorOutput, as: UTF8.self), overflowed) }
        }
    }

    /// A value read and written from more than one thread.
    private final class Locked<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Value
        init(_ value: Value) { stored = value }
        var value: Value {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}
