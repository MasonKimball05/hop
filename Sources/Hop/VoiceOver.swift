import AppKit

/// Spoken feedback for VoiceOver users, where focus stays in a text field while the
/// arrow keys move through results (the launcher), so VoiceOver wouldn't otherwise
/// say what's selected.
@MainActor
enum VoiceOver {
    static func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
        NSAccessibility.post(element: NSApp.keyWindow ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
