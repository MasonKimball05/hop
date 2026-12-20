import AppKit
import HopCore
import SwiftUI

/// Dictate (⌃⌥D): talk, and the words are typed where you're typing, in any app. Hold
/// the keys and let go when you're done, or tap them to start and again to finish.
/// Escape gives up. The speech is turned into text on this Mac.
@MainActor
final class DictateAnywhere {
    /// Pastes what was said.
    var insert: (String) -> Void = { _ in }
    /// Shows the words in the island (false when it can't); nil once it's over.
    var island: (Words?) -> Bool = { _ in false }
    private(set) var isOn = false

    private let dictation = Dictation()
    private let words = Words()
    private var panel: NSPanel?
    private var escape: HotKey?
    private var pressedAt = Date.distantPast
    /// Counts sessions, so one that was given up can't type into the next.
    private var session = 0
    /// Let go of the keys sooner than this and it was a tap.
    private static let tap: TimeInterval = 0.35

    @Observable final class Words { var text = ""; var isReady = false; var isFinishing = false }

    func press() {
        if isOn { return finish() }
        pressedAt = .now
        start()
    }

    func release() {
        guard isOn, Date.now.timeIntervalSince(pressedAt) > Self.tap else { return }
        finish()
    }

    func start() {
        guard !isOn else { return }
        isOn = true
        session += 1
        let number = session
        words.text = ""
        words.isReady = false
        words.isFinishing = false
        show()
        escape = HotKey(keyCode: 53, modifiers: 0, id: 998) { self.cancel() }
        Task {
            do {
                try await dictation.start { heard in
                    if self.session == number { self.words.text = heard }
                }
            } catch {
                if session == number { end() }
                return Toast.show(error.localizedDescription, symbol: "mic.slash")
            }
            // Let go, or given up, before the microphone was ready; it was stopped then.
            guard session == number else { return }
            words.isReady = true
        }
    }

    func cancel() {
        guard isOn else { return }
        dictation.stop()
        end()
    }

    private func finish() {
        guard !words.isFinishing else { return }
        guard dictation.isListening else { return cancel() }
        words.isFinishing = true
        let number = session
        Task {
            let text = await dictation.finish()
            guard session == number, isOn else { return }
            end()
            guard !text.isEmpty else { return Toast.show("Didn\u{2019}t catch that", symbol: "mic.slash") }
            insert(text)
        }
    }

    private func end() {
        isOn = false
        session += 1
        escape = nil
        panel?.orderOut(nil)
        panel = nil
        _ = island(nil)
    }

    /// The words as they come, in the island or at the bottom of the screen. It never takes the keyboard,
    /// so the app you're typing in keeps it.
    private func show() {
        if !island(words) { showPanel() }
    }

    func showPanel() {
        guard isOn, panel == nil else { return }
        let size = NSSize(width: 460, height: 84)
        let shown = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        shown.contentView = NSHostingView(rootView: DictationView(words: words)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)))
        shown.isOpaque = false
        shown.backgroundColor = .clear
        shown.level = .statusBar
        shown.ignoresMouseEvents = true
        shown.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let mouse = NSEvent.mouseLocation
        if let visible = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame {
            shown.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 60))
        }
        shown.orderFrontRegardless()
        panel = shown
    }
}

struct DictationView: View {
    let words: DictateAnywhere.Words

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: words.isFinishing ? "ellipsis" : "mic.fill")
                .font(.system(size: 18))
                .foregroundStyle(.red)
                .symbolEffect(.pulse, isActive: words.isReady && !words.isFinishing)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(!words.text.isEmpty ? words.text : words.isReady ? "Listening\u{2026}" : "Getting ready\u{2026}")
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.head) // the latest words stay in sight
                Text("Let go or press again to type it \u{00B7} esc to give up")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
