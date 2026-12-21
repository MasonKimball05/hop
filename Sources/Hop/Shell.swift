import Foundation

/// Runs a command-line tool off the main thread and returns what it printed.
enum Shell {
    struct Failure: Error {
        let status: Int32
        let output: String
    }

    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil,
                    environment: [String: String] = [:]) async throws -> String {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            if let directory { process.currentDirectoryURL = directory }
            if !environment.isEmpty {
                process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            // Read before waiting: a full pipe would otherwise block the tool forever.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else { throw Failure(status: process.terminationStatus, output: output) }
            return output
        }.value
    }

    /// What a tool printed, however it ended, without its error messages. One that's still
    /// going after `timeout` seconds is stopped; -1 when it couldn't be started.
    static func output(_ tool: String, _ arguments: [String], environment: [String: String] = [:], timeout: Double) async -> (status: Int32, text: String) {
        await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return (-1, "") }
            let id = process.processIdentifier
            let stop = DispatchWorkItem { kill(id, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            // It has closed its output, so it's as good as done.
            stop.cancel()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
