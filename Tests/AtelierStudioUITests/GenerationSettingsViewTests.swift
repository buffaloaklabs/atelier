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

        /// Only a plain launch's Settings reads or writes the owner's choice of model for photo instructions; a pane
        /// given no setting keeps none (decision 1336).
        @MainActor @Test func onlyAPlainLaunchKeepsTheOwnersInstructionModel() throws {
            func keeps(_ arguments: [String]) throws -> Bool {
                StudioLaunch.photoInstructionSetting(for: try StudioLaunchOptions.parse(["app"] + arguments))
                    .keepsChoice
            }
            let fixtures = ["--fixture-house", "build/studio-house"]
            #expect(try keeps([]))
            #expect(try !keeps(["--house", "/made-up/house"]))
            #expect(try !keeps(["--screenshot", "/made-up/a.png"]))
            #expect(try !keeps(fixtures + ["--listing-script", "/made-up/script.json"]))
            #expect(try !keeps(fixtures + ["--generation-settings"]))
            let pane = GenerationSettingsView(
                dataDirectory: URL(fileURLWithPath: "/made-up/data"), spending: nil, secrets: InMemorySecretStore(),
                boardLocation: HouseBoardLocation(defaults: StudioLaunch.scriptedSettings()),
                instructionModels: ["made-up-a"])
            #expect(!pane.instructionSetting.keepsChoice && !pane.styleJudgeSetting.keepsChoice)
            #expect(pane.editParserSetting.chosenModel(among: ["made-up-a"]) == nil)
        }

        /// The photo instructions' model and the designer conversation's are kept apart: choosing or clearing one leaves
        /// the other (decisions 1214 and 1335).
        @Test func theTwoModelChoicesAreKeptApart() throws {
            let name = "atelier-two-models-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let instructions = PhotoInstructionSetting(defaults: defaults)
            let parser = EditParserSetting(defaults: defaults)
            let models = ["made-up-a", "made-up-b"]
            instructions.choose("made-up-b")
            #expect(parser.chosenModel(among: models) == nil)
            parser.choose("made-up-a")
            #expect(instructions.chosenModel(among: models) == "made-up-b")
            instructions.turnOff()
            #expect(parser.chosenModel(among: models) == "made-up-a")
            parser.clear()
            #expect(instructions.isOff)
        }

        /// A command line that does not parse opens no house, and its Settings window keeps no choice (decision 1336).
        @MainActor @Test func aCommandLineThatDoesNotParseKeepsNoInstructionModel() {
            let launch = StudioLaunch(arguments: ["app", "--listing-stop", "made-up"])
            #expect(launch.failure != nil && launch.model == nil)
            #expect(!launch.photoInstructionSetting.keepsChoice)
            #expect(!launch.keepsEditParserChoice)
        }

        @Test func aSavedKeyIsSeenWhenSettingsOpens() throws {
            let store = InMemorySecretStore.withMadeUpKey()
            let key = SecretKeyDraft(account: .tripo, store: store)
            #expect(key.isSaved && key.status == "A key is saved in this Mac's Keychain.")
            #expect(store.readCount == 0)
        }
    }
#endif
