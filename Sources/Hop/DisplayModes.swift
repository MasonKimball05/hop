import AppKit
import CoreGraphics

/// A size and refresh rate a display can be used at, through macOS's own public calls.
struct DisplayMode: Hashable, Sendable {
    let width: Int, height: Int
    /// Hertz, or 0 where macOS doesn't say, as with a changing one.
    let rate: Double
    /// Drawn with twice the pixels, so it's sharp.
    let isSharp: Bool

    var size: String { "\(width) \u{00D7} \(height)" + (isSharp ? "" : " (Low Resolution)") }
    var speed: String { rate > 0 ? "\(Int(rate.rounded())) Hz" : "Default" }

    /// One for each size, at the rate nearest `rate`, the largest first. The ones that aren't
    /// sharp are left out when there's a sharp one of that size, or none here is sharp.
    static func sizes(_ all: [DisplayMode], near rate: Double) -> [DisplayMode] {
        var best: [String: DisplayMode] = [:]
        for mode in all {
            let key = "\(mode.width) \(mode.height)"
            guard let old = best[key] else { best[key] = mode; continue }
            if mode.isSharp != old.isSharp ? mode.isSharp : abs(mode.rate - rate) < abs(old.rate - rate) { best[key] = mode }
        }
        return best.values.sorted { ($0.width, $0.height) > ($1.width, $1.height) }
    }

    /// The other rates its size has, the fastest first.
    static func rates(_ all: [DisplayMode], for now: DisplayMode) -> [DisplayMode] {
        Set(all.filter { ($0.width, $0.height, $0.isSharp) == (now.width, now.height, now.isSharp) }).sorted { $0.rate > $1.rate }
    }
}

enum DisplayModes {
    @Sendable static func find(_ display: UInt32) -> (now: DisplayMode, all: [DisplayMode])? {
        guard let now = CGDisplayCopyDisplayMode(display) else { return nil }
        return (DisplayMode(now), Array(Set(list(display).map(DisplayMode.init))))
    }

    private static func list(_ display: UInt32) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }
    }

    /// `isKept` for good; otherwise macOS itself puts it back once Hop isn't running.
    @Sendable static func use(_ mode: DisplayMode, on display: UInt32, isKept: Bool) -> Bool {
        // Of those that look the same, the one with the most pixels.
        guard let real = list(display).filter({ DisplayMode($0) == mode }).max(by: { $0.pixelWidth < $1.pixelWidth }) else { return false }
        var change: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&change) == .success, let change else { return false }
        guard CGConfigureDisplayWithDisplayMode(change, display, real, nil) == .success else {
            CGCancelDisplayConfiguration(change)
            return false
        }
        return CGCompleteDisplayConfiguration(change, isKept ? .permanently : .forAppOnly) == .success
    }
}

private extension DisplayMode {
    init(_ mode: CGDisplayMode) {
        self.init(width: mode.width, height: mode.height, rate: (mode.refreshRate * 100).rounded() / 100, isSharp: mode.pixelWidth > mode.width)
    }
}

/// Asks whether to keep a new size, on every screen, as you may not see the one that changed.
/// Going back happens by itself, whether or not this shows.
@MainActor
final class DisplayTrialPanel {
    private var panels: [NSPanel] = [], ticking: Task<Void, Never>?

    func show(_ what: String, seconds: Int, keep: @escaping () -> Void, back: @escaping () -> Void) {
        hide()
        var fields: [NSTextField] = []
        for screen in NSScreen.screens {
            let words = NSTextField(wrappingLabelWithString: "")
            words.alignment = .center
            fields.append(words)
            let keepIt = ActionButton("Keep", keep), goBack = ActionButton("Go Back", back)
            keepIt.keyEquivalent = ""
            let buttons = NSStackView(views: [goBack, keepIt])
            let title = NSTextField(labelWithString: "Keep \(what)?")
            title.font = .boldSystemFont(ofSize: 15)
            let stack = NSStackView(views: [title, words, buttons])
            (stack.orientation, stack.spacing) = (.vertical, 12)
            stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 140), styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
            (panel.titleVisibility, panel.titlebarAppearsTransparent, panel.level) = (.hidden, true, .screenSaver)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentView = stack
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - 170, y: screen.frame.midY - 70))
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        ticking = Task {
            for left in stride(from: seconds, to: 0, by: -1) {
                for field in fields { field.stringValue = "It goes back in \(left) second\(left == 1 ? "" : "s") unless you keep it." }
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
        }
    }

    func hide() {
        ticking?.cancel()
        for panel in panels { panel.close() }
        panels = []
    }

    private final class ActionButton: NSButton {
        private var act: () -> Void = {}
        convenience init(_ title: String, _ act: @escaping () -> Void) {
            self.init(title: title, target: nil, action: #selector(go))
            (target, self.act) = (self, act)
        }
        @objc private func go() { act() }
    }
}
