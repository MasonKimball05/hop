import HopCore
import SwiftUI

/// How the island works, for setup: the real one drawn small with made-up things in it, and
/// what each part of it is for. It goes through them by itself until you pick one.
struct IslandTour: View {
    enum Part: Int, CaseIterable {
        case beside, open, message, files

        var title: String {
            switch self {
            case .beside: "See what\u{2019}s going on"
            case .open: "Click it to open it"
            case .message: "Know when it\u{2019}s done"
            case .files: "Drag files to it"
            }
        }

        var detail: String {
            switch self {
            case .beside: "A focus session, a song or a download shows beside the camera."
            case .open: "Or scroll down on it. Click elsewhere to close it, or swipe up to tuck it into the notch. Swipe left to bring it back."
            case .message: "Messages drop out of the notch, with a button when there\u{2019}s something to see."
            case .files: "Keep one there to drag out later, convert it, or ask Claude about it."
            }
        }
    }

    static let scale = 0.8, height = 192.0

    @State private var part: Part
    @State private var isPicked = false
    @State private var model: IslandModel
    @Environment(\.accessibilityReduceMotion) private var still

    init(_ part: Part = .beside) {
        _part = State(initialValue: part)
        let model = IslandModel()
        Self.set(model, to: part)
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .top) {
                // Stand-in for the top of the screen.
                LinearGradient(colors: [.blue.opacity(0.7), .purple.opacity(0.6), .orange.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Rectangle().fill(.black.opacity(0.18)).frame(height: model.notch.height * Self.scale)
                IslandView(model: model).scaleEffect(Self.scale, anchor: .top)
            }
            .frame(height: Self.height, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach(Part.allCases, id: \.self) { card($0) }
            }
        }
        .task(id: isPicked) {
            guard !isPicked, !still else { return }
            while true {
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { return }
                // The window, and this with it, is kept after it's closed.
                if WelcomeWindow.isOnScreen { show(Part(rawValue: part.rawValue + 1) ?? .beside) }
            }
        }
    }

    private func card(_ shown: Part) -> some View {
        Button {
            isPicked = true
            show(shown)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(shown.title).font(.system(size: 12, weight: .medium))
                Text(shown.detail).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(10)
            .background(.quaternary.opacity(shown == part ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown == part ? .isSelected : [])
    }

    private func show(_ next: Part) {
        withAnimation(still ? .easeInOut(duration: 0.12) : .spring(response: 0.42, dampingFraction: 0.8)) {
            part = next
            Self.set(model, to: next)
        }
    }

    static func set(_ model: IslandModel, to part: Part) {
        model.activities = [.init(.focus, "Essay", value: "24:10", progress: 0.42)]
        model.isOpen = part == .open
        model.message = part == .message
            ? .init(text: "Made \u{201C}Trip.mp4\u{201D}", symbol: "checkmark.circle.fill", choices: [.init(title: "Show", symbol: "folder") {}]) : nil
        model.drop = part == .files ? .init(files: [URL(filePath: "/Trip.mov")], places: [.keep, .convert, .ask], isNear: true, over: 0) : nil
        model.stage = model.wanted
    }
}
