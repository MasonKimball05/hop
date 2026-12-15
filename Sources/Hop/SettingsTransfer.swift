import AppKit
import HopCore
import UniformTypeIdentifiers

/// Settings ▸ Backup: Export Settings… writes a .hopsettings file; Import Settings…
/// reads one, says what it will replace, puts the current files aside, then relaunches
/// Hop so everything takes effect.
@MainActor
enum SettingsTransfer {
    private static var fileType: UTType { UTType(filenameExtension: SettingsBackup.fileExtension) ?? .json }

    static func export() {
        let panel = NSSavePanel()
        let day = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Hop Settings \(day).\(SettingsBackup.fileExtension)"
        panel.allowedContentTypes = [fileType]
        panel.message = "Your settings, shortcuts, quicklinks, snippets and extensions. Not your clipboard history or Claude conversations."
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let backup = try SettingsBackup(hopVersion: Build.version, preferences: currentPreferences(),
                                            configFolder: ConfigFile.folder, extensionsFolder: ExtensionStore.folder)
            try backup.encoded().write(to: url, options: .atomic)
            HopLog.shared.info("Exported settings (\(backup.extensionNames.count) extensions)")
            Toast.show("Settings exported", symbol: "square.and.arrow.up")
        } catch {
            HopLog.shared.error("Exporting settings failed: \(error.localizedDescription)")
            alert("Couldn\u{2019}t export your settings", error.localizedDescription)
        }
    }

    static func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [fileType]
        panel.message = "Choose a Hop settings file"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let backup: SettingsBackup
        let preferences: [String: Any]
        do {
            backup = try SettingsBackup.decode(Data(contentsOf: url))
            preferences = try backup.importedPreferences()
        } catch {
            return alert("Couldn\u{2019}t import that file", error.localizedDescription)
        }

        guard confirmImport(summary(of: backup, preferences: preferences, file: url.lastPathComponent)) else { return }

        do {
            let aside = try apply(backup, preferences: preferences, to: .standard,
                                  configFolder: ConfigFile.folder, extensionsFolder: ExtensionStore.folder)
            HopLog.shared.info("Imported settings from Hop \(backup.hopVersion); previous files in \(aside.lastPathComponent)")
            Updater.relaunch()
        } catch {
            HopLog.shared.error("Importing settings failed: \(error.localizedDescription)")
            alert("Couldn\u{2019}t import all of it", "\(error.localizedDescription)\n\nAnything already replaced is in Hop\u{2019}s Application Support folder, under \u{201C}Before Import\u{201D}.")
        }
    }

    static func confirmImport(_ summary: String) -> Bool {
        let confirm = NSAlert()
        confirm.messageText = "Import these Hop settings?"
        confirm.informativeText = summary
        confirm.addButton(withTitle: "Import and Relaunch")
        confirm.addButton(withTitle: "Cancel")
        return confirm.runModal() == .alertFirstButtonReturn
    }

    /// What the dialog says: where it's from, what it replaces, the extensions it adds
    /// (off), and any server addresses it sets, since those decide where Hop connects.
    static func summary(of backup: SettingsBackup, preferences: [String: Any], file: String) -> String {
        var lines = ["\u{201C}\(file)\u{201D} was exported from Hop \(backup.hopVersion) on \(backup.exported.formatted(date: .abbreviated, time: .shortened))."]
        var replaces = ["settings and shortcuts"]
        if backup.files["quicklinks.json"] != nil { replaces.append("quicklinks") }
        if backup.files[Snippets.fileName] != nil { replaces.append("snippets") }
        if backup.files[AskPrompts.fileName] != nil { replaces.append("Ask Claude commands") }
        lines.append("It replaces your \(ListFormatter.localizedString(byJoining: replaces)); settings it doesn\u{2019}t have stay as they are. The files it replaces are kept in Hop\u{2019}s Application Support folder.")
        let names = backup.extensionNames
        if !names.isEmpty {
            lines.append("It adds \(names.count == 1 ? "an extension" : "\(names.count) extensions"), turned off until you turn them on in Settings: \(ListFormatter.localizedString(byJoining: names)).")
        }
        let servers = SettingsBackup.serverKeys.sorted { $0.key < $1.key }.compactMap { key, name -> String? in
            guard let address = preferences[key] as? String, !address.isEmpty else { return nil }
            return "\(name): \(address)"
        }
        if !servers.isEmpty {
            lines.append("Hop will connect to these servers:\n" + servers.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n\n")
    }

    /// Writes it all: files first (the old ones set aside), then preferences. Returns the
    /// folder the old files were put in.
    @discardableResult
    static func apply(_ backup: SettingsBackup, preferences: [String: Any], to defaults: UserDefaults,
                      configFolder: URL, extensionsFolder: URL) throws -> URL {
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: ".")
        let aside = configFolder.appending(path: "Before Import \(stamp)")
        try backup.restoreFiles(configFolder: configFolder, extensionsFolder: extensionsFolder, setAside: aside)
        for (key, value) in SettingsBackup.filtered(preferences) { defaults.set(value, forKey: key) }
        // Every extension it brings starts off, even one with the same name and scripts
        // as one already on (its other files may differ).
        var enabled = defaults.dictionary(forKey: ExtensionStore.enabledKey) ?? [:]
        for name in backup.extensionNames { enabled[name] = nil }
        defaults.set(enabled, forKey: ExtensionStore.enabledKey)
        return aside
    }

    private static func currentPreferences() -> [String: Any] {
        UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
    }

    private static func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
