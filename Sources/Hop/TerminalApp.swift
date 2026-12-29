import AppKit
import HopCore

/// Where "Open in Terminal" goes. Chosen in Settings; otherwise WezTerm when it's here, else Terminal.
@MainActor
enum TerminalApp: String, CaseIterable {
    case wezterm, umbra, terminal

    nonisolated static let key = "terminalApp"
    private static let weztermTool = "/Applications/WezTerm.app/Contents/MacOS/wezterm"

    var name: String {
        switch self {
        case .wezterm: "WezTerm"
        case .umbra: "Umbra"
        case .terminal: "Terminal"
        }
    }

    var isHere: Bool {
        switch self {
        case .wezterm: FileManager.default.isExecutableFile(atPath: Self.weztermTool)
        case .umbra: Integrations.isOn(.umbra)
        case .terminal: true
        }
    }

    /// One that's gone since you chose it gives way to the usual one.
    static func current(chosen: String? = UserDefaults.standard.string(forKey: key), isHere: (TerminalApp) -> Bool = { $0.isHere }) -> TerminalApp {
        if let app = chosen.flatMap(TerminalApp.init), isHere(app) { return app }
        return isHere(.wezterm) ? .wezterm : .terminal
    }

    func open(_ folder: URL) {
        switch self {
        // Opens a window in the running WezTerm, or starts it.
        case .wezterm: Task { _ = try? await Shell.run(Self.weztermTool, ["start", "--cwd", folder.path]) }
        case .umbra: LauncherModel.openInUmbra(Umbra.link(folder: folder))
        case .terminal:
            NSWorkspace.shared.open([folder], withApplicationAt: URL(filePath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
