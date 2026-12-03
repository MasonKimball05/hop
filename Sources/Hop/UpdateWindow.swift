import AppKit
import HopCore
import SwiftUI

/// What the update window shows: the new version, what changed, and where the install
/// is up to.
@MainActor
@Observable
final class UpdateModel {
    enum State: Equatable {
        case available
        case installing
        case failed(String)
    }

    let release: Updates.Release
    let changes: [String]
    /// Why this copy can't install it itself (then the window offers the release page).
    let problem: String?
    var state = State.available

    @ObservationIgnored var install: () -> Void = {}
    @ObservationIgnored var later: () -> Void = {}
    @ObservationIgnored var skip: () -> Void = {}

    init(release: Updates.Release, problem: String?) {
        self.release = release
        self.changes = Updates.changes(from: release.notes)
        self.problem = problem
    }

    func openReleasePage() { NSWorkspace.shared.open(release.pageURL) }
}

final class UpdateWindow: NSWindow {
    init(model: UpdateModel) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        contentViewController = NSHostingController(rootView: UpdateView(model: model))
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        level = .floating
        center()
    }
}

private struct UpdateView: View {
    let model: UpdateModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "hare.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .shadow(color: .orange.opacity(0.3), radius: 8, y: 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hop \(model.release.version) is available")
                        .font(.system(size: 17, weight: .semibold))
                    Text("You have \(Build.version)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            if !model.changes.isEmpty { changes }

            if let problem = model.problem {
                Label(problem, systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(24)
        .padding(.top, 6)
        .frame(width: 420)
        .background(.regularMaterial)
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("WHAT\u{2019}S NEW")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                Spacer()
                Button("Release Notes", action: model.openReleasePage)
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(model.changes.enumerated()), id: \.offset) { _, change in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(.orange.gradient).frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                            Text(change)
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(maxHeight: 160)
            .fixedSize(horizontal: false, vertical: true)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder private var footer: some View {
        switch model.state {
        case .available:
            HStack {
                Button("Skip This Version", action: model.skip)
                    .buttonStyle(.hoverGlass)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Later", action: model.later)
                    .keyboardShortcut(.cancelAction)
                if model.problem == nil {
                    Button("Install and Relaunch", action: model.install)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Open Release Page", action: model.openReleasePage)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        case .installing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Downloading and checking Hop \(model.release.version)\u{2026} Hop relaunches when it\u{2019}s ready.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Close", action: model.later)
                        .keyboardShortcut(.cancelAction)
                    Button("Open Release Page", action: model.openReleasePage)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
        }
    }
}
