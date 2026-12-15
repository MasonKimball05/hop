import AppKit
import HopCore
import SwiftUI
import UniformTypeIdentifiers

struct AskView: View {
    @Bindable var model: AskModel
    @FocusState private var fieldFocused: Bool
    @State private var dropTargeted = false
    @AppStorage(Theme.key) private var themeName = Theme.standard.rawValue
    private var theme: Theme { Theme(rawValue: themeName) ?? .standard }
    @AppStorage(Glassiness.key) private var solidity = 0.0
    /// Watched so the custom theme's colours show as soon as they change.
    @AppStorage(Theme.customKey) private var customTheme = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(.primary.opacity(0.08)).frame(height: 1)
            if model.showingHistory {
                historyList
            } else {
                transcript
                inputBar
            }
        }
        .frame(minWidth: 320, minHeight: 300)
        // The theme's colour over the window's material.
        .background(theme.backdrop(solidity: solidity))
        .background(.regularMaterial)
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted, perform: drop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(Label("Drop to ask about it", systemImage: "paperclip").font(.system(size: 14, weight: .medium)))
                    .padding(6)
            }
        }
        .themed(theme)
        .onAppear { fieldFocused = true }
        .onChange(of: model.focusCount) { fieldFocused = true }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            // Room for the close button in the transparent title bar.
            Spacer().frame(width: 52)
            IconTile(symbol: "sparkles", color: .orange, size: 20)
            Text("Ask Claude").font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            if model.isWatching {
                // Kept whole: squeezed by a narrow window it wrapped as "Watchin / g".
                Label("Watching", systemImage: "eye.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer()
            Menu {
                Toggle("Take Notes", isOn: $model.isTakingNotes)
                Button("Make Study Guide", action: model.makeStudyGuide)
                    .disabled(model.messages.isEmpty || model.isRunning)
                Menu("Quiz Me") {
                    Button("On This Conversation") { model.startQuiz(.conversation) }
                        .disabled(!model.messages.contains { $0.role == .claude })
                    if Integrations.isOn(.eclipse) {
                        Button("On the Page in Eclipse") { model.startQuiz(.page(url: nil, title: nil)) }
                    }
                    let notes = model.recentNotes
                    if !notes.isEmpty {
                        Divider()
                        ForEach(notes, id: \.self) { file in
                            Button("On Notes from \(file.deletingPathExtension().lastPathComponent)") { model.startQuiz(.notes(file)) }
                        }
                    }
                    Divider()
                    Button("On a File\u{2026}") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.pdf, .text, .image, .data]
                        if panel.runModal() == .OK, let url = panel.url { model.startQuiz(.file(url)) }
                    }
                }
                .disabled(model.isRunning)
                Divider()
                Button("Open Today\u{2019}s Notes", action: model.openNotes)
            } label: {
                Image(systemName: model.isTakingNotes ? "note.text" : "note")
                    .accessibilityLabel(model.isTakingNotes ? "Study Notes, taking notes" : "Study Notes")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(model.isTakingNotes ? theme.accent : .secondary)
            .help(model.isTakingNotes ? "Taking notes: each answer goes in today\u{2019}s file in Hop Notes" : "Study notes")
            Toggle(isOn: $model.isTutoring) {
                Label("Tutor Mode", systemImage: model.isTutoring ? "graduationcap.fill" : "graduationcap")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .buttonStyle(.hoverGlass)
            .foregroundStyle(model.isTutoring ? theme.accent : .secondary)
            .help(model.isTutoring
                  ? "Tutor mode: Claude guides you and checks your work instead of giving answers. Click to turn off."
                  : "Tutor mode: guide and check my work instead of giving answers")
            Button("Past Conversations", systemImage: "clock.arrow.circlepath", action: model.toggleHistory)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .foregroundStyle(model.showingHistory ? theme.accent : .secondary)
                .help("Past conversations (\u{2318}Y)")
                .keyboardShortcut("y", modifiers: .command)
            Button("New Chat", systemImage: "square.and.pencil", action: model.newChat)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .help("Start over (\u{2318}N)")
                .keyboardShortcut("n", modifiers: .command)
                .disabled(model.messages.isEmpty)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
    }

    // MARK: History

    private var historyList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search past conversations\u{2026}", text: $model.historyQuery)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onKeyPress(.escape) { model.toggleHistory(); return .handled }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()
            if model.history.isEmpty {
                VStack(spacing: 6) {
                    Text(model.historyQuery.isEmpty ? "No past conversations yet" : "Nothing matches")
                        .font(.system(size: 13, weight: .medium))
                    Text("Starting a new chat keeps the old one here, Claude\u{2019}s memory of it included.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.history) { past in
                            HoverRow { VStack(alignment: .leading, spacing: 2) {
                                Text(past.title).font(.system(size: 13)).lineLimit(1)
                                Text("\(past.updated.formatted(.relative(presentation: .named))) \u{00B7} \(past.count) message\(past.count == 1 ? "" : "s")")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6) }
                            .onTapGesture { model.openConversation(past.id) }
                            .contextMenu {
                                Button("Open") { model.openConversation(past.id) }
                                Button("Delete", role: .destructive) { model.deleteConversation(past.id) }
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
        .onAppear { fieldFocused = true }
    }

    // MARK: Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.messages.isEmpty { emptyState }
                    ForEach(model.messages) { message in
                        MessageView(message: message,
                                    isStreaming: model.isRunning && message.id == model.messages.last?.id,
                                    copy: { model.copy(message, markdown: $0) },
                                    paste: { model.paste(message) },
                                    retry: !model.isRunning && message.id == model.retryable?.id ? { model.retry(with: $0) } : nil,
                                    addToDaybook: { model.addToDaybook(message.id, keeping: $0) },
                                    wasAdded: model.wasAdded)
                            .id(message.id)
                    }
                    if isWaiting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(model.isSearching ? "Searching the web\u{2026}" : model.messages.last?.withScreen == true ? "Looking at your screen\u{2026}" : "Thinking\u{2026}")
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Scrolling targets this, so the last line keeps some room above the field.
                    Color.clear.frame(height: 6).id("end")
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)
            }
            .onChange(of: model.messages.last?.text) { scrollToEnd(proxy) }
            .onChange(of: model.messages.count) { scrollToEnd(proxy) }
            .onChange(of: model.isRunning) { scrollToEnd(proxy) }
            .onAppear { scrollToEnd(proxy) }
        }
    }

    /// Waiting for the first words of a reply.
    private var isWaiting: Bool {
        model.isRunning && [.user, .watch].contains(model.messages.last?.role)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo("end", anchor: .bottom)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: "sparkles", color: .orange, size: 40)
                .shadow(color: .orange.opacity(0.3), radius: 8, y: 3)
            Text("Ask about whatever\u{2019}s on your screen")
                .font(.system(size: 16, weight: .semibold))
            if let need = model.need { AskNeedCard(need: need, open: { model.openSetup() }) }
            Text("Each question goes with a screenshot of the display under the mouse, without this window.")
                .foregroundStyle(.secondary)
            // Fills in the question only; nothing goes to Claude until Return.
            FlowLayout(spacing: 6) {
                ForEach(["How do I export this as a PDF?", "What does this error mean?", "Explain what I\u{2019}m looking at"], id: \.self) { idea in
                    Button(idea) {
                        model.draft = idea
                        fieldFocused = true
                    }
                    .buttonStyle(.hoverGlass)
                    .font(.system(size: 12))
                    .background(.primary.opacity(0.06), in: .capsule)
                }
            }
            Text("Working through several questions? Turn on watching (the eye) and Claude follows along as your screen changes.")
                .foregroundStyle(.secondary)
            Text("Type / for commands, like /model and /usage. \(Shortcuts.display(.ask)) shows and hides this window from anywhere.")
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 13))
        .padding(.top, 12)
    }

    // MARK: Input

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.commandMatches.isEmpty { commandList }
            if let area = model.area { areaChip(area) }
            if let file = model.attachedText { fileChip(file) }
            inputRow
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func whileChoosing(_ action: () -> Void) -> KeyPress.Result {
        guard !model.commandMatches.isEmpty else { return .ignored }
        action()
        return .handled
    }

    /// Commands matching what's typed after "/", or the typed command's options.
    private var commandList: some View {
        let matches = model.commandMatches
        // Room for the longest name, up to a point.
        let titleWidth = min(max(78, CGFloat(matches.map(\.title.count).max() ?? 0) * 7.5), 150)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                        HoverRow(selected: index == model.commandSelection, cornerRadius: 7) {
                            HStack(spacing: 10) {
                                Text(match.title)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                    .frame(width: titleWidth, alignment: .leading)
                                Text(match.summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if model.isCurrent(match) {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: Self.commandHeight)
                        }
                        .onTapGesture {
                            model.choose(match)
                            fieldFocused = true
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(match.title), \(match.summary)")
                        .accessibilityAddTraits(index == model.commandSelection ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { model.choose(match) }
                    }
                }
                .padding(5)
            }
            .scrollIndicators(.never)
            .onChange(of: model.commandSelection) {
                guard matches.indices.contains(model.commandSelection) else { return }
                proxy.scrollTo(matches[model.commandSelection].id)
                VoiceOver.announce(matches[model.commandSelection].title)
            }
        }
        // As tall as its rows, up to seven and a bit, so it's clear there are more.
        .frame(height: min(CGFloat(matches.count), 7.5) * (Self.commandHeight + 1) + 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
    }

    private static let commandHeight: CGFloat = 26

    /// The area attached with Ask About Area, going with the next question.
    private func areaChip(_ area: ScreenCapture.Shot) -> some View {
        HStack(spacing: 8) {
            Image(decorative: area.image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 64, maxHeight: 40)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text("\(model.areaName ?? "Area") attached; ask about it, or press Return")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Remove", systemImage: "xmark.circle.fill", action: model.removeArea)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    /// A dropped document, going with the next question.
    private func fileChip(_ file: AskModel.AttachedText) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text("\(file.text.count.formatted()) characters; ask about it, or press Return")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", systemImage: "xmark.circle.fill", action: model.removeArea)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private var canSend: Bool {
        !model.draft.trimmingCharacters(in: .whitespaces).isEmpty || model.area != nil || model.attachedText != nil
    }

    /// Files from Finder, or images dragged out of a browser or Preview.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in model.attach(file: url) }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                Task { @MainActor in model.attach(area: image, name: "Dropped image") }
            }
            return true
        }
        return false
    }

    private var inputRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle(isOn: $model.includeScreen) {
                Label("Send Screenshot", systemImage: model.includeScreen ? "camera.viewfinder" : "camera")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .buttonStyle(.hoverGlass)
            .help(model.includeScreen ? "Sending a screenshot with each question" : "Not sending screenshots")
            .disabled(model.isWatching)

            Button(model.isWatching ? "Stop Watching" : "Watch Screen", systemImage: model.isWatching ? "eye.fill" : "eye",
                   action: model.toggleWatching)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .foregroundStyle(model.isWatching ? Color.orange : .secondary)
                .help(model.isWatching
                      ? "Watching: Claude gets a new screenshot whenever your screen changes. Click to stop."
                      : "Watch: send the screen by itself whenever it changes, for working through several questions")

            Button(model.isListening ? "Stop and Send" : "Ask Out Loud", systemImage: model.isListening ? "mic.fill" : "mic",
                   action: model.toggleListening)
                .labelStyle(.iconOnly)
                .buttonStyle(.hoverGlass)
                .foregroundStyle(model.isListening ? Color.red : .secondary)
                .symbolEffect(.pulse, isActive: model.isListening)
                .help(model.isListening ? "Listening; click to send (or let go of \(Shortcuts.display(.talk)))" : "Ask out loud (or hold \(Shortcuts.display(.talk)) anywhere)")

            // Only there while it's on, as a reminder and a way to turn it off.
            if model.isWebOn {
                Button("Stop Searching the Web", systemImage: "globe") { model.setWeb(false) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.hoverGlass)
                    .foregroundStyle(theme.accent)
                    .help("Claude can search the web in this chat. Click to turn it off.")
            }

            TextField(model.isListening ? "Listening\u{2026}" : model.area != nil ? "Ask about this area\u{2026}" : model.messages.isEmpty ? "Ask about your screen\u{2026}" : "Follow up\u{2026}",
                      text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...6)
                .focused($fieldFocused)
                .onSubmit { model.submit() }
                // While the "/" list is open, the arrows, Tab and Escape work it; otherwise
                // the arrows bring back earlier questions.
                .onKeyPress(.upArrow) { model.commandMatches.isEmpty ? (model.recall(1) ? .handled : .ignored) : whileChoosing { model.moveCommandSelection(-1) } }
                .onKeyPress(.downArrow) { model.commandMatches.isEmpty ? (model.recall(-1) ? .handled : .ignored) : whileChoosing { model.moveCommandSelection(1) } }
                .onKeyPress(.tab) { whileChoosing { model.completeCommand() } }
                .onKeyPress(.escape) {
                    if model.commandMatches.isEmpty { model.close() } else { model.commandsClosed = true }
                    return .handled
                }

            if model.isRunning {
                Button("Stop", systemImage: "stop.circle.fill", action: model.stop)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.hoverGlass)
                    .font(.system(size: 18))
            } else {
                Button("Send", systemImage: "arrow.up.circle.fill") { model.submit() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.hoverGlass)
                    .font(.system(size: 18))
                    .foregroundStyle(canSend ? theme.accent : .secondary)
                    .disabled(!canSend)
            }
        }
    }
}

