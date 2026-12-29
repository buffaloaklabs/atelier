#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// See the Room with These (decisions 1891 to 1896) over the made-up suggestion script, made-up pages and a
    /// stand-in generator: no page, no service, no payment.
    @MainActor
    final class StudioProductPreviewTests {
        private let house: House
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// A page of its own for every address, so no two products read as one, and a count of the pages loaded.
        final class PageForEach: ProductPageLoading {
            let template: String
            private let count = Mutex(0)
            var loads: Int { count.withLock { $0 } }

            init(withoutModels: Bool) throws {
                var text = try String(
                    contentsOf: repoRoot.appending(path: "Fixtures/listings/pages/jsonld-product-3dmodel.page.json"),
                    encoding: .utf8)
                if withoutModels { text = text.replacingOccurrences(of: "3DModel", with: "MadeUpNothing") }
                template = text
            }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                count.withLock { $0 += 1 }
                let slug = url.lastPathComponent
                let text =
                    template
                    .replacingOccurrences(of: "/p/made-up-lounge-chair", with: "/p/\(slug)")
                    .replacingOccurrences(of: "HP-1234.A", with: "HP-\(slug)")
                    .replacingOccurrences(of: "40012345", with: "sku-\(slug)")
                guard let page = try? JSONDecoder().decode(ProductPage.self, from: Data(text.utf8)) else {
                    throw .unreachable("the made-up page did not decode")
                }
                return page
            }
        }

        struct Opened {
            var model: StudioModel
            var generator: StandInGenerator
            var loader: PageForEach
            var catalog: LocalProductCatalog
        }

        private func open(
            pageModels: Bool = false, mode: ((URL) -> StandInGenerator.Mode)? = nil, spent: Decimal = 1.2
        ) async throws -> Opened {
            let model = StudioModel(house: house, playbook: nil)
            model.room3DFolder = directory.appending(path: "3d", directoryHint: .isDirectory)
            model.room3DDebounce = .milliseconds(20)
            let store = SuggestionStore(dataDirectory: directory.appending(path: "data"))
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = StudioProductsTests.fits
            let assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            let scripted = try ScriptedListingServices(
                script: ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: !pageModels,
                    generator: .done, photoStats: [clean], spentUSD: spent, capUSD: 10),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog"))
            var services = scripted.services
            let loader = try PageForEach(withoutModels: !pageModels)
            services.pageLoader = loader
            let generator = StandInGenerator(mode?(assets.generatedModel) ?? .done(model: assets.generatedModel))
            services.generator = generator
            model.listingServices = services
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.enterProducts()
            await model.waitForProductPlan()
            return Opened(
                model: model, generator: generator, loader: loader,
                catalog: LocalProductCatalog(url: directory.appending(path: "catalog")))
        }

        private func ask(_ model: StudioModel) async throws -> ProductPreview {
            #expect(model.canPreviewProducts)
            model.startProductPreview()
            await model.waitForProductPreview()
            return try #require(model.productPreview)
        }

        @Test func nothingIsPaidForBeforeTheOwnerAnswers() async throws {
            let opened = try await open()
            let model = opened.model
            let before = model.session?.layout
            let preview = try await ask(model)
            #expect(!preview.isFinding && preview.canShow)
            #expect(preview.items.contains { $0.offer != nil && $0.isChecked })
            #expect(preview.items.allSatisfy { $0.offer == nil || !$0.isFlat })
            #expect(model.isPresentingSheet)
            #expect(opened.generator.submitCount == 0)
            model.endProductPreview()
            #expect(model.productPreview == nil && model.mode == .products)
            #expect(model.session?.layout == before)
            #expect(opened.generator.submitCount == 0)
            #expect(try opened.catalog.entries().isEmpty)
        }

        @Test func theAnswerMakesOnlyTheModelsCheckedAndShowsTheRoom() async throws {
            let opened = try await open()
            let model = opened.model
            let layout = try #require(model.session?.layout)
            let asked = try await ask(model)
            let offers = asked.items.filter { $0.offer != nil }
            try #require(offers.count >= 2)
            for item in offers.dropFirst() { model.setPreviewChecked(false, row: item.rowID) }
            await model.showProductPreview()
            #expect(model.showsRoom3D && model.mode == .edit)
            await model.waitForProductPreview()
            #expect(opened.generator.submitCount == 1)
            let preview = try #require(model.productPreview)
            #expect(preview.makingCount == 0)
            #expect(preview.item(offers[1].rowID)?.state == .ready(.box(nil)))
            // The layout itself is as it was; the 3D view draws the products.
            #expect(model.session?.layout == layout)
            let room = try #require(model.previewRoom)
            #expect(!room.placedRows.isEmpty)
            #expect(model.room3DInput?.layout == room.layout)
            await model.waitForRoom3D()
            #expect(model.room3D.failure == nil)
            // A second look at the same products finds the model saved, free.
            model.discardProductPreview()
            #expect(!model.showsRoom3D && model.mode == .products && model.productPreview == nil)
            #expect(model.session?.layout == layout)
            await model.waitForProductPlan()
            let again = try await ask(model)
            #expect(again.item(offers[0].rowID)?.offer == nil)
            #expect(opened.generator.submitCount == 1)
        }

        @Test func keepAddsThePiecesInOneStepUndoTakesBack() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            let layout = try #require(model.session?.layout)
            let pieces = model.pieces.count
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let room = try #require(model.previewRoom)
            await model.keepProductPreview()
            #expect(model.productPreview == nil)
            let kept = try #require(model.session?.layout)
            #expect(model.pieces.count == pieces + room.placedRows.count)
            for row in room.placedRows {
                let id = try #require(kept.item(row)?.pieceID)
                let piece = try #require(model.pieces.first { $0.id == id })
                #expect(piece.suggestedFrom != nil && piece.size == kept.item(row)?.size)
            }
            #expect(kept.items.allSatisfy { $0.pieceID?.hasPrefix("preview-") != true })
            await model.undo()
            #expect(model.session?.layout == layout)
        }

        @Test func leavingAProductOutPutsItsPlaceBack() async throws {
            let model = try await open().model
            let asked = try await ask(model)
            for item in asked.items { model.setPreviewChecked(false, row: item.rowID) }
            await model.showProductPreview()
            await model.waitForProductPreview()
            let row = try #require(model.previewRoom?.placedRows.first)
            model.setPreviewIncluded(false, row: row)
            await model.waitForProductPreview()
            #expect(model.previewRoom?.placedRows.contains(row) == false)
            #expect(model.previewRoom?.layout.item(row)?.pieceID == nil)
        }

        @Test func anEditWhileThePreviewIsUpIsShownInIt() async throws {
            let model = try await open().model
            let asked = try await ask(model)
            for item in asked.items { model.setPreviewChecked(false, row: item.rowID) }
            await model.showProductPreview()
            await model.waitForProductPreview()
            _ = await model.apply(.lock(itemID: "sofa-1"))
            await model.waitForProductPreview()
            #expect(model.previewRoom?.basis == model.session?.layout)
            #expect(model.previewRoom?.placedRows.contains("sofa-1") == false)
        }

        @Test func aFailedGenerationIsABoxThatSaysWhy() async throws {
            let opened = try await open(mode: { _ in .failing })
            let model = opened.model
            let asked = try await ask(model)
            let row = try #require(asked.checked.first?.rowID)
            await model.showProductPreview()
            await model.waitForProductPreview()
            guard case .ready(.box(let reason?)) = model.productPreview?.item(row)?.state else {
                Issue.record("The product is not a box with a reason")
                return
            }
            #expect(reason.hasPrefix("Plain box: "))
            #expect(model.previewGenerations.isEmpty && model.generationLine.running.isEmpty)
        }

        /// A model being made is paid for, so closing the preview leaves it running, and those waiting are never sent.
        @Test func closingThePreviewSendsNoMore() async throws {
            let opened = try await open(mode: { _ in .running })
            let model = opened.model
            model.generationLine = GenerationLine(limit: 3)
            let asked = try await ask(model)
            try #require(asked.checked.count > 3)
            await model.showProductPreview()
            let running = model.previewTasks.count
            #expect(running == 3)
            #expect(!model.canSwitchHouse)
            #expect(model.quitQuestion != nil)
            model.hideRoom3D()
            #expect(model.productPreview == nil)
            #expect(model.previewTasks.count == running && model.previewGenerations.count == running)
            for task in model.previewTasks.values { task.cancel() }
            await model.waitForProductPreview()
            #expect(model.previewGenerations.isEmpty && model.generationLine.running.isEmpty)
        }

        @Test func overTheMonthsCapTheRoomIsNotShown() async throws {
            let opened = try await open(spent: 9.5)
            let model = opened.model
            let preview = try await ask(model)
            // Each product's own price fits; all of them together do not.
            _ = try #require(preview.price)
            #expect(preview.isOverCap)
            await model.showProductPreview()
            #expect(!model.showsRoom3D && model.productPreview?.phase == .asking)
            #expect(opened.generator.submitCount == 0)
        }

        @Test func turningAModelSavesItsFront() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let item = try #require(
                model.productPreview?.items.first {
                    if case .model? = $0.look { true } else { false }
                })
            guard case .model(let entryID, _, let turn, let file)? = item.look else { return }
            await model.turnPreviewModel(row: item.rowID)
            guard case .model(_, _, let turned, let next)? = model.productPreview?.item(item.rowID)?.look else {
                Issue.record("The product lost its model")
                return
            }
            #expect(turned != turn && next != file)
            #expect(try opened.catalog.entry(id: entryID).frontTurnDegrees == turned)
        }
    }
#endif
