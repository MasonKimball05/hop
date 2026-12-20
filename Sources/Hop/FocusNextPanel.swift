import AppKit
import HopCore
import SwiftUI

/// What's offered when a focus session or a break runs out, in the island or else a small panel at the bottom of
/// the screen with a button for each. It doesn't take the keyboard from what you're doing,
/// and goes away by itself; typing "break" or "focus" in Hop does the same things.
@MainActor
enum FocusNextPanel {
    struct Choice: Identifiable {
        let title: String
        let symbol: String
        let run: @MainActor () -> Void
        var id: String { title }
    }

    private static var panel: NSPanel?
    private static var hiding: Task<Void, Never>?
    private static let shownFor: Duration = .seconds(120)

    /// Offers it in the island (false when it can't), and takes it back.
    static var island: (String, String, [Choice]) -> Bool = { _, _, _ in false }
    static var endIsland: () -> Void = {}

    static func show(_ text: String, symbol: String, choices: [Choice]) {
        // Not from the test runner, as with Toast.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        close()
        if island(text, symbol, choices) { return VoiceOver.announce(text) }
        let host = ClickThroughHost(rootView: FocusNextView(text: text, symbol: symbol, choices: choices, close: { close() }))
        let size = host.fittingSize
        let new = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless],
                          backing: .buffered, defer: false)
        new.contentView = host
        new.isOpaque = false
        new.backgroundColor = .clear
        new.hasShadow = true
        new.level = .statusBar
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let mouse = NSEvent.mouseLocation
        if let visible = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame {
            new.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80))
        }
        new.orderFrontRegardless()
        panel = new
        VoiceOver.announce(text)
        hiding = Task {
            try? await Task.sleep(for: shownFor)
            if !Task.isCancelled { close() }
        }
    }

    static func close() {
        hiding?.cancel()
        panel?.orderOut(nil)
        panel = nil
        endIsland()
    }

    /// Its buttons work on the first click, though its window is never the active one.
    private final class ClickThroughHost<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

struct FocusNextView: View {
    let text: String
    let symbol: String
    let choices: [FocusNextPanel.Choice]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(text, systemImage: symbol).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 12)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close")
            }
            HStack(spacing: 8) {
                ForEach(choices) { choice in
                    Button {
                        close()
                        choice.run()
                    } label: {
                        Label(choice.title, systemImage: choice.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(.primary.opacity(0.09), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .fixedSize()
    }
}

extension FocusNextPanel.Choice {
    /// Shows a file in Finder.
    static func reveal(_ file: URL) -> Self {
        .init(title: "Show", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}
