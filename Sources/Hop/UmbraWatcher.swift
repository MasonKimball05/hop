import AppKit
import HopCore

/// Shows Umbra's alerts on the island, once that's turned on in Umbra, and says which it did:
/// Umbra shows the rest itself. An alert goes once you've looked at its terminal.
@MainActor
final class UmbraWatcher {
    private let folder: URL
    /// False when it couldn't be seen, as with the island hidden.
    var show: (Umbra.Alert) -> Bool = { _ in false }
    var gone: (Set<String>) -> Void = { _ in }
    var now: () -> Date = { .now }
    var isOn: () -> Bool = { Integrations.isOn(.umbra) }
    var isUmbra: (Int32) -> Bool = { process in
        NSRunningApplication(processIdentifier: process)?.bundleIdentifier.map(Umbra.bundleIDs.contains) ?? false
    }
    private var source: (any DispatchSourceFileSystemObject)?
    /// Those in the file at the last look, and those of them on show.
    private var known: Set<String> = [], showing: Set<String> = []
    private var latest: [URL: (id: String, at: Date)] = [:]

    init(folder: URL = Umbra.defaultFile.deletingLastPathComponent()) { self.folder = folder }

    /// Again when Umbra opens: the first time, that's when its folder is made.
    func update(_ isWanted: Bool) {
        guard isWanted else {
            source?.cancel()
            source = nil
            return
        }
        guard source == nil else { return look() }
        let file = open(folder.path, O_EVTONLY)
        guard file >= 0 else { return }
        // Files there are replaced whole, which is a change to the folder.
        let new = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .delete, .rename], queue: .main)
        new.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.folderChanged() } }
        new.setCancelHandler { close(file) }
        new.resume()
        source = new
        look()
    }

    private func folderChanged() {
        if let source, !source.data.isDisjoint(with: [.delete, .rename]) { return update(false) }
        look()
    }

    func look() {
        let written = isOn() ? (try? Data(contentsOf: folder.appending(path: Umbra.alertsFile))).flatMap(Umbra.alerts) : nil
        let alerts = written.flatMap { isUmbra($0.app) ? $0.items : nil } ?? []
        let new = alerts.filter { !known.contains($0.id) && $0.isNew(now: now()) }
        known = Set(alerts.map(\.id))
        let old = showing.subtracting(known)
        if !old.isEmpty {
            showing.subtract(old)
            gone(old)
        }
        let shown = new.filter { show($0) }
        guard !shown.isEmpty else { return }
        for alert in shown { latest[alert.link] = (alert.id, now()) }
        latest = latest.filter { now().timeIntervalSince($0.value.at) < 60 }
        showing.formUnion(shown.map(\.id))
        let file = folder.appending(path: Umbra.shownFile)
        do {
            try Umbra.shown(adding: shown.map(\.id), to: try? Data(contentsOf: file)).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            HopLog.shared.error("Couldn\u{2019}t tell Umbra its alert was shown: \(error.localizedDescription)")
        }
    }

    /// The alert just shown for that tab, if there was one: a Claude Code session there is Hop's own news too.
    func justShown(_ tab: Umbra.Tab?) -> String? {
        tab.flatMap { latest[$0.link] }.flatMap { now().timeIntervalSince($0.at) < 10 ? $0.id : nil }
    }
}
