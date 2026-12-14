import Testing
@testable import HopCore

@Suite struct SlashCommandTests {
    private func titles(_ draft: String) -> [String] { SlashCommand.matches(draft).map(\.title) }

    @Test func slashShowsEverythingAndTypingNarrowsIt() {
        #expect(titles("/").count == SlashCommand.allCases.count)
        #expect(titles("/mod") == ["/model"])
        #expect(titles("/MOD") == ["/model"])
        #expect(titles("/c") == ["/clear", "/compact", "/context", "/copy", "/config", "/usage", "/resume", "/help"]) // the last three by /cost, /continue, /commands
        #expect(titles("/cost") == ["/usage"])
        #expect(titles("/zzz").isEmpty)
        #expect(titles("what is /model").isEmpty && titles("").isEmpty)
    }

    @Test func aCommandWithOptionsListsThem() {
        #expect(titles("/model ") == ["default", "sonnet", "haiku", "opus", "fable"])
        #expect(titles("/model o") == ["opus"])
        #expect(SlashCommand.matches("/model o").first?.text == "/model opus")
        #expect(titles("/retry ") == ["same", "sonnet", "haiku", "opus", "fable"])
        #expect(titles("/effort m") == ["medium", "max"])
        #expect(titles("/clear ").isEmpty && titles("/compact the maths").isEmpty)
        #expect(SlashCommand.matches("/model").first?.needsOption == true)
        #expect(SlashCommand.matches("/clear").first?.needsOption == false)
    }

    @Test func readsCommandsButNotQuestions() {
        #expect(SlashCommand.parse("/model opus") == .command(.model, argument: "opus"))
        #expect(SlashCommand.parse(" /New ") == .command(.clear, argument: nil))
        #expect(SlashCommand.parse("/compact keep the\nformulas") == .command(.compact, argument: "keep the\nformulas"))
        #expect(SlashCommand.parse("/vim") == .unknown("vim"))
        for question in ["/etc/hosts has two entries, why?", "What does /model do?", "/", "/ what", "1/2"] {
            #expect(SlashCommand.parse(question) == nil, "\(question)")
        }
    }

    @Test func namesAndAliasesAreAllDifferent() {
        let names = SlashCommand.allCases.flatMap { [$0.rawValue] + $0.aliases }
        #expect(Set(names).count == names.count)
    }

    @Test func modelNamesCannotBeOptionsForTheCLI() {
        for name in ["opus", "claude-opus-5-5", "claude-opus-4-8[1m]"] { #expect(SlashCommand.isModelName(name)) }
        for name in ["--tools", "-p", "a b", ""] { #expect(!SlashCommand.isModelName(name)) }
        #expect(ClaudeCLI.arguments(resuming: nil, model: "opus", effort: "low").suffix(4) == ["--model", "opus", "--effort", "low"])
        #expect(!ClaudeCLI.arguments(resuming: nil, model: nil).contains("--effort"))
    }
}
