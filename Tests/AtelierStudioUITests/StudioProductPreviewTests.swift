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
            /// Whether every address shows the template's one product, as two listings of it do.
            let isOnePage: Bool
            private let asked = Mutex<[URL]>([])
            /// The addresses loaded, in order.
            var addresses: [URL] { asked.withLock { $0 } }

            init(withoutModels: Bool, isOnePage: Bool = false) throws {
                self.isOnePage = isOnePage
                var text = try String(
                    contentsOf: repoRoot.appending(path: "Fixtures/listings/pages/jsonld-product-3dmodel.page.json"),
                    encoding: .utf8)
                if withoutModels { text = text.replacingOccurrences(of: "3DModel", with: "MadeUpNothing") }
                template = text
            }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                asked.withLock { $0.append(url) }
                let slug = isOnePage ? "made-up-lounge-chair" : url.lastPathComponent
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

        /// The studio on `living-rect`'s Products over stand-ins. Only with `drawing` is the room written for the 3D view:
        /// a test that ended while USD still wrote one took the test process down as it exited.
        private func open(
            pageModels: Bool = false, onePage: Bool = false, drawing: Bool = false,
            mode: ((URL) -> StandInGenerator.Mode)? = nil, spent: Decimal = 1.2
        ) async throws -> Opened {
            let model = StudioModel(house: house, playbook: nil)
            model.room3DFolder = directory.appending(path: "3d", directoryHint: .isDirectory)
            model.room3DDebounce = drawing ? .milliseconds(20) : .seconds(600)
            if !drawing { model.room3DWriter = { _, _, _, _ in .success([]) } }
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
            let loader = try PageForEach(withoutModels: !pageModels, isOnePage: onePage)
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
            let opened = try await open(drawing: true)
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
            let shown = try #require(model.productPreview)
            await model.keepProductPreview()
            #expect(model.productPreview == nil)
            let kept = try #require(model.session?.layout)
            #expect(model.pieces.count == pieces + room.placedRows.count)
            for row in room.placedRows {
                let id = try #require(kept.item(row)?.pieceID)
                let piece = try #require(model.pieces.first { $0.id == id })
                #expect(piece.suggestedFrom != nil && piece.size == kept.item(row)?.size)
                let item = try #require(shown.item(row))
                #expect(piece.productURL == item.candidate.product.pageURL)
                #expect(piece.price == item.candidate.product.latestPrice?.price)
                switch item.look {
                case .model?:
                    guard case .success = PieceCatalog(house: house).modelURL(for: piece) else {
                        Issue.record("\(row) was kept without its model")
                        continue
                    }
                case .picture?: #expect(piece.surfaceImage != nil)
                default: #expect(piece.modelFile == nil && piece.surfaceImage == nil)
                }
            }
            #expect(shown.items.contains { if case .model? = $0.look { true } else { false } })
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

        // MARK: One payment, and no model lost (decision 1900)

        private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("Waited too long for \(what)")
        }

        /// Two products whose pages name one product are paid for once, and each shows what was made.
        @Test func productsOfOnePageArePaidForOnce() async throws {
            let opened = try await open(onePage: true)
            let model = opened.model
            let asked = try await ask(model)
            try #require(asked.checked.count >= 2)
            await model.showProductPreview()
            await model.waitForProductPreview()
            #expect(opened.generator.submitCount == 1)
            #expect(try opened.catalog.entries().count == 1)
            #expect(model.productPreview?.makingCount == 0)
        }

        /// A preview opened again while the first one's models are being made neither waits for them to ask, nor asks
        /// to pay for them again.
        @Test func aPreviewOpenedAgainDoesNotOfferWhatIsBeingMade() async throws {
            let opened = try await open(mode: { _ in .running })
            let model = opened.model
            _ = try await ask(model)
            await model.showProductPreview()
            let made = Set(model.previewGenerations.values.map(\.rowID))
            try await waitUntil("the submissions") { opened.generator.waitCount == made.count }
            model.discardProductPreview()
            await model.waitForProductPlan()
            model.startProductPreview()
            try await waitUntil("the question") { model.productPreview?.isFinding == false }
            #expect(model.productPreview?.items.allSatisfy { !made.contains($0.rowID) || $0.offer == nil } == true)
            #expect(opened.generator.waitCount == made.count)
            model.endProductPreview()
            for task in model.previewTasks.values { task.cancel() }
            await model.waitForProductPreview()
        }

        /// A saved model whose file is gone is looked past; it used to leave the question reading for good.
        @Test func aSavedModelWhoseFileIsGoneDoesNotHoldTheQuestion() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            _ = try await ask(model)
            model.endProductPreview()
            for entry in try opened.catalog.entries() {
                let file = try #require(opened.catalog.modelURL(for: entry))
                try FileManager.default.removeItem(at: file)
            }
            let asked = try await ask(model)
            #expect(!asked.isFinding && asked.canShow)
        }

        /// A payment whose answer was lost cannot be downloaded, and is not said to be.
        @Test func aLostAnswerIsNotSaidToDownload() async throws {
            let opened = try await open(mode: { _ in .losingAnswer })
            let model = opened.model
            let row = try #require(try await ask(model).checked.first?.rowID)
            await model.showProductPreview()
            await model.waitForProductPreview()
            guard case .ready(.box(let reason?)) = model.productPreview?.item(row)?.state else {
                Issue.record("The product is not a box with a reason")
                return
            }
            #expect(reason.contains("counted as charged"))
            #expect(!reason.contains("without paying again"))
        }

        /// A generator whose submissions wait until `open()`, as a photo still uploading does.
        private final class HoldingGenerator: ModelGenerating {
            let base: StandInGenerator
            private let isOpen = Mutex(false)
            private let asked = Mutex(0)
            var askedCount: Int { asked.withLock { $0 } }

            init(_ base: StandInGenerator) { self.base = base }

            var service: String { base.service }
            func open() { isOpen.withLock { $0 = true } }
            func estimate(_ options: GenerationOptions) -> Money { base.estimate(options) }
            func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
                asked.withLock { $0 += 1 }
                while !isOpen.withLock({ $0 }) {
                    if Task.isCancelled { throw .canceled }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return try await base.submit(photo: photo, options: options)
            }
            func wait(
                for task: SubmittedGeneration, into folder: URL,
                progress: @escaping @Sendable (GenerationProgress) -> Void
            ) async throws(GenerationError) -> GeneratedModel {
                try await base.wait(for: task, into: folder, progress: progress)
            }
        }

        /// The page of the first product checked in the question.
        private func firstPage(_ preview: ProductPreview) throws -> URL {
            let first = try #require(preview.checked.first)
            return try #require(URL(string: first.candidate.product.pageURL))
        }

        /// A product imported while the preview sends its photo waits for that model; the import used to say Tripo's
        /// answer was lost, and its Discard led to a second payment.
        @Test func anImportWaitsForThePreviewsModel() async throws {
            let opened = try await open()
            let model = opened.model
            let holding = HoldingGenerator(opened.generator)
            model.listingServices?.generator = holding
            let page = try firstPage(try await ask(model))
            await model.showProductPreview()
            let making = model.previewGenerations.count
            try await waitUntil("the uploads") { holding.askedCount == making }
            model.discardProductPreview()
            let id = try #require(model.startListing(url: page))
            await model.waitForListing()
            #expect(model.listingRow(id)?.phase == .waitingForOther)
            holding.open()
            try await waitUntil("the import") { model.listingRow(id)?.entry != nil }
            await model.waitForProductPreview()
            await model.waitForListing()
            #expect(opened.generator.submitCount == making)
            #expect(try opened.catalog.entries().count == making)
        }

        /// An import left at its offer finds the model a preview paid for since, and pays nothing.
        @Test func anImportsOfferFindsThePreviewsModel() async throws {
            let opened = try await open()
            let model = opened.model
            let page = try firstPage(try await ask(model))
            model.endProductPreview()
            let id = try #require(model.startListing(url: page))
            await model.waitForListing()
            guard case .offer? = model.listingRow(id)?.phase else {
                Issue.record("The import is not at its offer")
                return
            }
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let paid = opened.generator.submitCount
            model.discardProductPreview()
            model.openListingRow(id)
            model.confirmGeneration()
            await model.waitForListing()
            #expect(opened.generator.submitCount == paid)
            #expect(model.listingRow(id)?.entry != nil)
        }

        // MARK: What a preview must never do (the bug hunt of 2026-12-28)

        /// A generator whose tasks finish once `open()` is called, at a price that may change.
        private final class GatedGenerator: ModelGenerating {
            let base: StandInGenerator
            private let isOpen = Mutex(false)
            private let price = Mutex(Decimal(string: "0.30")!)

            init(_ base: StandInGenerator) { self.base = base }

            var service: String { base.service }
            func open() { isOpen.withLock { $0 = true } }
            func setPrice(_ amount: String) { price.withLock { $0 = Decimal(string: amount)! } }
            func estimate(_ options: GenerationOptions) -> Money {
                Money(amount: price.withLock { $0 }, currency: "USD")
            }
            func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
                try await base.submit(photo: photo, options: options)
            }
            func wait(
                for task: SubmittedGeneration, into folder: URL,
                progress: @escaping @Sendable (GenerationProgress) -> Void
            ) async throws(GenerationError) -> GeneratedModel {
                let made = try await base.wait(for: task, into: folder, progress: progress)
                while !isOpen.withLock({ $0 }) {
                    if Task.isCancelled { throw .canceled }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return made
            }
        }

        /// Closing the preview leaves the models being made to finish and be saved, in the folder they work in, which
        /// goes with the last of them (decision 1895).
        @Test func modelsBeingMadeWhenThePreviewClosesAreSaved() async throws {
            let opened = try await open()
            let model = opened.model
            let gated = GatedGenerator(opened.generator)
            model.listingServices?.generator = gated
            model.generationLine = GenerationLine(limit: 3)
            let asked = try await ask(model)
            try #require(asked.checked.count > 3)
            await model.showProductPreview()
            try await waitUntil("three models under way") { opened.generator.waitCount == 3 }
            let folder = try #require(model.previewFolder)
            let tasks = Array(model.previewTasks.values)
            model.hideRoom3D()
            #expect(tasks.count == 3 && tasks.allSatisfy { !$0.isCancelled })
            #expect(FileManager.default.fileExists(atPath: folder.path))
            gated.open()
            await model.waitForProductPreview()
            #expect(opened.generator.submitCount == 3)
            let entries = try opened.catalog.entries()
            #expect(entries.count == 3 && entries.allSatisfy { opened.catalog.modelURL(for: $0) != nil })
            #expect(opened.catalog.pendingGenerations(now: Date()).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        /// A price that rose since the question is not paid (decision 1895).
        @Test func aPriceThatRoseIsNotPaid() async throws {
            let opened = try await open()
            let model = opened.model
            let gated = GatedGenerator(opened.generator)
            gated.open()
            model.listingServices?.generator = gated
            let asked = try await ask(model)
            try #require(!asked.checked.isEmpty)
            gated.setPrice("0.40")
            await model.showProductPreview()
            await model.waitForProductPreview()
            #expect(opened.generator.submitCount == 0)
            #expect(model.previewGenerations.isEmpty)
            for item in asked.checked {
                guard case .ready(.box(let reason?)) = model.productPreview?.item(item.rowID)?.state else {
                    Issue.record("\(item.rowID) is not a box with a reason")
                    continue
                }
                #expect(reason.contains("its price changed"))
            }
        }

        /// A store whose terms allow no automated access never has its page loaded (decision 1892).
        @Test func aStoreThatAllowsNoAccessIsNeverLoaded() async throws {
            let opened = try await open()
            let model = opened.model
            let store = try #require(model.suggestionStore)
            let folder = store.sourceFolder("example-closed")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let header =
                #"{"type":"header","formatVersion":1,"source":"example-closed","termsVersion":"2026-12-01","#
                + #""complete":true,"terms":{"mayStoreProducts":true,"mayKeepPhotos":true,"mayKeepModels":false,"#
                + #""mayShowInApp":true,"automatedAccess":"none","attribution":"Data from Example Closed"}}"#
            try Data((header + "\n").utf8).write(to: folder.appending(path: "2026-12-01.catalog.jsonl"))
            try store.updateProducts { products in
                products.map { product in
                    var product = product
                    if product.kind == .sofa {
                        product.sources = product.sources.map {
                            ProductSourceRef(source: "example-closed", itemID: $0.itemID)
                        }
                    }
                    return product
                }
            }
            model.invalidateSourceRegistry()
            await model.waitForProductPlan()
            let asked = try await ask(model)
            let sofa = try #require(asked.items.first { $0.piece.kind == .sofa })
            #expect(sofa.state == .ready(.box(ProductPreviewText.pagesNotRead)))
            #expect(!opened.loader.addresses.contains { $0.absoluteString == sofa.candidate.product.pageURL })
            #expect(!opened.loader.addresses.isEmpty)
        }

        /// Keep that cannot save a model removes the pieces it added and leaves the layout and the preview (decision
        /// 1896).
        @Test func aKeepThatCannotSaveAModelKeepsNothing() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            let layout = model.session?.layout
            let pieces = model.pieces
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let models = PieceCatalog(house: house).url.appending(path: "models")
            try? FileManager.default.removeItem(at: models)
            try Data("made-up".utf8).write(to: models)
            await model.keepProductPreview()
            #expect(model.pieces == pieces)
            #expect(try PieceCatalog(house: house).pieces().count == pieces.count)
            #expect(model.session?.layout == layout)
            #expect(model.productPreview?.phase == .showing)
            #expect(model.notice?.message.contains("nothing was kept") == true)
        }

        /// The same products kept again use the pieces the first Keep added (decision 1896).
        @Test func keepingAgainUsesTheSamePieces() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            func keep() async throws -> [String: String] {
                _ = try await ask(model)
                await model.showProductPreview()
                await model.waitForProductPreview()
                let rows =
                    model.productPreview?.items.filter { if case .model? = $0.look { true } else { false } } ?? []
                await model.keepProductPreview()
                let kept = try #require(model.session?.layout)
                return Dictionary(
                    uniqueKeysWithValues: rows.compactMap { row in
                        kept.item(row.rowID)?.pieceID.map { (row.rowID, $0) }
                    })
            }
            let first = try await keep()
            try #require(!first.isEmpty)
            let count = model.pieces.count { $0.modelFile != nil }
            await model.undo()
            model.enterProducts()
            await model.waitForProductPlan()
            #expect(try await keep() == first)
            #expect(model.pieces.count { $0.modelFile != nil } == count)
        }

        // MARK: Try Again, shapes and selection (decisions 1903 to 1905)

        /// A generator whose first task, and the first wait for it, go as `first`, and the rest as `then`.
        private final class SwitchingGenerator: ModelGenerating {
            let first: StandInGenerator
            let then: StandInGenerator
            private let calls = Mutex((submits: 0, waits: 0))
            var submits: Int { calls.withLock { $0.submits } }

            init(_ first: StandInGenerator.Mode, then: StandInGenerator.Mode) {
                self.first = StandInGenerator(first)
                self.then = StandInGenerator(then)
            }

            var service: String { then.service }
            func estimate(_ options: GenerationOptions) -> Money { then.estimate(options) }
            func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
                let isFirst = calls.withLock { calls in
                    calls.submits += 1
                    return calls.submits == 1
                }
                do {
                    return try await (isFirst ? first : then).submit(photo: photo, options: options)
                } catch {
                    // Refused, so the first wait is for a later task.
                    if isFirst { calls.withLock { $0.waits = 1 } }
                    throw error
                }
            }
            func wait(
                for task: SubmittedGeneration, into folder: URL,
                progress: @escaping @Sendable (GenerationProgress) -> Void
            ) async throws(GenerationError) -> GeneratedModel {
                let isFirst = calls.withLock { calls in
                    calls.waits += 1
                    return calls.waits == 1
                }
                return try await (isFirst ? first : then).wait(for: task, into: folder, progress: progress)
            }
        }

        /// Shows the room with one chair's model asked for alone, so the first generation is that chair's.
        private func showOne(
            _ opened: Opened, first: StandInGenerator.Mode
        ) async throws -> (row: String, generator: SwitchingGenerator) {
            let model = opened.model
            guard case .done = opened.generator.mode else { throw ListingFailure.canceled }
            let generator = SwitchingGenerator(first, then: opened.generator.mode)
            model.listingServices?.generator = generator
            let asked = try await ask(model)
            let row = try #require(asked.checked.first { $0.rowID.contains("chair") }?.rowID)
            for item in asked.checked where item.rowID != row { model.setPreviewChecked(false, row: item.rowID) }
            await model.showProductPreview()
            await model.waitForProductPreview()
            return (row, generator)
        }

        /// A product refused at no charge has Try Again at its price; two presses pay once.
        @Test(arguments: [StandInGenerator.Mode.busy, .rejecting, .failing])
        func aRefusedProductIsTriedAgainAtItsPrice(first: StandInGenerator.Mode) async throws {
            let opened = try await open()
            let model = opened.model
            let (row, generator) = try await showOne(opened, first: first)
            let item = try #require(model.productPreview?.item(row))
            guard case .make(let offer)? = item.retry else {
                Issue.record("No priced Try Again: \(item.state)")
                return
            }
            #expect(ProductPreviewText.retryButton(.make(offer)) == "Try Again for $0.30")
            #expect(generator.submits == 1)
            var pressed = try #require(model.productPreview)
            #expect(pressed.takeRetry(of: row) == .make(offer))
            #expect(pressed.takeRetry(of: row) == nil)
            async let one: Void = model.retryPreviewModel(row: row)
            async let two: Void = model.retryPreviewModel(row: row)
            _ = await (one, two)
            await model.waitForProductPreview()
            #expect(generator.submits == 2)
            #expect(model.productPreview?.item(row)?.retry == nil)
            guard case .model? = model.productPreview?.item(row)?.look else {
                Issue.record("The product has no model")
                return
            }
        }

        /// A paid model that was not downloaded is fetched by Try Again with no new charge.
        @Test func anUndownloadedModelIsTriedAgainForFree() async throws {
            let opened = try await open()
            let model = opened.model
            let (row, generator) = try await showOne(opened, first: .timingOut)
            let retry = try #require(model.productPreview?.item(row)?.retry)
            guard case .download = retry else {
                Issue.record("Not a free download: \(retry)")
                return
            }
            #expect(ProductPreviewText.retryButton(retry) == "Try Again, Free")
            await model.retryPreviewModel(row: row)
            await model.waitForProductPreview()
            #expect(generator.submits == 1)
            guard case .model? = model.productPreview?.item(row)?.look else {
                Issue.record("The product has no model")
                return
            }
        }

        /// A closed preview's Try Again does nothing.
        @Test func tryAgainAfterDiscardPaysNothing() async throws {
            let opened = try await open()
            let model = opened.model
            let (row, generator) = try await showOne(opened, first: .busy)
            model.discardProductPreview()
            await model.retryPreviewModel(row: row)
            #expect(generator.submits == 1 && model.previewGenerations.isEmpty)
        }

        /// A page's own model of another shape leads to the offer, with why, and is cataloged once however often the
        /// question is asked.
        @Test func aModelOfAnotherShapeLeadsToTheOffer() async throws {
            let opened = try await open(pageModels: true)
            let model = opened.model
            let asked = try await ask(model)
            let misfits = asked.items.filter { $0.misfit != nil }
            try #require(!misfits.isEmpty)
            for item in misfits {
                #expect(item.offer != nil)
                #expect(
                    ProductPreviewText.status(item)
                        .hasPrefix("The store's own model is another shape than this size."))
            }
            let entries = try opened.catalog.entries().count
            model.endProductPreview()
            let again = try await ask(model)
            #expect(again.items.filter { $0.misfit != nil }.map(\.rowID) == misfits.map(\.rowID))
            #expect(try opened.catalog.entries().count == entries)
        }

        /// A paid model of another shape stays a box when the question is asked again, and is never offered again.
        @Test func aPaidModelOfAnotherShapeIsNotPaidForAgain() async throws {
            let opened = try await open()
            let model = opened.model
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let boxes = try #require(model.productPreview).items.filter {
                $0.state == .ready(.box(ProductPreviewText.box(ProductPreviewText.paidAnotherShape)))
            }
            try #require(!boxes.isEmpty)
            #expect(boxes.allSatisfy { $0.retry == nil })
            model.discardProductPreview()
            await model.waitForProductPlan()
            let again = try await ask(model)
            #expect(boxes.allSatisfy { again.item($0.rowID)?.offer == nil })
        }

        /// A click on a product selects its items, and a selected item marks its product.
        @Test func productsAndItemsAreSelectedTogether() async throws {
            let opened = try await open()
            let model = opened.model
            _ = try await ask(model)
            await model.showProductPreview()
            await model.waitForProductPreview()
            let items = try #require(model.productPreview?.items)
            try #require(items.count >= 2)
            model.selectPreviewProduct(row: items[1].rowID)
            #expect(model.selection.itemIDs == items[1].itemIDs)
            #expect(model.selectedPreviewRows == [items[1].rowID])
            model.selection = ItemSelection([items[0].itemIDs[0]])
            #expect(model.selectedPreviewRows == [items[0].rowID])
            model.selection = ItemSelection()
            #expect(model.selectedPreviewRows.isEmpty)
        }

        /// A script's products each go their own way, so one picture shows the panel's states (decision 1906).
        @Test func aScriptGivesEachProductItsOutcome() async throws {
            let opened = try await open()
            let model = opened.model
            let plain = try await ask(model)
            let offered = plain.items.filter { $0.offer != nil }
            try #require(offered.count >= 4)
            model.endProductPreview()
            func slug(_ item: ProductPreview.Item) -> String {
                URL(string: item.candidate.product.pageURL)?.lastPathComponent ?? ""
            }
            let script = ListingScript(
                page: "listings/pages/jsonld-product-3dmodel.page.json",
                photoStats: [PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)],
                products: [
                    slug(offered[0]): .busy, slug(offered[1]): .timingOut, slug(offered[2]): .running,
                    slug(offered[3]): .elsewhere,
                ])
            let assets = try ListingScriptAssets.write(into: directory.appending(path: "scripted-assets"))
            model.listingServices = try ScriptedListingServices(
                script: script, fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "scripted-catalog")
            ).services
            model.startProductPreview()
            await model.previewFindTask?.value
            #expect(model.productPreview?.item(offered[3].rowID)?.state == .madeElsewhere)
            await model.showProductPreview()
            try await waitUntil("every product") { model.productPreview?.items.allSatisfy(\.isSettled) == true }
            guard case .make? = model.productPreview?.item(offered[0].rowID)?.retry,
                case .download? = model.productPreview?.item(offered[1].rowID)?.retry,
                case .generating? = model.productPreview?.item(offered[2].rowID)?.state
            else {
                Issue.record("\(String(describing: model.productPreview?.items.map(\.state)))")
                return
            }
            #expect(model.productPreview?.canKeep == false)
            model.endProductPreview()
            for task in model.previewTasks.values { task.cancel() }
            await model.waitForProductPreview()
        }
    }
#endif
