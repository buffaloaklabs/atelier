import AtelierStudio
import Foundation
import Testing

/// The model that reads photo instructions, as Settings chose it (decision 1333): the first model that can see until
/// the owner picks one, and Off remembered.
final class PhotoInstructionSettingTests {
    private let suite = "PhotoInstructionSettingTests-\(UUID().uuidString)"

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func setting() throws -> PhotoInstructionSetting {
        PhotoInstructionSetting(defaults: try #require(UserDefaults(suiteName: suite)))
    }

    @Test func theFirstSeeingModelIsTheDefault() throws {
        let models = ["claude-code:claude-sonnet-5-5", "codex"]
        let setting = try setting()
        #expect(setting.storedModel == nil)
        #expect(!setting.isOff)
        #expect(setting.chosenModel(among: models) == models[0])
        #expect(setting.chosenModel(among: []) == nil)
        setting.choose("codex")
        #expect(setting.chosenModel(among: models) == "codex")
        setting.clear()
        #expect(setting.chosenModel(among: models) == models[0])
    }

    @Test func offIsRememberedAndChoosesNoModel() throws {
        try setting().turnOff()
        let later = try setting()
        #expect(later.isOff)
        #expect(later.storedModel == PhotoInstructionSetting.offValue)
        #expect(later.chosenModel(among: ["codex"]) == nil)
        #expect(later.unusableChoice(among: ["codex"]) == nil)
        later.choose("codex")
        #expect(!later.isOff)
        #expect(later.chosenModel(among: ["codex"]) == "codex")
    }

    /// A stored model no longer offered, such as one that cannot see, reads nothing and says why.
    @Test func aChoiceNotOfferedChoosesNoModel() throws {
        let setting = try setting()
        setting.choose("text-only")
        #expect(setting.chosenModel(among: ["codex"]) == nil)
        #expect(setting.unusableChoice(among: ["codex"])?.contains("text-only") == true)
    }

    /// No defaults holds no choice and keeps none, so a launch from the command line or a test never calls a model.
    @Test func noDefaultsNeverChooses() {
        let setting = PhotoInstructionSetting.none
        #expect(setting.chosenModel(among: ["codex"]) == nil)
        setting.turnOff()
        #expect(!setting.isOff)
    }

    /// A choice no longer offered is named in words in each setting's sentence, and stored as it was (decision 1495).
    @Test func anUnusableChoiceIsNamedInWords() throws {
        let suite = "PhotoInstructionSettingTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let name = "claude-code:claude-sonnet-5-5"
        PhotoInstructionSetting(defaults: defaults).choose(name)
        PieceStyleJudgeSetting(defaults: defaults).choose(name)
        EditParserSetting(defaults: defaults).choose(name)
        let sentences = [
            PhotoInstructionSetting(defaults: defaults).unusableChoice(among: ["codex"]),
            PieceStyleJudgeSetting(defaults: defaults).unusableChoice(among: ["codex"]),
            EditParserSetting(defaults: defaults).unusableChoice(among: ["codex"]),
        ]
        #expect(sentences.allSatisfy { $0?.hasPrefix("Claude Sonnet 5.5 ") == true }, "\(sentences)")
        #expect(PhotoInstructionSetting(defaults: defaults).storedModel == name)
        #expect(PieceStyleJudgeSetting(defaults: defaults).storedModel == name)
    }
}
