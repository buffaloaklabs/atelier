#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Suggest…'s size-unknown section and Read Size from Page (decisions 980 to 984), over the made-up suggestion
    /// script in a temporary folder and made-up pages through a stand-in loader: no network, no model, never the
    /// owner's index.
    @MainActor
    struct StudioSizeFromPageTests {
        /// A loader that hands out a made-up page and remembers every address it was asked for.
        final class RecordingPageLoader: ProductPageLoading {
            let result: Result<ProductPage, PageLoadError>
            let asked = Mutex<[URL]>([])

            init(_ result: Result<ProductPage, PageLoadError>) {
                self.result = result
            }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                asked.withLock { $0.append(url) }
                return try result.get()
            }
        }

        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        static func page(_ name: String) throws -> ProductPage {
            try JSONDecoder().decode(
                ProductPage.self,
                from: Data(contentsOf: repoRoot.appending(path: "Fixtures/listings/pages/\(name).page.json")))
        }

        /// The small fixture house on `living-rect/good`, `sofa-1` selected, the made-up index installed with an
        /// affiliate link on `MU-0102`, listing services whose page loader is `loader`, and Suggest… open.
        private func open(
            _ loader: RecordingPageLoader
        ) async throws -> (StudioModel, SuggestionStore) {
            let model = StudioModel(house: house, playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            try store.updateProducts { products in
                products.map { product in
                    var product = product
                    if product.sources.first?.itemID == "MU-0102" {
                        product.affiliateURL = "https://track.example.com/made-up/MU-0102"
                    }
                    return product
                }
            }
            model.suggestionStore = store
            model.pieceFitChecker = { piece, layout, variant, room, _, preferred in
                PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            var services = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/product-group.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            services.pageLoader = loader
            model.listingServices = services
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            return (model, store)
        }

        private func unknown(_ model: StudioModel, item: String) throws -> SuggestionCandidate {
            try #require(
                model.suggestionSheet?.sizeUnknown.first { $0.product.sources.first?.itemID == item })
        }

        @Test func sizeUnknownProductsAreListedApartAndSizedOnesKeepTheirPlace() async throws {
            let (model, _) = try await open(RecordingPageLoader(.success(try Self.page("product-group"))))
            let state = try #require(model.suggestionSheet)
            #expect(!state.showsSizeUnknown)
            #expect(state.hidden.sizeUnknown == state.sizeUnknown.count)
            let unknownItems = Set(state.sizeUnknown.compactMap { $0.product.sources.first?.itemID })
            #expect(unknownItems.isSuperset(of: ["MU-0006", "MU-0102", "MU-0103"]))
            #expect(state.sizeUnknown.allSatisfy { $0.fit == nil })
            #expect(!state.candidates.contains { unknownItems.contains($0.product.sources.first?.itemID ?? "") })
            // The made-up product sized from its page earlier is matched by it, and says so.
            let fromPage = try #require(state.candidates.first { $0.product.sources.first?.itemID == "MU-0101" })
            #expect(fromPage.pageSize != nil && fromPage.product.size?.readFrom == .page)
            #expect(SuggestionText.pageSize(fromPage)?.hasPrefix("Size read from its page") == true)
            model.setSizeUnknownShown(true)
            #expect(model.suggestionSheet?.showsSizeUnknown == true)
        }

        @Test func readSizeFromPageKeepsTheSizeAndChecksTheProduct() async throws {
            let loader = RecordingPageLoader(.success(try Self.page("product-group")))
            let (model, store) = try await open(loader)
            let candidate = try unknown(model, item: "MU-0102")
            #expect(model.canReadSize(candidate.product.id))
            #expect(model.readSuggestionSize(candidate.product.id))
            #expect(model.sizeReads[candidate.product.id]?.isReading == true)
            #expect(!model.canReadSize(candidate.product.id))
            await model.waitForSizeReads()
            await model.waitForSuggestions()
            // The product's page, never its affiliate link.
            #expect(loader.asked.withLock { $0 } == [URL(string: candidate.product.pageURL)])
            let record = try #require(try store.pageSizes().first { $0.itemID == "MU-0102" })
            #expect(record.source == "made-up" && record.pageURL == candidate.product.pageURL)
            #expect(abs(record.width - 90 * 0.0254) < 1e-9 && abs(record.depth - 38 * 0.0254) < 1e-9)
            #expect(model.sizeReads[candidate.product.id] == nil)
            let state = try #require(model.suggestionSheet)
            #expect(!state.sizeUnknown.contains { $0.product.id == candidate.product.id })
            #expect(state.sizeReadMessage?.hasPrefix("Read ") == true)
            #expect(state.sizeReadMessage?.contains(candidate.product.name) == true)
            // Within the tolerances it is listed, checked, with where its size came from.
            if let listed = state.candidates.first(where: { $0.product.id == candidate.product.id }) {
                #expect(listed.pageSize == record && listed.fit != nil)
            } else {
                #expect(state.hidden.sizeMismatch > 0)
            }
        }

        @Test func aPageWithNoSizeFailsAndTheProductStaysUnknown() async throws {
            var page = try Self.page("product-group")
            page.detailsText = nil
            let (model, store) = try await open(RecordingPageLoader(.success(page)))
            let candidate = try unknown(model, item: "MU-0103")
            model.readSuggestionSize(candidate.product.id)
            await model.waitForSizeReads()
            #expect(model.sizeReads[candidate.product.id]?.status == SuggestionSizeRead.noSize)
            #expect(model.sizeReads[candidate.product.id]?.isFailed == true)
            #expect(try store.pageSizes().allSatisfy { $0.itemID != "MU-0103" })
            #expect(model.suggestionSheet?.sizeUnknown.contains { $0.product.id == candidate.product.id } == true)
            // Try Again is offered.
            #expect(model.canReadSize(candidate.product.id))
        }

        @Test func aBlockedPageFailsInAnImportRowsWords() async throws {
            let (model, _) = try await open(
                RecordingPageLoader(.failure(.blocked(site: "shop.example.com", status: 403))))
            let candidate = try unknown(model, item: "MU-0102")
            model.readSuggestionSize(candidate.product.id)
            await model.waitForSizeReads()
            guard case .failed(let hint, let reason)? = model.sizeReads[candidate.product.id]?.status else {
                Issue.record("The read did not fail")
                return
            }
            #expect(hint == "No product found on the page")
            #expect(!reason.contains(ListingFailure.fallback))
        }

        @Test func aReadGoesOnWhenTheSheetGoesDown() async throws {
            let (model, store) = try await open(RecordingPageLoader(.success(try Self.page("product-group"))))
            let candidate = try unknown(model, item: "MU-0102")
            model.readSuggestionSize(candidate.product.id)
            model.closeSuggestions()
            await model.waitForSizeReads()
            #expect(try store.pageSizes().contains { $0.itemID == "MU-0102" })
            #expect(model.notice?.message.hasPrefix("Read ") == true)
        }

        @Test func withoutListingServicesNothingIsRead() async throws {
            let (model, store) = try await open(RecordingPageLoader(.success(try Self.page("product-group"))))
            model.listingServices = nil
            let candidate = try unknown(model, item: "MU-0102")
            #expect(!model.canReadSize(candidate.product.id))
            #expect(!model.readSuggestionSize(candidate.product.id))
            #expect(model.notice != nil)
            #expect(try store.pageSizes().map(\.itemID) == ["MU-0101"])
        }
    }
#endif
