import Foundation
import HopCore

/// One clipboard for this Mac and your mini PC: a single SSH connection that stays open, with
/// what's copied on either side going to the other. Off until you turn it on. The text goes
/// nowhere else, and never into Hop's log.
@MainActor @Observable
final class ClipboardShare {
    nonisolated static let key = "clipboard.shared"
    static let shared = ClipboardShare()

    enum State: Equatable { case off, connecting, on, needsHop, waiting }
    private(set) var state = State.off
    @ObservationIgnored var received: (String) -> Void = { _ in }
    @ObservationIgnored var retry = 30.0
    @ObservationIgnored private var line: Line?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var address: String?
    @ObservationIgnored private let command: (String) -> (tool: String, arguments: [String])?

    init(command: @escaping (String) -> (tool: String, arguments: [String])? = { MiniPC.arguments(sharingClipboardWith: $0).map { ("/usr/bin/ssh", $0) } }) {
        self.command = command
    }

    /// Nil turns it off.
    func update(_ address: String?) {
        guard address != self.address else { return }
        self.address = address
        task?.cancel()
        line?.stop()
        (task, line) = (nil, nil)
        guard let address, let command = command(address) else { state = .off; return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.state = .connecting
                let status = await self.connect(command)
                guard !Task.isCancelled else { return }
                (self.line, self.state) = (nil, status == MiniPC.noClipboard ? .needsHop : .waiting)
                try? await Task.sleep(for: .seconds(self.retry))
            }
        }
    }

    /// Until it ends, for whatever reason.
    private func connect(_ command: (tool: String, arguments: [String])) async -> Int32 {
        let line = Line()
        self.line = line
        let (heard, hear) = AsyncStream.makeStream(of: MiniPC.Heard.self)
        guard line.start(command.tool, command.arguments, { hear.yield($0) }, { hear.finish() }) else { return -1 }
        for await one in heard {
            guard self.line === line else { break }
            state = .on
            if case .text(let text) = one { received(text) }
        }
        return await line.end()
    }

    func send(_ text: String) {
        guard state == .on, let data = MiniPC.clipboardLine(text) else { return }
        line?.send(data)
    }

    /// The running `ssh`, talked to off the main thread.
    private final class Line: @unchecked Sendable {
        private let process = Process(), typed = Pipe(), said = Pipe()
        private let queue = DispatchQueue(label: "Clipboard share")

        func start(_ tool: String, _ arguments: [String], _ hear: @escaping @Sendable (MiniPC.Heard) -> Void, _ done: @escaping @Sendable () -> Void) -> Bool {
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            (process.standardInput, process.standardOutput, process.standardError) = (typed, said, FileHandle.nullDevice)
            // It ending first mustn't take Hop with it.
            _ = fcntl(typed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            guard (try? process.run()) != nil else { return false }
            let output = said.fileHandleForReading
            Thread.detachNewThread {
                var waiting = Data()
                while case let more = output.availableData, !more.isEmpty {
                    waiting += more
                    while let end = waiting.firstIndex(of: 10) {
                        if let one = MiniPC.heard(waiting[..<end]) { hear(one) }
                        waiting = Data(waiting[(end + 1)...])
                    }
                    // Far more than one can be.
                    if waiting.count > 2_000_000 { break }
                }
                done()
            }
            return true
        }

        func send(_ data: Data) { queue.async { [typed] in try? typed.fileHandleForWriting.write(contentsOf: data) } }
        func stop() { if process.isRunning { process.terminate() } }

        func end() async -> Int32 {
            stop()
            return await Task.detached { [process] in process.waitUntilExit(); return process.terminationStatus }.value
        }
    }
}
