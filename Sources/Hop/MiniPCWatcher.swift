import Foundation
import HopCore

/// Asks your mini PC how it's doing over SSH, with this Mac's own key: while its page is open,
/// and every few minutes if you want to hear when something's wrong. Hop never sees a password, and the address stays out of its log.
@MainActor @Observable
final class MiniPCWatcher {
    nonisolated static let addressKey = "island.miniPC", newsKey = "island.miniPCNews"
    /// Unless you've turned it off.
    nonisolated static var tellsNews: Bool { address != nil && UserDefaults.standard.object(forKey: newsKey) as? Bool ?? true }
    nonisolated static var address: String? { MiniPC.cleaned(UserDefaults.standard.string(forKey: addressKey) ?? "") }

    private(set) var pc: MiniPC?
    private(set) var trouble: MiniPC.Trouble?
    /// Where that's from.
    private(set) var address: String?
    @ObservationIgnored var news: ([MiniPCNews.Problem]) -> Void = { _ in }
    @ObservationIgnored private var log = MiniPCNews()
    @ObservationIgnored private var looked: Date?
    @ObservationIgnored private var background: Task<Void, Never>?
    @ObservationIgnored private let ask: @Sendable (String) async -> (status: Int32, text: String)
    @ObservationIgnored var tells: () -> Bool = { MiniPCWatcher.tellsNews }
    @ObservationIgnored private let current: @MainActor () -> String?

    init(address: @escaping @MainActor () -> String? = { MiniPCWatcher.address },
         ask: @escaping @Sendable (String) async -> (status: Int32, text: String) = { await MiniPCWatcher.askOverSSH($0) }) {
        (current, self.ask) = (address, ask)
    }

    /// While the page is open. Less often while it doesn't answer.
    func follow() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(trouble == nil ? 5 : 20))
        }
    }

    /// Looks every five minutes with the page closed too, for what's worth telling.
    func update(_ isOn: Bool) {
        guard isOn != (background != nil) else { return }
        background?.cancel()
        background = isOn ? Task { [weak self] in
            // Not in the middle of everything else at launch.
            try? await Task.sleep(for: .seconds(30))
            while !Task.isCancelled {
                guard let self else { return }
                // The page may just have.
                if self.looked.map({ Date.now.timeIntervalSince($0) > 60 }) ?? true { await self.look() }
                try? await Task.sleep(for: .seconds(300))
            }
        } : nil
    }

    func look() async {
        guard let address = current() else {
            (self.address, pc, trouble) = (nil, nil, .badAddress)
            return
        }
        // Another one: what the last one said isn't about it.
        if address != self.address { (self.address, pc, trouble, log) = (address, nil, nil, MiniPCNews()) }
        let answer = await ask(address)
        guard !Task.isCancelled, self.address == address else { return }
        if let found = MiniPC(answer: answer.text) {
            (pc, trouble, looked) = (found, nil, .now)
            let new = log.look(at: found)
            if !new.isEmpty, tells() { news(new) }
        } else {
            // What it last said is still worth showing.
            trouble = MiniPC.trouble(answer.text)
        }
    }

    /// Starts, stops or restarts something there. Only when you ask for it. Nil once it has.
    nonisolated static func change(_ change: MiniPC.Change, _ kind: MiniPC.Kind, _ name: String, on address: String) async -> String? {
        guard let arguments = MiniPC.arguments(change, kind, name, on: address) else { return "Hop can\u{2019}t change one with that name" }
        // Stopping something can take it a while.
        let answer = await Shell.output("/usr/bin/ssh", arguments, withErrors: true, timeout: 100)
        guard answer.status != 0 else { return nil }
        return answer.text.split(whereSeparator: \.isNewline).last.map { String($0.prefix(120)) } ?? "It didn\u{2019}t say why"
    }

    /// Sends some text to Hop on the mini PC: a link opens there, anything else waits to be
    /// copied. Only when you ask for it. What went wrong, or nil.
    nonisolated static func send(_ text: String, to address: String) async -> String? {
        let data = Data(text.utf8)
        guard data.count <= MiniPC.mostText else { return "That\u{2019}s too much text to send" }
        guard let arguments = MiniPC.arguments(sendingTo: address) else { return "Check your mini PC\u{2019}s address in Settings" }
        let answer = await Shell.output("/usr/bin/ssh", arguments, withErrors: true, input: data, timeout: 20)
        return MiniPC.sendingTrouble(status: answer.status, answer.text)
    }

    nonisolated static func askOverSSH(_ address: String) async -> (status: Int32, text: String) {
        guard let arguments = MiniPC.arguments(asking: address) else { return (-1, "") }
        return await Shell.output("/usr/bin/ssh", arguments, withErrors: true, timeout: 20)
    }
}
