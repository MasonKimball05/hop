import Foundation
import HopCore

/// The extensions in the Extensions folder and which are on. Turning one on saves a
/// fingerprint of its files; if they change afterwards it counts as off again ("changed
/// since you turned it on") until it's turned on again, so an edit never runs unseen.
/// Re-read when the launcher or Settings opens.
@MainActor
enum ExtensionStore {
    enum Status: Equatable {
        case off, on, changed
    }

    static let enabledKey = "extensions.enabled"
    private static var key: String { enabledKey }

    /// Where they're read from; tests point it elsewhere.
    static var folder = Extensions.folder

    private(set) static var all: [HopExtension] = []
    /// Fingerprints computed at the last reload, by extension id.
    private static var fingerprints: [String: String] = [:]

    static func reload() {
        all = Extensions.scan(folder)
        fingerprints = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.fingerprint) })
        updateCommands()
    }

    private static var enabled: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func status(_ ext: HopExtension) -> Status {
        guard let saved = enabled[ext.id] else { return .off }
        return saved == fingerprints[ext.id] && ext.isUsable ? .on : .changed
    }

    static func setOn(_ on: Bool, _ ext: HopExtension) {
        if on {
            guard ext.isUsable else { return }
            let print = ext.fingerprint
            fingerprints[ext.id] = print
            enabled[ext.id] = print
        } else {
            enabled[ext.id] = nil
        }
        updateCommands()
    }

    static func turnOff(id: String) {
        enabled[id] = nil
        updateCommands()
    }

    /// The commands of every extension that's on, in name order. Worked out when the
    /// list is read or changed, not on every keystroke.
    private(set) static var commands: [ExtensionCommand] = []

    private static func updateCommands() {
        commands = all.filter { status($0) == .on }.flatMap(\.commands)
    }

    static func ext(id: String) -> HopExtension? { all.first { $0.id == id } }

    /// Writes a small extension to start from, and returns its folder.
    static func createTemplate() throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = "My Extension", n = 2
        while manager.fileExists(atPath: folder.appending(path: name).path) {
            name = "My Extension \(n)"
            n += 1
        }
        let target = folder.appending(path: name)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let manifest = """
        {
          "name": "\(name)",
          "description": "What it does, shown in Settings",
          "author": "",
          "version": "1.0",
          "commands": [
            {
              "name": "Say Hello",
              "subtitle": "Shows a greeting",
              "symbol": "hand.wave.fill",
              "color": "orange",
              "run": "hello.sh",
              "argument": { "placeholder": "name", "required": false },
              "output": "toast"
            }
          ]
        }

        """
        let script = """
        #!/bin/bash
        # Runs from this folder. The typed text is $1 (and $HOP_ARGUMENT).
        # What it prints is shown in a toast ("output": "toast" in extension.json).
        # See https://github.com/MasonKimball05/hop/blob/main/docs/extensions.md
        echo "Hello, ${1:-world}!"

        """
        try manifest.write(to: target.appending(path: Extensions.manifestName), atomically: true, encoding: .utf8)
        let scriptURL = target.appending(path: "hello.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return target
    }

    static func makeExecutable(_ url: URL) {
        let current = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0o644
        try? FileManager.default.setAttributes([.posixPermissions: current | 0o111], ofItemAtPath: url.path)
    }
}
