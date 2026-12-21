#if os(macOS)
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Settings > Generation's cap, saved to a temporary data directory, and its key row over an
    /// `InMemorySecretStore`, never the Keychain (decision 451).
    struct GenerationSettingsViewTests {
        @Test func capEditWritesTheFile() throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            var draft = GenerationSettingsDraft(GenerationSettings())
            draft.cap = "$25.50"
            #expect(draft.save(to: directory) == nil)
            let read = try GenerationSettings.read(dataDirectory: directory)
            #expect(read.monthlyCapUSD == Decimal(string: "25.5"))
            #expect(GenerationSettingsDraft(read).cap == "25.5")
        }

        @Test func refusesACapThatDoesNotRead() throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            var draft = GenerationSettingsDraft(GenerationSettings())
            draft.cap = "lots"
            #expect(draft.save(to: directory) == "The monthly cap must be a number of dollars.")
            draft.cap = "2000"
            #expect(draft.save(to: directory) == "The monthly cap must be from $0 to $1,000.")
            #expect(!FileManager.default.fileExists(atPath: GenerationSettings.url(dataDirectory: directory).path))
        }

        @Test func aKeyIsSavedReplacedAndRemovedWithoutBeingShown() throws {
            let store = InMemorySecretStore()
            var key = SecretKeyDraft(account: .tripo, store: store)
            #expect(!key.isSaved && key.status == "No key is saved.")
            #expect(!key.canSave)
            key.entry = " made-up-key\n"
            key.save(to: store)
            #expect(key.isSaved && key.entry.isEmpty && key.problem == nil)
            #expect(!key.status.contains("made-up"))
            #expect(try store.secret(for: .tripo) == "made-up-key")
            key.entry = "made-up-replacement"
            key.save(to: store)
            #expect(try store.secret(for: .tripo) == "made-up-replacement")
            key.remove(from: store)
            #expect(!key.isSaved && !store.hasSecret(for: .tripo))
        }

        /// The photo instructions' picker shows the model used, Off, or nothing for a stored model no longer offered
        /// (decision 1335).
        @Test func theInstructionPickerShowsWhatIsUsed() throws {
            let suite = "GenerationSettingsViewTests-\(UUID().uuidString)"
            defer { UserDefaults().removePersistentDomain(forName: suite) }
            let setting = PhotoInstructionSetting(defaults: try #require(UserDefaults(suiteName: suite)))
            let models = ["made-up-a", "made-up-b"]
            #expect(GenerationSettingsView.shownInstructionModel(setting, among: models) == "made-up-a")
            setting.choose("made-up-b")
            #expect(GenerationSettingsView.shownInstructionModel(setting, among: models) == "made-up-b")
            setting.turnOff()
            #expect(GenerationSettingsView.shownInstructionModel(setting, among: models) == "off")
            setting.choose("made-up-gone")
            #expect(GenerationSettingsView.shownInstructionModel(setting, among: models).isEmpty)
        }

        @Test func aSavedKeyIsSeenWhenSettingsOpens() throws {
            let store = InMemorySecretStore.withMadeUpKey()
            let key = SecretKeyDraft(account: .tripo, store: store)
            #expect(key.isSaved && key.status == "A key is saved in this Mac's Keychain.")
            #expect(store.readCount == 0)
        }
    }
#endif
