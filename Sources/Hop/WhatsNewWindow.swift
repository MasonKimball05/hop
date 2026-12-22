import AppKit
import HopCore
import SwiftUI

/// "What's New in Hop": shown once, the first time a newer version opens (after an
/// update, automatic or not), and from the menu bar any time.
@MainActor
enum WhatsNewWindow {
    static let seenKey = "whatsNew.seenVersion"
    private static var window: NSWindow?
    /// Opens a tab of Settings, for a section about it.
    static var openSettings: (SettingsPage) -> Void = { _ in }

    /// From the CHANGELOG.md in the app; nothing when it isn't one, as in checks.
    static let entries: [WhatsNew.Entry] = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(WhatsNew.entries(in:)) ?? []
    /// Without any from a version that isn't this one yet.
    private static var upToNow: [WhatsNew.Entry] { entries.filter { !Updates.isNewer($0.version, than: Build.version) } }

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
            ? Self.entries.filter { $0.version == Build.version }
            : WhatsNew.entries(after: seen, upTo: Build.version, in: Self.entries)
        guard !entries.isEmpty else { return }
        show(entries, from: seen)
    }

    /// From the menu bar: this version's notes and the two before it.
    static func showRecent() {
        show(Array(upToNow.prefix(3)))
    }

    /// The short list. `seen`: the version updated from, if it just was.
    static func show(_ entries: [WhatsNew.Entry], from seen: String? = nil) {
        // Closing it from its own button, so not held on to by it.
        let details = { showDetails(from: seen) }
        put(WhatsNewView(entries: entries, details: entries.contains { !$0.sections.isEmpty } ? details : nil) { window?.close() }, [.titled, .closable, .fullSizeContentView])
    }

    /// Each version by what changed in it.
    static func showDetails(from seen: String? = nil) {
        put(WhatsNewDetails(entries: upToNow, updatedFrom: seen, openSettings: { openSettings($0) }) { window?.close() },
            [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
    }

    private static func put(_ view: some View, _ style: NSWindow.StyleMask) {
        window?.close()
        let made = NSWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        made.contentViewController = NSHostingController(rootView: view)
        made.title = "What\u{2019}s New in Hop"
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
    /// Nil when there's nothing more to say.
    let details: (() -> Void)?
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
                                    Text(WhatsNewDetails.styled(item))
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
                if let details { Button("See Details", action: details) }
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
