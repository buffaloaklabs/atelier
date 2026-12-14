#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Suggest… and Use for… over the made-up suggestion script in a temporary folder, with a stand-in fit checker
    /// (decisions 872 and 873): no model, no network, never the owner's index.
    @MainActor
    struct StudioSuggestionsTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// The small fixture house on `living-rect/good`, `sofa-1` selected, a made-up index installed, and a checker
        /// that says every candidate fits.
        private func openGood() async throws -> (StudioModel, SuggestionStore) {
            let model = StudioModel(house: house, playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = { piece, layout, variant, room, _, preferred in
                PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            return (model, store)
        }

        @Test func suggestIsOffWithoutAnIndex() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            #expect(!model.canSuggest)
            model.openSuggestions()
            #expect(model.suggestionSheet == nil)
        }

        @Test func suggestListsSofasNearTheItemWithTheirFit() async throws {
            let (model, _) = try await openGood()
            #expect(model.canSuggest)
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(!state.candidates.isEmpty)
            #expect(state.candidates.allSatisfy { $0.product.kind == .sofa })
            #expect(state.candidates.allSatisfy { $0.fit != nil })
            #expect(!state.isChecking)
            #expect(state.candidates.contains { $0.product.name == "Harbor & Pine Low Linen Sofa" })
        }

        @Test func aBudgetIsKeptForTheItemAndFilters() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            model.setSuggestionBudget("$2,000")
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(state.budgetProblem == nil)
            #expect(state.candidates.allSatisfy { ($0.product.usdPrice?.amount ?? 0) <= 2000 })
            #expect(state.hidden.overBudget > 0)
            let key = model.suggestionItemKey(state.target)
            #expect(try store.budget(for: key) == Money(amount: 2000, currency: "USD"))
            model.closeSuggestions()
            model.openSuggestions()
            #expect(model.suggestionSheet?.budgetText == "2,000")
            model.setSuggestionBudget("a lot")
            #expect(model.suggestionSheet?.budgetProblem != nil)
            #expect(try store.budget(for: key) == Money(amount: 2000, currency: "USD"))
        }

        @Test func notInterestedHidesTheProduct() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let first = try #require(model.suggestionSheet?.candidates.first)
            model.dismissSuggestion(first.product.id)
            #expect(!(model.suggestionSheet?.candidates.contains { $0.id == first.id } ?? true))
            #expect(try store.dismissed(profileID: nil).contains(first.product.id))
            model.closeSuggestions()
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(!(model.suggestionSheet?.candidates.contains { $0.id == first.id } ?? true))
        }

        @Test func importWithoutListingServicesSaysSo() async throws {
            let (model, _) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let first = try #require(model.suggestionSheet?.candidates.first)
            model.importSuggestion(first.product.id)
            #expect(model.notice != nil)
            #expect(model.listingRows.isEmpty)
        }

        @Test func useForIsOneUndoableStep() async throws {
            let (model, _) = try await openGood()
            let original = try #require(model.session?.layout)
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            model.suggestionPieceSaved(
                piece, target: SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1"))
            let saved = try #require(model.savedSuggestions.first)
            #expect(model.canUseSaved(saved))
            await model.useSaved(saved.id)
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.pieceID == "harbor-sofa")
            #expect(model.session?.undoName == "Choose Piece for sofa-1")
            #expect(model.savedSuggestions.isEmpty)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        @Test func useForWaitsForItsLayout() async throws {
            let (model, _) = try await openGood()
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            model.suggestionPieceSaved(
                piece, target: SuggestionTarget(roomSlug: "living-rect", variant: "no-lamps", itemID: "sofa-1"))
            let saved = try #require(model.savedSuggestions.first)
            #expect(!model.canUseSaved(saved))
            #expect(model.useSavedHelp(saved) == "Open living-rect / no-lamps to use it")
            model.forgetSaved(saved.id)
            #expect(model.savedSuggestions.isEmpty)
        }
    }
#endif
