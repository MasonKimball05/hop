import AppKit
import HopCore
import SwiftUI

/// Notices files being dragged anywhere, so the island can open for them. Needs no
/// permission: macOS passes on the mouse's clicks and drags, though not the keyboard's,
/// and lets any app look at what's being dragged.
@MainActor
final class FileDrags {
    var began: ([URL]) -> Void = { _ in }
    private var monitor: Any?
    /// What's being dragged stays there after it ends, so only a new one counts.
    private var seen = 0
    private var lastLook = 0.0

    func update(_ isOn: Bool) {
        guard isOn != (monitor != nil) else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isOn else { return }
        seen = NSPasteboard(name: .drag).changeCount
        // Only for drags that start in other apps; Hop's own don't open it until they reach it.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            let isDown = event.type == .leftMouseDown, time = event.timestamp
            MainActor.assumeIsolated { self?.mouse(isDown: isDown, at: time) }
        }
    }

    private func mouse(isDown: Bool, at time: Double) {
        let board = NSPasteboard(name: .drag)
        if isDown {
            seen = board.changeCount
            return
        }
        guard time - lastLook > 0.05 else { return }
        lastLook = time
        // Selecting text and moving windows are drags too, with nothing new here; and what
        // is new may take a moment to be put in.
        guard board.changeCount != seen, board.types?.isEmpty == false else { return }
        seen = board.changeCount
        let files = FileCatcher.files(on: board)
        if !files.isEmpty { began(files) }
    }
}

/// Behind the island's drawing: takes the files dropped on it.
final class FileCatcher: NSView {
    var entered: ([URL]) -> Bool = { _ in false }
    var moved: () -> Bool = { false }
    var dropped: ([URL]) -> Bool = { _ in false }
    private var isTaking = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    static func files(on board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        // Not one of its own on its way out: the Files page is open then.
        isTaking = entered(Self.files(on: sender.draggingPasteboard))
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isTaking, moved() else { return [] }
        // Files stay where they are. Some apps only allow a copy, others only a link.
        let allowed = sender.draggingSourceOperationMask
        return allowed.contains(.copy) ? .copy : allowed.contains(.link) ? .link : allowed.contains(.generic) ? .generic : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isTaking && dropped(Self.files(on: sender.draggingPasteboard))
    }
}

/// One of the places to let go of a file.
struct IslandDropPlace: View {
    let place: Shelf.Drop
    let files: [URL]
    let isOver: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: place.symbol).font(.system(size: 20, weight: .medium)).frame(height: 26)
            Text(place.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            if place == .keep {
                Text(Shelf.name(files)).font(.system(size: 10)).opacity(0.7).lineLimit(1).truncationMode(.middle)
            }
        }
        .foregroundStyle(isOver ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary.opacity(0.85)))
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isOver ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if !isOver {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .animation(.easeOut(duration: 0.12), value: isOver)
    }
}

extension Shelf.Drop {
    var title: String {
        switch self {
        case .keep: "Keep Here"
        case .convert: "Convert"
        case .ask: "Ask Claude"
        case .send: "To Mini PC"
        }
    }

    var symbol: String {
        switch self {
        case .keep: "tray.and.arrow.down"
        case .convert: "arrow.triangle.2.circlepath"
        case .ask: "sparkles"
        case .send: "server.rack"
        }
    }
}

/// The files kept, to drag out again.
struct IslandShelf: View {
    let model: IslandModel
    let shelf: ShelfStore

    var body: some View {
        Group {
            if shelf.files.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: "tray").font(.system(size: 22)).foregroundStyle(.secondary)
                    Text("Nothing kept here").font(.system(size: 14, weight: .semibold))
                    Text("Drag files onto the island to have them at hand. They stay where they are.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) { others }.frame(height: 32)
                }
                .frame(maxWidth: .infinity).frame(height: 136)
            } else {
                VStack(spacing: Island.cardGap) {
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Island.cardGap), count: Island.shelfColumns), spacing: Island.cardGap) {
                            ForEach(shelf.files, id: \.self) { IslandFile(model: model, shelf: shelf, file: $0) }
                        }
                    }
                    .scrollDisabled(shelf.files.count <= Island.shelfColumns * Island.shelfRows)
                    HStack {
                        Text("Drag a file out to use it").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Spacer()
                        others.fixedSize()
                        IslandButton(title: "Clear") { shelf.clear() }.fixedSize()
                    }
                    .frame(height: 32)
                }
                .padding(.bottom, 16)
            }
        }
        .task { shelf.look() }
    }

    private var others: some View {
        ForEach(model.tools.filter { $0.parent == .files }) { tool in
            IslandButton(title: tool.title + "\u{2026}") { model.choose(tool) }
                .contextMenu { Button(model.shortcuts[tool] == nil ? "Set Shortcut\u{2026}" : "Change Shortcut\u{2026}") { model.close(); model.setShortcut(tool) } }
        }
    }
}

private struct IslandFile: View {
    let model: IslandModel
    let shelf: ShelfStore
    let file: URL
    @State private var isPointed = false

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 38, height: 38)
            Text(file.lastPathComponent).font(.system(size: 10.5)).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity).frame(height: Island.fileHeight)
        .background(.white.opacity(isPointed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isPointed {
                Button { shelf.remove(file) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Take Off the Shelf")
                .accessibilityLabel("Take Off the Shelf")
            }
        }
        .contentShape(Rectangle())
        .onHover { isPointed = $0 }
        .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider(object: file as NSURL) }
        .onTapGesture { open() }
        .help(file.lastPathComponent)
        .contextMenu {
            Button("Open") { open() }
            if MediaPlayerApp.offers(file) { Button("Play in Media Player") { model.close(); MediaPlayerApp.play(file) } }
            Button("Show in Finder") { model.close(); NSWorkspace.shared.activateFileViewerSelecting([file]) }
            if FileConversion.kind(of: file) != nil { Button("Convert\u{2026}") { model.close(); model.received(.convert, [file]) } }
            if FileAttachment.canRead(file) { Button("Ask Claude About It") { model.close(); model.received(.ask, [file]) } }
            Divider()
            Button("Take Off the Shelf") { shelf.remove(file) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func open() {
        model.close()
        NSWorkspace.shared.open(file)
    }
}
