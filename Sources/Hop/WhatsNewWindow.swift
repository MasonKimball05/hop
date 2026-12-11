import AppKit
import HopCore
import SwiftUI

/// "What's New in Hop": shown once, the first time a newer version opens (after an
/// update, automatic or not), and from the menu bar any time.
@MainActor
enum WhatsNewWindow {
    static let seenKey = "whatsNew.seenVersion"
    private static var window: NSWindow?

    /// At launch: shows what changed since the version last seen. A new install has
    /// seen nothing, so it gets the welcome window instead, and this starts counting.
    static func showIfUpdated(isNewInstall: Bool) {
        guard !Build.isDev else { return }
        let defaults = UserDefaults.standard
        let seen = defaults.string(forKey: seenKey)
        defaults.set(Build.version, forKey: seenKey)
        guard !isNewInstall else { return }
        // Updated from a version before this window existed: just this version's news.
        let entries = seen == nil
            ? WhatsNew.entries.filter { $0.version == Build.version }
            : WhatsNew.entries(after: seen, upTo: Build.version)
        guard !entries.isEmpty else { return }
        show(entries)
    }

    /// From the menu bar: this version's notes and the two before it.
    static func showRecent() {
        let entries = WhatsNew.entries.filter { !Updates.isNewer($0.version, than: Build.version) }.prefix(3)
        show(Array(entries.isEmpty ? WhatsNew.entries.prefix(1) : entries))
    }

    private static func show(_ entries: [WhatsNew.Entry]) {
        window?.close()
        let made = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        made.contentViewController = NSHostingController(rootView: WhatsNewView(entries: entries) { made.close() })
        made.titlebarAppearsTransparent = true
        made.titleVisibility = .hidden
        made.isMovableByWindowBackground = true
        made.isReleasedWhenClosed = false
        made.center()
        window = made
        NSApp.activate()
        made.makeKeyAndOrderFront(nil)
        made.orderFrontRegardless()
    }
}

private struct WhatsNewView: View {
    let entries: [WhatsNew.Entry]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("What\u{2019}s New in Hop \(Build.version)")
                        .font(.system(size: 17, weight: .semibold))
                    Text(entries.count > 1 ? "Since \(entries.last?.version ?? "")" : "This version")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(entries, id: \.version) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            if entries.count > 1 {
                                Text(entry.version)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(.orange.gradient).frame(width: 5, height: 5)
                                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                                    Text(item)
                                        .font(.system(size: 12))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack {
                Link("All Releases", destination: URL(string: "https://github.com/MasonKimball05/hop/releases")!)
                    .font(.system(size: 12))
                Spacer()
                Button("Continue", action: close)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .padding(.top, 6)
        .frame(width: 440)
        .background(.regularMaterial)
    }
}
