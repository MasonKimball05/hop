import HopCore
import SwiftUI

/// Settings ▸ Ask Claude: your own "/" commands.
struct PromptSettings: View {
    @Bindable var ask: AskModel

    var body: some View {
        Section {
            if let error = ask.promptsError {
                // Saving from here would write over whatever is in the file.
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                Button("Show the File") { NSWorkspace.shared.activateFileViewerSelecting([ask.setup.promptsFolder.appending(path: AskPrompts.fileName)]) }
            } else {
                ForEach(Array(ask.prompts.enumerated()), id: \.offset) { index, prompt in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Text("/").foregroundStyle(.secondary)
                            TextField("Name", text: field(index, \.name), prompt: Text("name"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 180)
                            if let problem = AskPrompts.problem(with: prompt, among: ask.prompts) {
                                Text(problem).font(.system(size: 11)).foregroundStyle(.orange)
                            }
                            Spacer()
                            Button { change { $0.remove(at: index) } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Delete this command")
                                .accessibilityLabel("Delete /\(prompt.name)")
                        }
                        TextField("Prompt", text: field(index, \.prompt), prompt: Text("What to ask Claude"), axis: .vertical)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(2...6)
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            HStack {
                Text("Your / commands")
                Spacer()
                if ask.promptsError == nil {
                    Button { change { $0.append(AskPrompt(name: "", prompt: "")) } } label: {
                        Label("New Command", systemImage: "plus").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain)
                }
            }
        } footer: {
            Text("Type the name after / in Ask Claude to send the prompt. Anything you add after the name goes at its end, or where you put \(AskPrompt.input).")
        }
        .onAppear { ask.loadPrompts() }
    }

    private func field(_ index: Int, _ path: WritableKeyPath<AskPrompt, String>) -> Binding<String> {
        Binding {
            ask.prompts.indices.contains(index) ? ask.prompts[index][keyPath: path] : ""
        } set: { value in
            guard ask.prompts.indices.contains(index), ask.prompts[index][keyPath: path] != value else { return }
            change {
                $0[index][keyPath: path] = value
                // The starters' own descriptions would no longer fit.
                if path == \.prompt { $0[index].summary = nil }
            }
        }
    }

    private func change(_ edit: (inout [AskPrompt]) -> Void) {
        edit(&ask.prompts)
        ask.savePrompts()
    }
}
