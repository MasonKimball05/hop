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

    /// What a tool printed, however it ended, without its error messages unless you want them. One that's still
    /// going after `timeout` seconds is stopped; -1 when it couldn't be started. `only` is all of its environment, in place of Hop's own. `input` is what it reads, or `inputFile` for one too big to hold.
    static func output(_ tool: String, _ arguments: [String], environment: [String: String] = [:], only: [String: String]? = nil, in directory: URL? = nil, withErrors: Bool = false, input: Data? = nil, inputFile: URL? = nil, timeout: Double) async -> (status: Int32, text: String) {
        await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            process.environment = (only ?? ProcessInfo.processInfo.environment).merging(environment) { $1 }
            if let directory { process.currentDirectoryURL = directory }
            process.standardOutput = pipe
            if withErrors { process.standardError = pipe } else { process.standardError = FileHandle.nullDevice }
            let typed = input.map { _ in Pipe() }
            if let typed { process.standardInput = typed } else if let inputFile {
                guard let file = try? FileHandle(forReadingFrom: inputFile) else { return (-1, "") }
                process.standardInput = file
            } else { process.standardInput = FileHandle.nullDevice }
            guard (try? process.run()) != nil else { return (-1, "") }
            let id = process.processIdentifier
            let stop = DispatchWorkItem { kill(id, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            if let typed, let input {
                // One that ends without reading it all mustn't take Hop with it.
                _ = fcntl(typed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                // While what it says is read, or a lot of both would leave each waiting for the other.
                DispatchQueue.global().async {
                    try? typed.fileHandleForWriting.write(contentsOf: input)
                    try? typed.fileHandleForWriting.close()
                }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            // It has closed its output, so it's as good as done.
            stop.cancel()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
