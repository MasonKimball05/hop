import AppKit
import HopCore

/// Watches the system clipboard for new text. macOS has no "clipboard changed"
/// notification, so this checks the pasteboard's change counter twice a second,
/// which is how every clipboard manager does it (the check is one integer read).
@MainActor
final class ClipboardMonitor {
    private let pasteboard = NSPasteboard.general
    private var lastChange: Int
    private var timer: Timer?
    private var paused = false
    private let onCopy: (String) -> Void
    /// What Hop itself puts there for you, as when you pick an old one.
    var onWrite: (String) -> Void = { _ in }

    init(onCopy: @escaping (String) -> Void) {
        self.onCopy = onCopy
        lastChange = pasteboard.changeCount // don't record what was copied before launch
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        // Lets macOS group the wake-ups with others, which saves battery.
        timer?.tolerance = 0.2
    }

    /// Writes text to the clipboard without recording it again. Not told of when it came from
    /// another computer, or it would go straight back.
    func write(_ text: String, isFromElsewhere: Bool = false) {
        if !isFromElsewhere { onWrite(text) }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastChange = pasteboard.changeCount
    }

    /// Stops recording while Hop borrows the clipboard (Explain Selection's ⌘C).
    func pause() { paused = true }

    /// Starts again, skipping whatever happened while paused.
    func resume() {
        lastChange = pasteboard.changeCount
        paused = false
    }

    /// Everything on the clipboard now, every type, to put back after borrowing it.
    static func contents() -> [NSPasteboardItem] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }

    /// Puts text on the clipboard just long enough for `use` to paste it, then puts back
    /// what was there. Marked so other clipboard managers leave it out too.
    func lend(_ text: String, to use: () async -> Void) async {
        let saved = Self.contents()
        pause()
        defer { resume() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount
        await use()
        // Something copied meanwhile stays.
        guard pasteboard.changeCount == ours else { return }
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
    }

    private func poll() {
        let change = pasteboard.changeCount
        guard !paused, change != lastChange else { return }
        lastChange = change
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        // Password managers mark secrets so clipboard tools skip them.
        guard types.isDisjoint(with: ClipboardHistory.privateTypes),
              let text = pasteboard.string(forType: .string) else { return }
        onCopy(text)
    }
}
