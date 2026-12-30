#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioModels

    /// `StudioLookMatcher` (decision 2114) over a scripted model and a ledger in a temporary folder.
    final class StudioLookMatcherTests {
        private struct Boom: Error {}
        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "ledger.json") }

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func matcher(_ model: ScriptedLanguageModel) -> StudioLookMatcher {
            StudioLookMatcher(
                budget: StudioCallBudget(
                    ledgerURL: ledgerURL, launchCap: 10,
                    descriptor: { name in
                        guard name == "scripted" else { throw Boom() }
                        return ModelDescriptor(name: name, billing: .subscription, concurrency: 1, make: { model })
                    }, modelNames: ["scripted"]))
        }

        private func request(_ model: String?) -> LookMatchRequest {
            let product = SuggestionProduct(
                id: "made-up:1", sources: [], identifiers: [], name: "Made-Up Fern Sofa", maker: nil, category: nil,
                kindReading: .kind(.sofa), size: nil, prices: [], pageURL: "https://shop.example.com/fern",
                photoURL: nil)
            return LookMatchRequest(
                words: "greener", current: "Harbor Sofa",
                candidates: [
                    SuggestionCandidate(
                        product: product, judgment: nil, sizeCloseness: 1, swapped: false, style: .unjudged,
                        tasteMatches: [], score: 1)
                ], chosenModel: model)
        }

        @Test func theChosenModelIsAskedOnceAndCounted() async throws {
            let model = ScriptedLanguageModel(responses: [
                #"{"matches": [{"product": "p1", "quality": "close", "misses": "not green"}]}"#
            ])
            let matches = await matcher(model).match(request("scripted"))
            #expect(matches == [LookMatch(productID: "made-up:1", quality: .close, misses: "not green")])
            #expect(try await BudgetLedger(url: ledgerURL, cap: nil).entries.count == 1)
        }

        @Test(arguments: [nil, "gone"]) func withNoModelChosenNothingIsAsked(_ name: String?) async throws {
            let model = ScriptedLanguageModel(responses: [])
            #expect(await matcher(model).match(request(name)) == nil)
            #expect(model.requests.isEmpty)
        }
    }
#endif
