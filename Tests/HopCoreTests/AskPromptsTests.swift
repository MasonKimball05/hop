import Foundation
import Testing
@testable import HopCore

@Suite struct AskPromptsTests {
    private let cards = AskPrompt(name: "cards", prompt: "Make cards")

    @Test func whatIsTypedGoesWhereItSaysOrAtTheEnd() {
        #expect(cards.expanded(nil) == "Make cards" && cards.expanded("cells") == "Make cards\n\ncells")
        let placed = AskPrompt(name: "x", prompt: "Compare {input} with Swift")
        #expect(placed.expanded("Go") == "Compare Go with Swift")
    }

    @Test func parsesAndListsThem() {
        #expect(SlashCommand.parse("/cards") == .unknown("cards"))
        #expect(SlashCommand.parse("/Cards the cell", prompts: [cards]) == .prompt(cards, argument: "the cell"))
        #expect(SlashCommand.parse("/model", prompts: [cards]) == .command(.model, argument: nil))
        let list = SlashCommand.matches("/c", prompts: [cards])
        #expect(list.first?.text == "/cards" && list.contains { $0.command == .clear } && list.first?.needsOption == false)
        // Typed out in full, Hop's own is what Return runs.
        #expect(SlashCommand.matches("/web", prompts: [AskPrompt(name: "website", prompt: "x")]).map(\.text) == ["/web", "/website"])
        #expect(SlashCommand.matches("/cards cells", prompts: [cards]).isEmpty)
    }

    @Test func saysWhyOneCannotBeUsed() {
        let bad = [AskPrompt(name: "", prompt: "x"), AskPrompt(name: "two words", prompt: "x"), AskPrompt(name: "model", prompt: "x"),
                   AskPrompt(name: "new", prompt: "x"), AskPrompt(name: "empty", prompt: " "), AskPrompt(name: "twin", prompt: "x"), AskPrompt(name: "Twin", prompt: "y")]
        #expect(AskPrompts.usable(bad + [cards]) == [cards])
        #expect(AskPrompts.usable(AskPrompts.defaults) == AskPrompts.defaults)
    }

    @Test func comesAlongInABackup() { #expect(SettingsBackup.fileNames.contains(AskPrompts.fileName)) }

    @Test func webSearchIsTheOnlyToolAndOnlyWhenOn() {
        func value(_ args: [String], _ flag: String) -> String? { args.firstIndex(of: flag).map { args[$0 + 1] } }
        let off = ClaudeCLI.arguments(resuming: nil, model: nil), on = ClaudeCLI.arguments(resuming: "abc", model: "opus", tutor: true, web: true)
        #expect(value(off, "--tools") == "" && !off.contains("--allowed-tools"))
        #expect(value(on, "--tools") == "WebSearch" && value(on, "--allowed-tools") == "WebSearch")
        let prompt = value(on, "--system-prompt") ?? ""
        #expect(prompt.contains("WebSearch") && !prompt.contains("you have no tools") && prompt.contains(ClaudeCLI.tutorPrompt))
        #expect(value(off, "--system-prompt")?.contains("you have no tools") == true)
        let line = #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"WebSearch","input":{}}}}"#
        #expect(ClaudeCLI.parse(line: line) == .searching)
        #expect(ClaudeCLI.parse(line: #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text","text":""}}}"#) == nil)
    }
}
