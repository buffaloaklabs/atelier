#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDevModels
    import AtelierPluginTestSupport
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// A mock catalog plugin installed, run and indexed with the `stand-in` model, then asked for suggestions
    /// (decisions 934 and 935): the whole path from a plugin folder to a suggestion, with no network, no Keychain and no
    /// real model; `ATELIER_DATA_DIR` is a temporary folder.
    struct MockPluginEndToEndTests {
        static func run(_ arguments: [String], data: URL) async throws -> CapturedConsole {
            // Only the stand-in resolves, through the real registry; any other name is refused.
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard name == "stand-in" else {
                        throw ArgumentParser.ValidationError("No model may be made here: \(name)")
                    }
                    return try ModelRegistry.descriptor(named: name)
                })
            let captured = CapturedConsole()
            try await SuggestionsCommand.$photoPause.withValue(.zero) {
                try await SuggestionsCommand.$transport.withValue(StandInTransport()) {
                    try await CommandEnvironment.$current.withValue(environment) {
                        try await SuggestionsCommand.execute(arguments, console: captured.console)
                    }
                }
            }
            return captured
        }

        @Test func theStandInsNameIsTheNameTheIndexKeysOn() {
            #expect(StandInLanguageModel.name == SuggestionJudgmentLine.standInModel)
        }

        @Test func aMockPluginInstallsRunsIndexesAndSuggests() async throws {
            let data = try temporaryDirectory()
            let scratch = try MockCatalogPlugin.temporaryFolder()
            defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
            var mock = MockCatalogPlugin(
                id: "mock-catalog",
                products: [
                    .init(id: "MC-1", name: "Example Mock Sofa"),
                    .init(id: "MC-2", name: "Example Mock Gadget Stand", category: "Gadgets > Misc"),
                ])
            mock.refreshDays = nil
            let summary = try await mock.installAndRun(dataDirectory: data, scratch: scratch)
            #expect(summary.products == 2 && summary.complete)

            let indexed = try await Self.run(
                ["index", "mock-catalog", "--model", "stand-in", "--kind-model", "stand-in"], data: data)
            let text = indexed.outputText
            #expect(text.contains("stand-in model answers with made-up judgments"), "\(text)")
            #expect(text.contains("2 products") && text.contains("1 kinds proposed"), "\(text)")
            #expect(text.contains("Status: finished"), "\(text)")

            // Every judgment is recorded under the stand-in's name, and the ledger holds no entry for the free model.
            let judgments = try SuggestionStore(dataDirectory: data).judgments()
            #expect(!judgments.isEmpty && judgments.values.allSatisfy { $0.model == "stand-in" })
            let ledger = data.appending(path: "evals/ledger.json")
            #expect(!FileManager.default.fileExists(atPath: ledger.path))

            let suggested = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            #expect(suggested.outputText.contains("Example Mock Sofa"), "\(suggested.outputText)")
            #expect(!suggested.outputText.contains("Gadget Stand"), "\(suggested.outputText)")
        }
    }
#endif
