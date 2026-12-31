#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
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

        /// `openGood()` plus a made-up catalog plugin, "Example Lamps", run `daysAgo` days before now and indexed with
        /// the host's stamp, so its products are current or expired as the sheet reads them.
        private func openWithPlugin(
            daysAgo: Int, attribution: String? = "Products from Example Lamps"
        ) async throws -> (StudioModel, SuggestionStore, URL) {
            let (model, store) = try await openGood()
            try await Self.installLamps(in: store, daysAgo: daysAgo, attribution: attribution)
            return (model, store, store.root.deletingLastPathComponent())
        }

        /// Installs the made-up plugin "Example Lamps" beside `store`, run `daysAgo` days before now, and indexes its
        /// products.
        static func installLamps(
            in store: SuggestionStore, daysAgo: Int, attribution: String? = "Products from Example Lamps"
        ) async throws {
            let data = store.root.deletingLastPathComponent()
            var mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
            mock.attribution = attribution
            let ran = Date().addingTimeInterval(-Double(daysAgo) * 86_400)
            let scratch = try temporaryDirectory()
            try await mock.installAndRun(dataDirectory: data, scratch: scratch, at: ran)
            let file = try #require(SourceRegistry.newestCatalogFile(in: store.sourceFolder("example-lamps")))
            let bytes = try Data(contentsOf: file)
            let header = try #require(CatalogReader.read(bytes, expectedSource: "example-lamps").header)
            let source = PluginSource(id: "example-lamps", header: header)
            try store.write(
                products: SuggestionNormalizer.normalize(
                    source.read(bytes).records, source: "example-lamps", into: try store.products(), seenAt: ran,
                    stamp: SourceStamp(fetchedAt: ran, refreshDays: 30, termsVersion: "2026-12-01")))
        }

        private func lampProducts(_ model: StudioModel) -> [SuggestionCandidate] {
            (model.suggestionSheet?.candidates ?? []).filter {
                $0.product.sources.contains { $0.source == "example-lamps" }
            }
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

        /// Next Layout and Next Room reached the window under the sheet, whose fits were then checked in a layout it does
        /// not name (decision 1965).
        @Test func theLayoutStaysWhileSuggestIsUp() async throws {
            let (model, _) = try await openGood()
            #expect(model.canChooseLayout && !model.isPresentingSheet)
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet != nil)
            #expect(model.isPresentingSheet && !model.canChooseLayout && model.sheetBlock(besides: nil) != nil)
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == "good")
            #expect(model.houseChangesWait)
            model.closeSuggestions()
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant != "good")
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
            // The list takes a budget as made before its write has ended (decision 1761).
            await model.waitForChoices()
            #expect(try store.budget(for: key) == Money(amount: 2000, currency: "USD"))
            model.closeSuggestions()
            model.openSuggestions()
            #expect(model.suggestionSheet?.budgetText == "2,000")
            model.setSuggestionBudget("a lot")
            #expect(model.suggestionSheet?.budgetProblem != nil)
            #expect(try store.budget(for: key) == Money(amount: 2000, currency: "USD"))
        }

        /// Refreshes read the index once while the sheet is open, again when its file changes, and let it go after
        /// (decision 1978).
        @Test func refreshesDecodeTheIndexOnce() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            model.setSuggestionFilters(showOffStyle: true)
            await model.waitForSuggestions()
            model.setSuggestionBudget("2000")
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.candidates.isEmpty == false)
            #expect(model.productCache.reads == 1)
            try store.updateProducts { products in
                products.map { product in
                    var product = product
                    product.name += " (Again)"
                    return product
                }
            }
            model.setSuggestionFilters(showOffStyle: false)
            await model.waitForSuggestions()
            #expect(model.productCache.reads == 2)
            #expect(model.suggestionSheet?.candidates.first?.product.name.hasSuffix("(Again)") == true)
            model.closeSuggestions()
            #expect(model.productCache.isEmpty)
        }

        @Test func notInterestedHidesTheProduct() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let first = try #require(model.suggestionSheet?.candidates.first)
            model.dismissSuggestion(first.product.id)
            #expect(!(model.suggestionSheet?.candidates.contains { $0.id == first.id } ?? true))
            await model.waitForChoices()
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

        @Test func aSuggestionShowsItsSourcesCredit() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 1)
            model.openSuggestions()
            await model.waitForSuggestions()
            let lamps = lampProducts(model)
            #expect(!lamps.isEmpty)
            let state = try #require(model.suggestionSheet)
            for candidate in lamps { #expect(state.credits[candidate.product.id] == ["Products from Example Lamps"]) }
            #expect(state.footerCredits == ["Products from Example Lamps"])
            // The made-up feed's products owe no credit.
            let madeUp = state.candidates.filter { $0.product.sources.allSatisfy { $0.source == "made-up" } }
            #expect(!madeUp.isEmpty && madeUp.allSatisfy { state.credits[$0.product.id]?.isEmpty == true })
        }

        /// An old catalog's products stay in the list, marked, under a line naming it (decision 1868).
        @Test func outOfDateProductsAreListedMarkedUnderAWarning() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 35)
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            let lamps = lampProducts(model)
            #expect(!lamps.isEmpty)
            for candidate in lamps {
                #expect(state.outOfDate.contains(candidate.product.id))
                #expect(SuggestionText.price(candidate.product, now: state.now).contains(", last seen "))
            }
            #expect(state.outOfDateLine?.hasPrefix("Example Lamps was last fetched ") == true)
        }

        @Test func aCurrentListHasNoWarning() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 1)
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.outOfDateLine == nil && model.suggestionSheet?.outOfDate.isEmpty == true)
        }

        @Test func aSourceWithNoCreditShowsNone() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 1, attribution: nil)
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(!lampProducts(model).isEmpty)
            #expect(model.suggestionSheet?.footerCredits.isEmpty == true)
        }

        @Test func aPieceSavedFromASuggestionRecordsItsSourceAndTerms() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 1)
            model.openSuggestions()
            await model.waitForSuggestions()
            let candidate = try #require(lampProducts(model).first)
            let registry = SourceRegistry.loadInstalled(store: try #require(model.suggestionStore))
            let origin = try #require(
                SuggestionOrigin.make(from: candidate.product, registry: registry, now: Date()))
            #expect(origin.source == "example-lamps" && origin.termsVersion == "2026-12-01")
            #expect(origin.fetchedAt != nil && origin.expiresAt != nil)
            // The import's row, ended with a piece saved.
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            var row = StudioModel.ListingRow(
                url: URL(string: "https://example.com/p/1")!, name: "x", phase: .placing,
                workFolder: try temporaryDirectory())
            row.target = SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1")
            row.origin = origin
            model.listingRows.insert(row, at: 0)
            model.listingPlacingEnded(row.id, saved: true, piece: piece)
            let stored = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            #expect(stored.suggestedFrom == origin)
            #expect(model.savedSuggestions.first?.source == "example-lamps")
            #expect(model.suggestionCredit(forSource: "example-lamps") == "Products from Example Lamps")
            #expect(model.suggestionOriginWords(of: stored)?.contains("From Example Lamps, terms 2026-12-01") == true)
            #expect(model.suggestionOriginWords(of: stored)?.contains("Products from Example Lamps") == true)
            // The catalog on disk holds it, and an older reader's file would not.
            #expect(try model.pieceCatalog.piece("harbor-sofa")?.suggestedFrom == origin)
        }

        @Test func aPiecesOriginSaysSoWhenItsPluginIsGone() async throws {
            let (model, _, _) = try await openWithPlugin(daysAgo: 1)
            var piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            piece.suggestedFrom = SuggestionOrigin(source: "example-gone", termsVersion: "1")
            #expect(model.suggestionOriginWords(of: piece)?.hasSuffix("This source is no longer installed.") == true)
            piece.suggestedFrom = SuggestionOrigin(source: "made-up")
            #expect(model.suggestionOriginWords(of: piece) == "From a made-up feed")
            piece.suggestedFrom = nil
            #expect(model.suggestionOriginWords(of: piece) == nil)
        }

        @Test func importingASuggestionStampsItsOriginOnTheRow() async throws {
            let (model, _, data) = try await openWithPlugin(daysAgo: 1)
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog"))
            model.listingServices = scripted.services
            model.openSuggestions()
            await model.waitForSuggestions()
            let candidate = try #require(lampProducts(model).first)
            model.importSuggestion(candidate.product.id)
            let row = try #require(model.listingRows.first)
            #expect(model.suggestionSheet == nil)
            #expect(row.target == SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1"))
            #expect(row.origin?.source == "example-lamps" && row.origin?.termsVersion == "2026-12-01")
            #expect(row.origin?.fetchedAt != nil && row.origin?.expiresAt != nil)
            await model.waitForListing()
            _ = data
        }

        @Test func aLongTermsVersionIsCutNotDroppedWhenAnOriginIsMade() throws {
            var product = SuggestionProduct(
                id: "m", sources: [], identifiers: [], name: "Made-up", maker: nil, category: nil,
                kindReading: .kind(.sofa), size: nil, prices: [], pageURL: "https://example.com/p", photoURL: nil)
            product.sources = [
                ProductSourceRef(
                    source: "example-lamps", itemID: "1", fetchedAt: Date(), expiresAt: nil,
                    termsVersion: String(repeating: "v", count: 200))
            ]
            let origin = try #require(
                SuggestionOrigin.make(from: product, registry: SourceRegistry(sources: []), now: Date()))
            #expect(origin.termsVersion?.count == SuggestionOrigin.maximumTermsVersionLength)
            var piece = try #require(smallFixtureHouseCatalogPiece())
            piece.suggestedFrom = origin
            _ = try PieceList(pieces: [piece]).validated()
        }

        private func smallFixtureHouseCatalogPiece() -> Piece? {
            Piece(
                id: "made-up-sofa", name: "Made-up Sofa", kind: .sofa,
                size: ItemSize(width: 2, depth: 0.9, height: 0.8), status: .considering)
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
            #expect(model.useSavedHelp(saved) == "Open \(model.roomName("living-rect")) / no-lamps to use it")
            model.forgetSaved(saved.id)
            #expect(model.savedSuggestions.isEmpty)
        }
    }
#endif
