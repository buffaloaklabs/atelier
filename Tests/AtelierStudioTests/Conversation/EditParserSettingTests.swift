import Foundation
import Testing

@testable import AtelierStudio

/// The owner's chosen model for reading requests (decision 1212), over a throwaway suite of defaults.
struct EditParserSettingTests {
    @Test func noDefaultsHoldsNoChoice() {
        EditParserSetting.none.choose("made-up-model")
        #expect(EditParserSetting.none.chosenModel(among: ["made-up-model"]) == nil)
    }

    @Test func aChoiceNotOfferedIsNotChosen() throws {
        let suite = "EditParserSettingTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let setting = EditParserSetting(defaults: defaults)
        #expect(setting.chosenModel(among: ["made-up-model"]) == nil)
        setting.choose("made-up-model")
        #expect(defaults.string(forKey: "editParserModel") == "made-up-model")
        #expect(setting.chosenModel(among: ["another-model", "made-up-model"]) == "made-up-model")
        #expect(setting.chosenModel(among: ["another-model"]) == nil)
        setting.clear()
        #expect(setting.chosenModel(among: ["made-up-model"]) == nil)
    }
}