private struct MessageView: View {
    let message: AskModel.Message
    let isStreaming: Bool
    /// true: copy as Markdown.
    let copy: (Bool) -> Void
    let paste: () -> Void
    /// Answers the question again, with a model or (nil) the one in use. Only on the last answer.
    let retry: ((String?) -> Void)?
    let addToDaybook: ([Deadlines.Item]) -> Void
    let wasAdded: (Deadlines.Item) -> Bool
    @Environment(\.theme) private var theme

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(message.text)
                        .textSelection(.enabled)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(theme.accent.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    if message.withScreen {
                        Label("with screenshot", systemImage: "camera.viewfinder")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .font(.system(size: 13))
        case .claude:
            VStack(alignment: .leading, spacing: 4) {
                MarkdownView(text: message.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                if !isStreaming {
                    HStack(spacing: 12) {
                        Button("Copy", systemImage: "doc.on.doc") { copy(false) }
                        Button("Paste into App", systemImage: "arrow.down.doc") { paste() }
                            .help("Paste this answer as plain text where you were typing (\(Shortcuts.display(.pasteAnswer)) pastes the latest answer from anywhere)")
                        if let retry {
                            Menu {
                                ForEach(SlashCommand.retry.options.dropFirst(), id: \.value) { option in
                                    Button("With \(option.value.capitalized)") { retry(option.value) }
                                }
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                            } primaryAction: {
                                retry(nil)
                            }
                            .menuStyle(.button)
                            .fixedSize()
                            .help("Answer again; hold or click the arrow to pick another Claude for it")
                        }
                    }
                    .buttonStyle(.hoverGlass)
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                }
            }
            .contextMenu {
                Button("Copy") { copy(false) }
                Button("Copy as Markdown") { copy(true) }
                Button("Paste into App", action: paste)
            }
        case .deadlines:
            DeadlinesCard(message: message, add: addToDaybook, wasAdded: wasAdded)
        case .watch, .note:
            HStack(spacing: 6) {
                VStack { Divider() }
                Label(message.text, systemImage: message.role == .watch ? "eye" : message.symbol ?? "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                VStack { Divider() }
            }
        case .error:
            Label { Text(markdown).textSelection(.enabled) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    /// Bold, code and links render; line breaks and list numbering are kept as typed.
    private var markdown: AttributedString {
        (try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.text)
    }
}

/// What to set up before Ask Claude can answer, and the way to it.
private struct AskNeedCard: View {
    let need: SetupState.AskNeed
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Set Up\u{2026}", action: open)
        }
        .padding(10)
        .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var title: String {
        switch need {
        case .claudeCode: "Claude Code isn\u{2019}t installed"
        case .signIn: "Claude Code isn\u{2019}t signed in"
        case .screenRecording: "Claude can\u{2019}t see your screen yet"
        }
    }

    private var detail: String {
        switch need {
        case .claudeCode: "Ask Claude runs through it, so questions can\u{2019}t be answered until it\u{2019}s here."
        case .signIn: "Sign in once in Terminal and Ask Claude can answer."
        case .screenRecording: "Allow Screen Recording so questions can go with a screenshot."
        }
    }
}

/// Due dates read off the screen, to untick any that are wrong before they go to Daybook.
private struct DeadlinesCard: View {
    let message: AskModel.Message
    let add: ([Deadlines.Item]) -> Void
    let wasAdded: (Deadlines.Item) -> Bool
    /// Starts with the ones already in Daybook unticked.
    @State private var skipped: Set<Int>?

    private var items: [Deadlines.Item] { message.deadlines ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.text)
                .font(.system(size: 13))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    Toggle(isOn: Binding(get: { !unticked.contains(index) },
                                         set: { if $0 { skipped = unticked.subtracting([index]) } else { skipped = unticked.union([index]) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13))
                            Text(when(item) + (message.added == nil && wasAdded(item) ? " \u{00B7} already in Daybook" : ""))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(message.added != nil)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if let added = message.added {
                Label("Added \(added) to Daybook", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
            } else {
                let chosen = items.indices.filter { !unticked.contains($0) }.map { items[$0] }
                Button("Add \(chosen.count) to Daybook") { add(chosen) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(chosen.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unticked: Set<Int> {
        skipped ?? Set(items.indices.filter { wasAdded(items[$0]) })
    }

    private func when(_ item: Deadlines.Item) -> String {
        guard let (date, hasTime) = Deadlines.date(item) else { return item.due }
        let day = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return hasTime ? day + " \u{00B7} " + date.formatted(date: .omitted, time: .shortened) : day
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full, for the
/// suggestion chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].indices.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
