import Testing

@testable import AtelierStudio

/// A list of models in words (decision 1495).
struct ModelNameTextTests {
    @Test func aListNamesEachModelInWords() {
        let names = ["claude-code:claude-sonnet-5-5", "codex:gpt-6-astra", "stand-in"]
        #expect(
            names.map { ModelNameText.readable($0, among: names) } == ["Claude Sonnet 5.5", "GPT-6 Astra", "stand-in"])
    }

    /// Two names that read the same keep what tells them apart.
    @Test func twoNamesThatReadTheSameSayWhoseEachIs() {
        let names = ["claude-code:claude-sonnet-5-5", "claude-api:claude-sonnet-5-5", "codex:gpt-6-astra"]
        #expect(
            names.map { ModelNameText.readable($0, among: names) }
                == ["Claude Sonnet 5.5 (claude-code)", "Claude Sonnet 5.5 (claude-api)", "GPT-6 Astra"])
    }
}
