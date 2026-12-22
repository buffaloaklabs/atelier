#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
    import Foundation
    import Observation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The Products mode (decision 1231) over the made-up suggestion script in a temporary folder, with a stand-in fit
    /// checker and scripted listing services: no model, no page, never the owner's index.
    @MainActor
    struct StudioProductsTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// A stand-in piece extraction that counts its calls; no model is called.
        final class CountingExtractor: PieceExtracting {
            let proposal: PieceFormProposal
            private let count = Mutex(0)
            var calls: Int { count.withLock { $0 } }
            var modelNames: [String] { ["stand-in"] }

            init(proposal: PieceFormProposal) {
                self.proposal = proposal
            }

            func propose(from description: String, modelName: String) async throws(PieceExtractionError)
                -> PieceFormProposal
            {
                count.withLock { $0 += 1 }
                return proposal
            }
        }

        /// A page loader that counts its loads and loads nothing.
        final class CountingPageLoader: ProductPageLoading {
            private let count = Mutex(0)
            var loads: Int { count.withLock { $0 } }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                count.withLock { $0 += 1 }
                throw .unreachable("a made-up page that never loads")
            }
        }

        /// A stand-in fit check that says every candidate fits as the layout is.
        nonisolated static let fits: ProductFitChecking = { piece, layout, variant, room, _, preferred in
            PieceFitCell(
                variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                layout: layout,
                report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
        }

        /// A fit check held at a gate, so a plan's build is under way for as long as a test needs it to be, however
        /// loaded the machine. Builds run detached, so a check held blocks nothing on the main actor.
        final class FitGate: @unchecked Sendable {
            private let condition = NSCondition()
            private var isOpen = false
            private var count = 0

            /// The checks asked for, the one held included.
            var calls: Int { condition.withLock { count } }

            func open() {
                condition.withLock {
                    isOpen = true
                    condition.broadcast()
                }
            }

            var checker: ProductFitChecking {
                { piece, layout, variant, room, profile, preferred in
                    self.condition.withLock {
                        self.count += 1
                        while !self.isOpen { self.condition.wait() }
                    }
                    return StudioProductsTests.fits(piece, layout, variant, room, profile, preferred)
                }
            }
        }

        /// The small fixture house on `living-rect/good`, a made-up index installed, a checker that says every
        /// candidate fits, and scripted listing services whose page loader counts its loads.
        private func openGood(
            extractor: CountingExtractor? = nil
        ) async throws -> (StudioModel, SuggestionStore, CountingPageLoader) {
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = Self.fits
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog"))
            var services = scripted.services
            let loader = CountingPageLoader()
            services.pageLoader = loader
            services.extractor = extractor
            model.listingServices = services
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return (model, store, loader)
        }

        private func enter(_ model: StudioModel) async throws -> ProductPlan {
            #expect(model.canShowProducts)
            model.enterProducts()
            await model.waitForProductPlan()
            return try #require(model.products?.plan)
        }

        private func row(_ model: StudioModel, _ id: String) -> ProductPlanRow? {
            model.products?.plan?.rows.first { $0.id == id }
        }

        private func proposal(_ model: StudioModel, _ id: String) -> ProductProposal? {
            guard case .proposal(let proposal) = row(model, id)?.content else { return nil }
            return proposal
        }

        private func key(_ itemID: String) -> SuggestionItemKey {
            SuggestionItemKey(
                house: house.url.lastPathComponent, room: "living-rect", variant: "good", itemID: itemID)
        }

        private var layoutKey: SuggestionLayoutKey {
            SuggestionLayoutKey(house: house.url.lastPathComponent, room: "living-rect", variant: "good")
        }

        @Test func productsBuildsThePlanForTheActiveLayout() async throws {
            let (model, _, _) = try await openGood()
            let plan = try await enter(model)
            #expect(model.mode == .products)
            #expect(plan.variant == "good")
            #expect(plan.rows.count == 11)
            #expect(model.products?.isBuilding == false && model.products?.problem == nil)
            model.leaveProducts()
            #expect(model.mode == .edit && model.products == nil)
        }

        @Test func aPlanBuiltForAnEarlierLayoutIsDropped() async throws {
            let (model, _, _) = try await openGood()
            model.enterProducts()
            model.selectVariant("no-lamps")
            await model.waitForProductPlan()
            #expect(model.products?.variant == "no-lamps")
            #expect(model.products?.plan?.variant == "no-lamps")
            model.selectVariant("good")
            await model.waitForProductPlan()

            // A build canceled as it lands still reaches the main actor: it is handed over here as it would be, over
            // the same room and variant, so only its generation tells it is late.
            let generation = model.productsGeneration
            let context = model.productPlanContext(
                room: try #require(model.openRoom).room, slug: "living-rect", variant: "good",
                layout: try #require(model.session?.layout), store: try #require(model.suggestionStore),
                thumbnails: false)
            let late = try #require(try StudioModel.buildProductPlan(context))
            #expect(late.plan.rows.contains { $0.id == "rug-1" })
            await model.apply(.remove(itemID: "rug-1"))
            await model.waitForProductPlan()
            #expect(row(model, "rug-1") == nil)
            model.receiveProductPlan(
                .success(late), generation: generation, slug: "living-rect", variant: "good",
                itemIDs: Set(context.layout.items.map(\.id)))
            #expect(row(model, "rug-1") == nil)
        }

        /// Open Again, which another Mac's change to the layout runs too, reads another layout: its plan is built.
        @Test func openAgainRebuildsThePlan() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            #expect(row(model, "rug-1") != nil)
            var elsewhere = try #require(model.session?.layout)
            elsewhere.items.removeAll { $0.id == "rug-1" }
            try house.store(forRoom: "living-rect").save(layout: elsewhere, variant: "good")
            model.reloadActiveVariant()
            #expect(model.session?.layout.item("rug-1") == nil)
            await model.waitForProductPlan()
            #expect(row(model, "rug-1") == nil)
        }

        /// A room answered or changed on disk is another room to check every product in.
        @Test func aChangedRoomRebuildsThePlan() async throws {
            let (model, _, _) = try await openGood()
            let heights = Mutex<Set<Double>>([])
            model.pieceFitChecker = { piece, layout, variant, room, profile, preferred in
                heights.withLock { _ = $0.insert(room.room.ceilingHeight) }
                return StudioProductsTests.fits(piece, layout, variant, room, profile, preferred)
            }
            _ = try await enter(model)
            var room = try #require(model.openRoom).room.room
            room.ceilingHeight += 0.25
            await model.roomChanged(to: try PreparedRoom(room), slug: "living-rect")
            await model.waitForProductPlan()
            #expect(heights.withLock { $0.contains(room.ceilingHeight) })
        }

        @Test func aRefusedEditBuildsNoPlan() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            let generation = model.productsGeneration
            let outcome = await model.apply(.move(itemID: "sofa-1", position: Vec2(x: -5, z: -5)))
            guard case .refused = outcome else {
                Issue.record("expected a refusal, got \(String(describing: outcome))")
                return
            }
            #expect(model.productsGeneration == generation)
            #expect(model.products?.isBuilding == false)
        }

        /// A build superseded or left checks nothing more, so builds never pile up.
        @Test func aCanceledBuildChecksNothingMore() async throws {
            let (model, _, _) = try await openGood()
            let gate = FitGate()
            model.pieceFitChecker = gate.checker
            model.enterProducts()
            try await until { gate.calls == 1 }
            let build = try #require(model.productsTask)
            model.leaveProducts()
            gate.open()
            await build.value
            #expect(gate.calls == 1)
        }

        @Test func anEditRebuildsThePlan() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            #expect(row(model, "rug-1") != nil)
            await model.apply(.remove(itemID: "rug-1"))
            await model.waitForQueuedCommits()
            await model.waitForProductPlan()
            #expect(row(model, "rug-1") == nil)
        }

        @Test func selectingARowSelectsItsItems() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            model.selectProductRow("armchair-1")
            #expect(model.selection.itemIDs == ["armchair-1", "reading-chair-1"])
            #expect(model.products?.selectedRowID == "armchair-1")
        }

        @Test func pinningKeepsThePinAndRebuilds() async throws {
            let (model, store, _) = try await openGood()
            _ = try await enter(model)
            let alternate = try #require(proposal(model, "sofa-1")?.alternates.first)
            model.pinProduct(alternate.product.id, row: "sofa-1")
            await model.waitForProductPlan()
            #expect(try store.pins(for: layoutKey) == ["sofa-1": alternate.product.id])
            let pinned = try #require(proposal(model, "sofa-1"))
            #expect(pinned.isPinned && pinned.chosen.product.id == alternate.product.id)
            model.unpinProduct(row: "sofa-1")
            await model.waitForProductPlan()
            #expect(try store.pins(for: layoutKey).isEmpty)
            #expect(proposal(model, "sofa-1")?.isPinned == false)
        }

        @Test func aStalePinIsDeleted() async throws {
            let (model, store, _) = try await openGood()
            try store.setPin("no-such-product", for: key("sofa-1"), keepingItems: ["sofa-1"])
            _ = try await enter(model)
            #expect(try store.pins(for: layoutKey).isEmpty)
            #expect(proposal(model, "sofa-1")?.isPinned == false)
        }

        @Test func dismissingHidesTheProductUnderTheLayoutsProfile() async throws {
            let (model, store, _) = try await openGood()
            _ = try await enter(model)
            let chosen = try #require(proposal(model, "sofa-1")?.chosen.product.id)
            model.dismissProduct(chosen)
            await model.waitForProductPlan()
            // `good` names no profile, so the dismissal is kept with none, as Suggest… keeps it.
            #expect(try store.dismissed(profileID: nil).contains(chosen))
            #expect(proposal(model, "sofa-1")?.chosen.product.id != chosen)
        }

        @Test func importStartsARowRememberingTheGroup() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            let chosen = try #require(proposal(model, "armchair-1")?.chosen)
            model.importProduct(chosen.product.id, row: "armchair-1")
            let listing = try #require(model.listingRows.first)
            #expect(listing.target?.itemIDs == ["armchair-1", "reading-chair-1"])
            #expect(listing.url.absoluteString == chosen.product.pageURL)
            #expect(listing.origin?.source == "made-up")
            #expect(model.mode == .products)
            await model.waitForListing()
        }

        @Test func importAllAsksFirstAndSkipsStartedAndPlacedRows() async throws {
            let (model, _, _) = try await openGood()
            await model.apply(
                [
                    .setPiece(
                        itemID: "sofa-1",
                        piece: PieceAssignment(try #require(model.pieces.first { $0.id == "harbor-sofa" })))
                ],
                named: "Choose Piece for sofa-1")
            await model.waitForQueuedCommits()
            let plan = try await enter(model)
            let proposals = plan.rows.filter {
                if case .proposal = $0.content { return true }
                return false
            }
            #expect(row(model, "sofa-1").map { if case .piece = $0.content { true } else { false } } == true)
            #expect(model.importAllCount == proposals.count)
            let first = try #require(proposals.first)
            guard case .proposal(let started) = first.content else { return }
            model.importProduct(started.chosen.product.id, row: first.id)
            #expect(model.importAllCount == proposals.count - 1)
            let before = model.listingRows.count
            let expected = model.importAllCount
            let asked = model.importAllRows
            model.importAllProducts(asked)
            #expect(model.listingRows.count == before + expected)
            // Each import remembers every item of its row, so Use for… puts the piece on all of them.
            for item in asked {
                let listing = model.listingRows.first { $0.url.absoluteString == item.candidate.product.pageURL }
                #expect(listing?.target?.itemIDs == plan.rows.first { $0.id == item.rowID }?.itemIDs)
            }
            #expect(asked.contains { $0.itemIDs == ["armchair-1", "reading-chair-1"] })
            #expect(model.importAllCount == 0)
            await model.waitForListing()
        }

        /// The page a product is imported from is known by its canonical address, whatever a link adds to it.
        @Test func aPageImportedUnderAnotherSpellingIsNotImportedAgain() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            let item = try #require(model.importAllRows.first)
            let count = model.importAllCount
            let url = try #require(URL(string: item.candidate.product.pageURL + "?utm_source=made-up#sizes"))
            let id = try #require(model.startListing(url: url))
            #expect(model.importAllCount == count)
            model.updateListingRow(id) {
                $0.target = SuggestionTarget(
                    roomSlug: "living-rect", variant: "good", itemID: item.itemIDs[0],
                    otherItemIDs: Array(item.itemIDs.dropFirst()))
            }
            #expect(model.importAllCount == count - 1)
            await model.waitForListing()
        }

        @Test func useForPutsThePieceOnEveryItemOfTheGroupInOneStep() async throws {
            let (model, _, _) = try await openGood()
            let original = try #require(model.session?.layout)
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            model.suggestionPieceSaved(
                piece,
                target: SuggestionTarget(
                    roomSlug: "living-rect", variant: "good", itemID: "armchair-1",
                    otherItemIDs: ["reading-chair-1"]))
            let saved = try #require(model.savedSuggestions.first)
            #expect(model.canUseSaved(saved))
            await model.useSaved(saved.id)
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("armchair-1")?.pieceID == "reading-lounge-chair")
            #expect(model.session?.layout.item("reading-chair-1")?.pieceID == "reading-lounge-chair")
            #expect(model.session?.undoName == "Choose Piece for armchair-1 and reading-chair-1")
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        /// A made-up bookshelf 2.2 m tall over `bookshelf-1`'s footprint: outside the height tolerance, so the row
        /// offers Resize to Fit It.
        private func addTallBookshelf(to store: SuggestionStore) throws -> SuggestionProduct {
            var product = SuggestionProduct(
                id: "made-up-tall-bookshelf", sources: [], identifiers: [], name: "Made-Up Tall Bookshelf",
                maker: "Made-Up Maker", category: nil, kindReading: .kind(.bookshelf),
                size: ProductSize(width: 0.9, depth: 0.35, height: 2.2, readFrom: .fields, heldOut: false),
                prices: [], pageURL: "https://example.com/p/tall-bookshelf", photoURL: nil)
            product.sources = [ProductSourceRef(source: "made-up", itemID: "tall-bookshelf")]
            try store.write(products: try store.products().filter { $0.kind != .bookshelf } + [product])
            return product
        }

        @Test func resizeAppliesOnlyOnTheOwnersClickAsOneStep() async throws {
            let (model, store, _) = try await openGood()
            _ = try addTallBookshelf(to: store)
            let original = try #require(model.session?.layout)
            _ = try await enter(model)
            #expect(model.session?.layout == original)
            let shelf = try #require(row(model, "bookshelf-1"))
            guard case .offered(let operations, let size, _)? = shelf.resize else {
                Issue.record("\(String(describing: shelf.resize)) \(shelf.content)")
                return
            }
            #expect(operations == [.resize(itemID: "bookshelf-1", size: size)])
            await model.resizeToProduct(row: "bookshelf-1")
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("bookshelf-1")?.size == size)
            // One operation keeps `EditSession`'s own step name (decision 622); a group's step is named for the product.
            #expect(model.session?.undoName == "Resize bookshelf-1")
            #expect(
                StudioModel.resizeStepName(itemIDs: ["armchair-1", "reading-chair-1"], product: "Made-Up Chair")
                    == "Resize armchair-1 and reading-chair-1 to Made-Up Chair")
            await model.waitForProductPlan()
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        @Test func theRoomBudgetIsKeptAndTheTotalMarksTheExcess() async throws {
            let (model, store, _) = try await openGood()
            let plan = try await enter(model)
            #expect(plan.total.amount.amount > 100)
            model.setProductsRoomBudget("$100")
            await model.waitForProductPlan()
            #expect(model.products?.budgetProblem == nil)
            #expect(try store.roomBudget(for: layoutKey) == Money(amount: 100, currency: "USD"))
            let total = try #require(model.products?.plan?.total)
            #expect(total.budget == Money(amount: 100, currency: "USD"))
            #expect(total.excess == Money(amount: total.amount.amount - 100, currency: "USD"))
            model.setProductsRoomBudget("plenty")
            #expect(model.products?.budgetProblem != nil)
            #expect(try store.roomBudget(for: layoutKey) == Money(amount: 100, currency: "USD"))
            model.leaveProducts()
            model.enterProducts()
            #expect(model.products?.roomBudgetText == "100")
            await model.waitForProductPlan()
        }

        @Test func exportWritesMarkdownAndCSVToTheDataDirectory() async throws {
            let (model, store, _) = try await openGood()
            _ = try await enter(model)
            let chosen = try temporaryDirectory().appending(path: "list.md")
            await model.exportShoppingList(to: chosen)
            let data = ShoppingList.fileURLs(
                dataDirectory: store.root.deletingLastPathComponent(), roomSlug: "living-rect", variant: "good")
            let markdown = try String(contentsOf: data.markdown, encoding: .utf8)
            #expect(!markdown.isEmpty)
            #expect(try String(contentsOf: data.csv, encoding: .utf8).hasPrefix("section,"))
            #expect(try String(contentsOf: chosen, encoding: .utf8) == markdown)
            #expect(
                FileManager.default.fileExists(
                    atPath: chosen.deletingPathExtension().appendingPathExtension("csv").path))
            #expect(model.notice?.revealedFile == chosen)
        }

        @Test func suggestIsOffInProducts() async throws {
            let (model, _, _) = try await openGood()
            model.selectedItemID = "sofa-1"
            #expect(model.canSuggest)
            _ = try await enter(model)
            model.selectedItemID = "sofa-1"
            #expect(!model.canSuggest)
            model.openSuggestions()
            #expect(model.suggestionSheet == nil)
        }

        @Test func buildingReadsNoPageAndCallsNoModel() async throws {
            let extractor = CountingExtractor(proposal: PieceFormProposal())
            let (model, _, loader) = try await openGood(extractor: extractor)
            _ = try await enter(model)
            await model.apply(.remove(itemID: "rug-1"))
            await model.waitForQueuedCommits()
            await model.waitForProductPlan()
            #expect(loader.loads == 0)
            #expect(extractor.calls == 0)
            #expect(model.listingRows.isEmpty)
            #expect(await model.productPlanSummary(room: "living-rect", variant: "no-lamps") != nil)
            #expect(loader.loads == 0 && extractor.calls == 0)
        }

        /// A design run may finish after the owner chose another room: its layout is read from its own room's store.
        @Test func theSummaryReadsARoomOtherThanTheOpenOne() async throws {
            let (model, _, _) = try await openGood()
            let plan = try await enter(model)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            let heights = Mutex<Set<Double>>([])
            model.pieceFitChecker = { piece, layout, variant, room, profile, preferred in
                heights.withLock { _ = $0.insert(room.room.ceilingHeight) }
                return StudioProductsTests.fits(piece, layout, variant, room, profile, preferred)
            }
            let summary = try #require(await model.productPlanSummary(room: "living-rect", variant: "good"))
            #expect(summary.variant == "good")
            #expect(summary.rows.map(\.id) == plan.rows.map(\.id))
            #expect(ProductPlanText.summary(summary) == ProductPlanText.summary(plan))
            // Checked in the living room, not in the bedroom that is open.
            let living = try house.store(forRoom: "living-rect").room().ceilingHeight
            #expect(heights.withLock { $0 } == [living])
            #expect(model.openRoom?.slug == "bedroom-rect" && model.mode == .edit && model.products == nil)
            #expect(await model.productPlanSummary(room: "no-such-room", variant: "good") == nil)
            #expect(await model.productPlanSummary(room: "living-rect", variant: "no-such-layout") == nil)
        }

        /// With no index written there is no plan to sum up, rather than one of nothing.
        @Test func theSummaryNeedsAnIndex() async throws {
            let (model, _, _) = try await openGood()
            model.suggestionStore = SuggestionStore(dataDirectory: try temporaryDirectory())
            #expect(await model.productPlanSummary(room: "living-rect", variant: "good") == nil)
        }

        /// The weak style term is the summed-up layout's own pieces', not the open layout's (decision 1067).
        @Test func aLayoutNotOpenIsRankedUnderItsOwnPieces() async throws {
            let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = StudioModel(house: house, playbook: playbook)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            model.suggestionStore = store
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.markPieceStyle("japandi", as: .typical, of: "harbor-sofa")
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            let room = try #require(model.openRoom).room
            let plain = try #require(model.session?.layout)
            await model.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece)))
            let styled = try #require(model.session?.layout)
            #expect(model.closestStyleID == "japandi")
            func closest(_ layout: Layout) -> String? {
                model.productPlanContext(
                    room: room, slug: "living-rect", variant: "other", layout: layout, store: store, thumbnails: false
                ).piecesProfile?.id
            }
            #expect(closest(styled) == "japandi")
            #expect(closest(plain) == nil)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(closest(plain) == nil)
            #expect(closest(styled) == "japandi")
        }

        // MARK: What the rows may do while a plan is out of date (decision 1233)

        /// Another layout's rows would act on the layout now shown, so they go at once.
        @Test func anotherVariantClearsTheRowsUntilItsPlanLands() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            model.setProductsRoomBudget("100")
            await model.waitForProductPlan()
            model.selectProductRow("sofa-1")
            let gate = FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            model.selectVariant("no-lamps")
            let state = try #require(model.products)
            #expect(state.plan == nil && state.isBuilding && state.awaitsPlan)
            #expect(state.thumbnails.isEmpty && state.credits.isEmpty && state.selectedRowID == nil)
            // The budget typed is the other layout's.
            #expect(state.roomBudgetText.isEmpty)
            gate.open()
            await model.waitForProductPlan()
            #expect(model.products?.plan?.variant == "no-lamps")
        }

        /// After an edit the rows stay, but act on nothing until the plan of the edited layout lands.
        @Test func rowsDoNothingWhileThePlanAwaitsAnEdit() async throws {
            let (model, store, _) = try await openGood()
            _ = try await enter(model)
            let sofa = try #require(proposal(model, "sofa-1"))
            let alternate = try #require(sofa.alternates.first)
            let gate = FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await model.apply(.remove(itemID: "armchair-1"))
            #expect(model.products?.awaitsPlan == true)
            #expect(row(model, "armchair-1") != nil)
            model.pinProduct(alternate.product.id, row: "sofa-1")
            model.dismissProduct(sofa.chosen.product.id)
            model.importProduct(sofa.chosen.product.id, row: "sofa-1")
            #expect(try store.pins(for: layoutKey).isEmpty)
            #expect(try !store.dismissed(profileID: nil).contains(sofa.chosen.product.id))
            #expect(model.listingRows.isEmpty)
            // Selecting still works, over the items still there.
            model.selectProductRow("armchair-1")
            #expect(model.selection.itemIDs == ["reading-chair-1"])
            gate.open()
            await model.waitForProductPlan()
            model.pinProduct(alternate.product.id, row: "sofa-1")
            #expect(try store.pins(for: layoutKey) == ["sofa-1": alternate.product.id])
            await model.waitForProductPlan()
        }

        /// Resize to Fit It is one undoable step, so Undo and Redo work in Products, and nothing else `editsAreOff`
        /// guards does.
        @Test func undoAndRedoWorkInProducts() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            #expect(!model.menuUndoIsOn && !model.menuRedoIsOn)
            await model.apply(.remove(itemID: "rug-1"))
            #expect(model.menuUndoIsOn && !model.menuRedoIsOn)
            #expect(model.editsAreOff)
            await model.undo()
            #expect(model.session?.layout.item("rug-1") != nil)
            #expect(!model.menuUndoIsOn && model.menuRedoIsOn)
            await model.redo()
            #expect(model.session?.layout.item("rug-1") == nil)
            await model.waitForProductPlan()
        }

        /// Import is off while the product is importing for the row, and on again once that import failed.
        @Test func aSecondClickOnImportStartsNothing() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            let sofa = try #require(proposal(model, "sofa-1"))
            let chosen = sofa.chosen.product.id
            #expect(!model.isImportingProduct(chosen, row: "sofa-1"))
            model.importProduct(chosen, row: "sofa-1")
            #expect(model.isImportingProduct(chosen, row: "sofa-1"))
            model.importProduct(chosen, row: "sofa-1")
            #expect(model.listingRows.count == 1)
            // Another product of the row is another import.
            let alternate = try #require(sofa.alternates.first).product.id
            #expect(!model.isImportingProduct(alternate, row: "sofa-1"))
            await model.waitForListing()
            guard case .failed? = model.listingRows.first?.phase else {
                Issue.record("expected the stand-in page to fail")
                return
            }
            #expect(!model.isImportingProduct(chosen, row: "sofa-1"))
        }

        /// The budget field's focus goes with Products, so the Edit menu reaches the layout again, and the inspector's own
        /// flag is not touched.
        @Test func leavingProductsEndsTheBudgetsTyping() async throws {
            let (model, _, _) = try await openGood()
            _ = try await enter(model)
            await model.apply(.remove(itemID: "rug-1"))
            await model.waitForProductPlan()
            #expect(model.editMenuReachesLayout)
            model.products?.isEditingBudget = true
            #expect(!model.editMenuReachesLayout)
            // The field keeps its focus while another layout's plan is built.
            model.selectVariant("no-lamps")
            await model.waitForProductPlan()
            #expect(model.products?.isEditingBudget == true)
            model.selectVariant("good")
            await model.waitForProductPlan()
            #expect(!model.editMenuReachesLayout)
            model.leaveProducts()
            #expect(model.editMenuReachesLayout && model.menuUndoIsOn)
            model.selectedItemID = "sofa-1"
            #expect(model.menuDeleteIsOn)
            model.isEditingText = true
            model.enterProducts()
            model.leaveProducts()
            #expect(model.isEditingText && !model.editMenuReachesLayout)
        }

        /// The reference is not drawn in Products, so the plan is not scaled to hold it.
        @Test func theHiddenReferenceDoesNotScaleThePlan() async throws {
            let project = try house.store(forRoom: "living-rect")
            var far = try project.layout(variant: "good")
            let plant = try #require(far.items.firstIndex { $0.id == "plant-1" })
            far.items[plant].position.x = -4
            _ = try project.addVariant(named: "far-plant", layout: far)
            let (model, _, _) = try await openGood()
            let alone = try #require(model.canvasRegion)
            model.referenceVariant = "far-plant"
            #expect(model.canvasRegion != alone)
            _ = try await enter(model)
            #expect(model.canvasRegion == alone)
            #expect(model.shownPlanKeys == ["living-rect", "good", ""])
            model.leaveProducts()
            #expect(model.referenceVariant == "far-plant" && model.canvasRegion != alone)
        }

        // MARK: Reading sizes on their own across the plan (decision 1232)

        /// A gap promises that sizes are read only while one of the row's products still will be.
        @Test func noReadIsPromisedOnceNoneWillHappen() async throws {
            let disallowed = "User-agent: *\nDisallow: /\n"
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(
                loader, transport: Self.readNetwork(shop: disallowed, other: disallowed), automatic: false)
            _ = try await enter(model)
            #expect(!model.readsSizes(inRow: "armchair-1"))
            model.setAutoReadsSizes(true)
            #expect(model.readsSizes(inRow: "armchair-1"))
            await settleReads(model)
            // Every page was refused by its host's robots.txt.
            #expect(loader.asked.isEmpty)
            #expect(!model.readsSizes(inRow: "armchair-1"))
            // A row with no unknown sizes promises nothing.
            #expect(!model.readsSizes(inRow: "coffee-table-1"))
        }

        /// A loader over `StudioAutoSizeReadTests.PermitPageLoader` that records, at each load, whether the page's host's
        /// `robots.txt` had been asked for already.
        final class RobotsFirstLoader: ProductPageLoading {
            let inner: StudioAutoSizeReadTests.PermitPageLoader
            let transport: StandInTransport
            private let unasked = Mutex<[URL]>([])
            var loadedBeforeRobots: [URL] { unasked.withLock { $0 } }

            init(_ inner: StudioAutoSizeReadTests.PermitPageLoader, transport: StandInTransport) {
                self.inner = inner
                self.transport = transport
            }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                let asked = transport.requests.contains {
                    $0.url.path() == "/robots.txt" && $0.url.host() == url.host()
                }
                if !asked { unasked.withLock { $0.append(url) } }
                return try await inner.load(url, progress: progress)
            }
        }

        /// A stand-in network whose `shop.example.com` answers `shop` and `other.example.com` answers `other`.
        static func readNetwork(
            shop: String = "User-agent: *\nDisallow: /cart\n", other: String = "User-agent: *\nDisallow: /cart\n"
        ) -> StandInTransport {
            let transport = StandInTransport()
            transport.stub("https://shop.example.com/robots.txt", .body(Data(shop.utf8)))
            transport.stub("https://other.example.com/robots.txt", .body(Data(other.utf8)))
            return transport
        }

        /// The small fixture house on `living-rect/good` with the made-up index, plus `armchairs` made-up armchairs whose
        /// feed gives no size on `other.example.com`, listing services over `loader` and `transport`, reading on its
        /// own set to `automatic` and the pause on an open `GatedClock`. Products is not yet open.
        private func openForReads(
            _ loader: any ProductPageLoading, transport: StandInTransport, automatic: Bool = true, armchairs: Int = 2
        ) async throws -> (StudioModel, SuggestionStore) {
            let model = StudioModel(house: house, playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            if armchairs > 0 {
                try store.updateProducts { products in
                    guard let model = products.first(where: { $0.sources.first?.itemID == "MU-0102" }) else {
                        return products
                    }
                    return products
                        + (1...armchairs).map { index in
                            var copy = model
                            copy.id = "made-up-unsized-armchair-\(index)"
                            copy.aliases = []
                            copy.identifiers = []
                            copy.name = "Made-Up Unsized Armchair \(index)"
                            copy.kindReading = .kind(.armchair)
                            copy.sources = [ProductSourceRef(source: "made-up", itemID: "UNSIZED-CHAIR-\(index)")]
                            copy.pageURL = "https://other.example.com/products/made-up-unsized-armchair-\(index)"
                            return copy
                        }
                }
            }
            model.suggestionStore = store
            model.pieceFitChecker = Self.fits
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            var services = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/product-group.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            services.pageLoader = loader
            services.transport = transport
            model.listingServices = services
            model.autoReadsSizes = automatic
            let clock = GatedClock()
            model.autoSizeReadSleep = { try await clock.sleep($0) }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return (model, store)
        }

        /// Waits for the plan, the run and every read and rebuild it set off.
        private func settleReads(_ model: StudioModel) async {
            await model.waitForProductPlan()
            await model.waitForAutoSizeReads()
            await model.waitForSizeReads()
            await model.waitForProductPlan()
            // A landing may start another run, and a run's end another.
            while model.isAutoReadingSizes || model.products?.isBuilding == true {
                await model.waitForAutoSizeReads()
                await model.waitForProductPlan()
            }
        }

        /// Waits, without pacing anything, until `condition` holds.
        private func until(_ condition: @MainActor () -> Bool) async throws {
            for _ in 0..<2_000 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("The condition never held.")
            throw CancellationError()
        }

        private func sizeUnknownIDs(_ plan: ProductPlan) -> [String] {
            SuggestionAutoSizeRead.readOrder(of: plan).flatMap { $0.sizeUnknown.map(\.product.id) }
        }

        @Test func productsReadsOnePageAtATimeAcrossRows() async throws {
            let transport = Self.readNetwork()
            let permits = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("product-group"), permits: 0)
            let loader = RobotsFirstLoader(permits, transport: transport)
            let (model, _) = try await openForReads(loader, transport: transport)
            let plan = try await enter(model)
            let rows = plan.rows.filter { !$0.sizeUnknown.isEmpty }
            #expect(rows.count >= 2)
            let order = SuggestionAutoSizeRead.plan(
                across: plan, readable: try #require(model.products?.autoReadable), skipping: { _ in false })
            #expect(Set(order.map(\.rowID)).count >= 2)
            // The first page waits; while it does, every row counts its products still to find.
            try await until { permits.asked.count == 1 && permits.waitingCount == 1 }
            #expect(model.isAutoReadingSizes)
            for row in rows {
                #expect(model.sizesBeingFound(inRow: row.id) == Set(row.sizeUnknown.map(\.product.id)).count)
            }
            permits.release(100)
            await settleReads(model)
            // In the plan's order, each page once, one at a time, each host's robots.txt before its first page.
            #expect(permits.asked == order.compactMap { URL(string: $0.product.pageURL) })
            #expect(permits.mostActive == 1)
            #expect(loader.loadedBeforeRobots.isEmpty)
            #expect(transport.requests.filter { $0.url.path() == "/robots.txt" }.count == 2)
            #expect(!model.isAutoReadingSizes)
            for row in rows { #expect(model.sizesBeingFound(inRow: row.id) == 0) }
            #expect(model.notice == nil)
        }

        @Test func leavingProductsStopsTheRead() async throws {
            let transport = Self.readNetwork()
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("product-group"), permits: 0)
            let (model, store) = try await openForReads(loader, transport: transport)
            // The script keeps one size read earlier (decision 986); nothing is added to it.
            let kept = try store.pageSizes()
            _ = try await enter(model)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            model.leaveProducts()
            #expect(!model.isAutoReadingSizes)
            #expect(model.sizeReads.isEmpty)
            let requests = transport.requests.count
            loader.release(100)
            await settleReads(model)
            #expect(loader.asked.count == 1)
            #expect(transport.requests.count == requests)
            #expect(try store.pageSizes() == kept)
        }

        @Test func aSizeReadInProductsRebuildsThePlan() async throws {
            let transport = Self.readNetwork()
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, store) = try await openForReads(loader, transport: transport, automatic: false, armchairs: 0)
            let before = try await enter(model)
            let sofa = try #require(before.rows.first { $0.id == "sofa-1" })
            let unknown = sofa.sizeUnknown.map(\.product.id)
            #expect(!unknown.isEmpty)
            model.setAutoReadsSizes(true)
            await settleReads(model)
            let plan = try #require(model.products?.plan)
            #expect(model.products?.isBuilding == false)
            for id in unknown {
                #expect(try store.pageSizes().contains { $0.productID == id })
                #expect(!sizeUnknownIDs(plan).contains(id))
            }
            #expect(row(model, "sofa-1")?.sizeUnknown.isEmpty == true)
            // A product sized from its page is now one the plan may propose: pinned, it is the row's proposal.
            model.pinProduct(unknown[0], row: "sofa-1")
            await model.waitForProductPlan()
            #expect(proposal(model, "sofa-1")?.chosen.product.id == unknown[0])
            #expect(proposal(model, "sofa-1")?.isPinned == true)
        }

        @Test func aDisallowedHostIsSkipped() async throws {
            let transport = Self.readNetwork(shop: "User-agent: *\nDisallow: /products/\n")
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(loader, transport: transport)
            _ = try await enter(model)
            await settleReads(model)
            // shop.example.com's pages are never loaded; other.example.com's are.
            #expect(!loader.asked.isEmpty)
            #expect(loader.asked.allSatisfy { $0.host() == "other.example.com" })
            #expect(transport.requests.filter { $0.url.path() == "/robots.txt" }.count == 2)
            #expect(!model.isAutoReadingSizes)
        }

        @Test func noReadStartsWithTheSettingOff() async throws {
            let transport = Self.readNetwork()
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(loader, transport: transport, automatic: false)
            let plan = try await enter(model)
            #expect(plan.rows.contains { !$0.sizeUnknown.isEmpty })
            await settleReads(model)
            #expect(loader.asked.isEmpty)
            #expect(transport.requests.isEmpty)
            #expect(!model.isAutoReadingSizes)
            for row in plan.rows { #expect(model.sizesBeingFound(inRow: row.id) == 0) }
        }

        /// Another variant is another opening: the page under way stops, and the reads start again for its own plan.
        @Test func choosingAnotherVariantStopsTheReadAndStartsItsOwn() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("product-group"), permits: 0)
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork())
            _ = try await enter(model)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            model.selectVariant("no-lamps")
            #expect(!model.isAutoReadingSizes)
            #expect(model.sizeReads.isEmpty)
            try await until { loader.asked.count == 2 && loader.waitingCount == 1 }
            #expect(model.sizeReads.values.map(\.target.variant) == ["no-lamps"])
            loader.release(100)
            await settleReads(model)
            #expect(loader.mostActive == 1)
            #expect(model.products?.plan?.variant == "no-lamps")
        }

        /// Read Size from Page in Products reads for the items of the row that lists the product, and says what it read.
        @Test func aClickInProductsReadsForTheRowsItems() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("product-group"), permits: 0)
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork(), automatic: false)
            _ = try await enter(model)
            let id = "made-up-unsized-armchair-1"
            #expect(model.readSuggestionSize(id))
            #expect(model.sizeReads[id]?.target.itemIDs == ["armchair-1", "reading-chair-1"])
            #expect(model.sizesBeingFound(inRow: "armchair-1") == 1)
            #expect(model.sizesBeingFound(inRow: "sofa-1") == 0)
            loader.release()
            await settleReads(model)
            #expect(loader.asked.count == 1)
            #expect(model.sizesBeingFound(inRow: "armchair-1") == 0)
            // The made-up page gives a sofa's width, so the size stays held out; the rebuilt plan lists it as read.
            let read = try #require(row(model, "armchair-1")?.sizeUnknown.first { $0.product.id == id })
            #expect(read.pageSize != nil)
            #expect(model.notice?.message.contains("far outside the kind's usual size") == true)
        }

        /// A row's count is redrawn when a run ends having read nothing, so its last line goes.
        @Test func aRowsCountIsObservedToEndWhenEveryPageIsSkipped() async throws {
            let disallowed = "User-agent: *\nDisallow: /\n"
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(
                loader, transport: Self.readNetwork(shop: disallowed, other: disallowed), automatic: false)
            _ = try await enter(model)
            model.setAutoReadsSizes(true)
            let changed = Mutex(false)
            let counted = withObservationTracking {
                model.sizesBeingFound(inRow: "armchair-1")
            } onChange: {
                changed.withLock { $0 = true }
            }
            #expect(counted > 0)
            await settleReads(model)
            #expect(loader.asked.isEmpty)
            #expect(model.sizesBeingFound(inRow: "armchair-1") == 0)
            #expect(changed.withLock { $0 })
        }

        /// The armchairs and their unsized products, on `other.example.com`, taken out of the layout as one step.
        private func removeArmchairs(_ model: StudioModel) async {
            await model.apply(
                [.remove(itemID: "armchair-1"), .remove(itemID: "reading-chair-1")], named: "Remove Armchairs")
            await model.waitForProductPlan()
        }

        private func armchairPages(_ asked: [URL]) -> [URL] { asked.filter { $0.host() == "other.example.com" } }

        /// A page that gives no size rebuilds no plan, so only the run's end can take up what an edit added.
        @Test func productsAddedDuringARunAreReadWhenItEnds() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("paint-generic"), permits: 0)
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork())
            let clock = GatedClock()
            model.autoSizeReadSleep = { try await clock.sleep($0) }
            await removeArmchairs(model)
            _ = try await enter(model)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            await model.undo()
            await model.waitForProductPlan()
            #expect(row(model, "armchair-1")?.sizeUnknown.isEmpty == false)
            loader.release(100)
            await settleReads(model)
            #expect(armchairPages(loader.asked).count == 2)
            #expect(Set(loader.asked).count == loader.asked.count)
            #expect(loader.mostActive == 1)
            // The pause goes before every page but the first, the restarted run's first included.
            #expect(clock.sleeps == Array(repeating: SuggestionAutoSizeRead.pause, count: loader.asked.count - 1))
        }

        /// Products a run passed over because their items were gone are read once the items are back.
        @Test func productsOfItemsRemovedAndRestoredAreRead() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("paint-generic"), permits: 0)
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork())
            _ = try await enter(model)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            #expect(armchairPages(loader.asked).isEmpty)
            await removeArmchairs(model)
            loader.release(100)
            await settleReads(model)
            #expect(armchairPages(loader.asked).isEmpty)
            await model.undo()
            await settleReads(model)
            #expect(armchairPages(loader.asked).count == 2)
            #expect(Set(loader.asked).count == loader.asked.count)
        }

        /// Import All starts what the owner was asked about, though a size read since rebuilt the plan without it, but
        /// not a row placed or started since.
        @Test func importAllStartsWhatWasAskedAfterASizeRead() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, store) = try await openForReads(loader, transport: Self.readNetwork(), automatic: false)
            _ = try await enter(model)
            let asked = model.importAllRows
            let sofa = try #require(asked.first { $0.rowID == "sofa-1" }).candidate.product
            let started = try #require(asked.first { !["sofa-1", "armchair-1"].contains($0.rowID) })
            #expect(asked.contains { $0.rowID == "armchair-1" })

            let gate = FitGate()
            model.pieceFitChecker = gate.checker
            try store.dismiss(productID: sofa.id, profileID: nil)
            #expect(model.readSuggestionSize("made-up-unsized-armchair-1"))
            try await until { gate.calls > 0 }
            // The size read builds the plan again; the layout is the same, so the rows shown may still be imported.
            #expect(model.products?.isBuilding == true)
            #expect(model.importAllCount == asked.count)
            gate.open()
            await settleReads(model)
            #expect(proposal(model, "sofa-1")?.chosen.product.id != sofa.id)

            model.importProduct(started.candidate.product.id, row: started.rowID)
            let chair = PieceAssignment(try #require(model.pieces.first { $0.id == "reading-lounge-chair" }))
            await model.apply(
                ["armchair-1", "reading-chair-1"].map { .setPiece(itemID: $0, piece: chair) }, named: "Choose Piece")
            await model.waitForProductPlan()
            let before = model.listingRows.count
            model.importAllProducts(asked)
            #expect(model.listingRows.count == before + asked.count - 2)
            #expect(model.listingRows.contains { $0.url.absoluteString == sofa.pageURL })
            #expect(!model.listingRows.contains { $0.target?.itemIDs.contains("armchair-1") == true })
            await model.waitForListing()
        }

        @Test func resizeGoesOnWhileASizeReadRebuildsThePlan() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, store) = try await openForReads(loader, transport: Self.readNetwork(), automatic: false)
            _ = try addTallBookshelf(to: store)
            _ = try await enter(model)
            guard case .offered(_, let size, _)? = row(model, "bookshelf-1")?.resize else {
                Issue.record("\(String(describing: row(model, "bookshelf-1")))")
                return
            }
            let gate = FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            #expect(model.readSuggestionSize("made-up-unsized-armchair-1"))
            try await until { gate.calls > 0 }
            await model.resizeToProduct(row: "bookshelf-1")
            #expect(model.session?.layout.item("bookshelf-1")?.size == size)
            // The layout changed now, so nothing acts on the plan shown until its own lands.
            #expect(model.importAllCount == 0)
            gate.open()
            await settleReads(model)
            #expect(model.importAllCount > 0)
        }

        /// Sizes kept faster than plans build still land: each waits for the build under way, then one build reads all.
        @Test func aSizeReadWaitsForTheBuildUnderWay() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork(), automatic: false)
            _ = try await enter(model)
            let gate = FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            #expect(model.readSuggestionSize("made-up-unsized-armchair-1"))
            try await until { gate.calls > 0 }
            let generation = model.productsGeneration
            #expect(model.readSuggestionSize("made-up-unsized-armchair-2"))
            await model.waitForSizeReads()
            #expect(model.productsGeneration == generation)
            gate.open()
            await settleReads(model)
            #expect(model.productsGeneration == generation + 1)
            let read = try #require(row(model, "armchair-1")).sizeUnknown.filter { $0.pageSize != nil }
            #expect(
                Set(read.map(\.product.id)).isSuperset(of: ["made-up-unsized-armchair-1", "made-up-unsized-armchair-2"])
            )
        }

        /// A group whose first item is gone while its plan is being built is read for the items left.
        @Test func aClickReadsForTheRowsItemsStillInTheLayout() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let (model, _) = try await openForReads(loader, transport: Self.readNetwork(), automatic: false)
            _ = try await enter(model)
            let gate = FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await model.apply(.remove(itemID: "armchair-1"))
            try await until { gate.calls > 0 }
            #expect(model.readSuggestionSize("made-up-unsized-armchair-1"))
            #expect(model.sizeReads["made-up-unsized-armchair-1"]?.target.itemIDs == ["reading-chair-1"])
            gate.open()
            await settleReads(model)
        }

        /// A room change drops the session for a moment, and with it what a read would be for.
        @Test func noReadStartsWithoutASession() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(try StudioAutoSizeReadTests.page("product-group"))
            let transport = Self.readNetwork()
            let (model, _) = try await openForReads(loader, transport: transport, automatic: false)
            _ = try await enter(model)
            model.sessions[StudioModel.key("living-rect", "good")] = nil
            model.setAutoReadsSizes(true)
            #expect(!model.isAutoReadingSizes)
            #expect(transport.requests.isEmpty && loader.asked.isEmpty)
        }

        // MARK: The launch's flags (decision 1235)

        /// `living-rect/good` over `Fixtures/studio/products-script.json`, with the studio's own fit check.
        private func openScripted(_ loader: (any ProductPageLoading)? = nil) async throws
            -> (StudioModel, SuggestionStore)
        {
            let (model, store) = try await openForReads(
                loader ?? CountingPageLoader(), transport: Self.readNetwork(), automatic: false, armchairs: 0)
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/products-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.pieceFitChecker = StudioModel(house: house, playbook: nil).pieceFitChecker
            return (model, store)
        }

        /// The script's made-up products give the screenshots each outcome `suggestion-script.json` lacks: a resize
        /// offered, one refused, and an item whose only products have no size.
        @Test func theProductsScriptShowsEveryGap() async throws {
            let (model, _) = try await openScripted()
            await model.openProducts(for: ProductsLaunch(flags: [.products]), environment: [:])
            guard case .offered? = row(model, "table-lamp-1")?.resize else {
                Issue.record("\(String(describing: row(model, "table-lamp-1")))")
                return
            }
            guard case .refused? = row(model, "plant-1")?.resize else {
                Issue.record("\(String(describing: row(model, "plant-1")))")
                return
            }
            guard case .gap(.sizesUnknown(count: 2))? = row(model, "ceiling-light-1")?.content else {
                Issue.record("\(String(describing: row(model, "ceiling-light-1")))")
                return
            }
            #expect(row(model, "armchair-1")?.count == 2)
            #expect(model.notice == nil)
        }

        @Test func theLaunchSetsThePinTheBudgetAndTheRow() async throws {
            let (model, store) = try await openScripted()
            let sofa = try #require(try store.products().first { $0.sources.first?.itemID == "MU-0001" })
            await model.openProducts(
                for: ProductsLaunch(
                    flags: [.products, .pin, .roomBudget, .select], selectedItem: "reading-chair-1",
                    pins: [.init(itemID: "sofa-1", productID: sofa.id)], roomBudget: 4000),
                environment: [:])
            #expect(proposal(model, "sofa-1")?.chosen.product.id == sofa.id)
            #expect(proposal(model, "sofa-1")?.isPinned == true)
            #expect(try store.pins(for: layoutKey) == ["sofa-1": sofa.id])
            #expect(try store.roomBudget(for: layoutKey) == Money(amount: 4000, currency: "USD"))
            #expect(model.products?.plan?.total.budget == Money(amount: 4000, currency: "USD"))
            // The row that holds the item, which the group's first item names.
            #expect(model.products?.selectedRowID == "armchair-1")
            #expect(model.products?.revealedRowID == "armchair-1")
            #expect(model.notice == nil)
        }

        @Test func theLaunchSaysWhichRowItCannotSelect() async throws {
            let (model, _) = try await openScripted()
            await model.openProducts(
                for: ProductsLaunch(flags: [.products, .select], selectedItem: "tv-1"), environment: [:])
            #expect(model.products?.plan != nil)
            #expect(model.notice?.message.contains("tv-1") == true)
        }

        @Test func theLaunchExportsOnlyUnderTheDataDirectory() async throws {
            let (model, store) = try await openScripted()
            let launch = ProductsLaunch(flags: [.products, .export])
            await model.openProducts(for: launch, environment: [:])
            #expect(model.notice?.message.contains("ATELIER_DATA_DIR") == true)
            let data = try temporaryDirectory()
            await model.openProducts(for: launch, environment: ["ATELIER_DATA_DIR": data.path])
            let written = ShoppingList.fileURLs(dataDirectory: data, roomSlug: "living-rect", variant: "good")
            #expect(try String(contentsOf: written.markdown, encoding: .utf8).contains("sofa-1"))
            #expect(try String(contentsOf: written.csv, encoding: .utf8).hasPrefix("section,"))
            let script = store.root.deletingLastPathComponent().appending(path: "exports")
            #expect(!FileManager.default.fileExists(atPath: script.path))
        }

        @Test func theLaunchOpensTheListBeingRead() async throws {
            let loader = StudioAutoSizeReadTests.PermitPageLoader(
                try StudioAutoSizeReadTests.page("product-group"), permits: 0)
            let (model, _) = try await openScripted(loader)
            await model.openProducts(for: ProductsLaunch(flags: [.products, .autoRead]), environment: [:])
            // Rows with a gap are read first (decision 1232).
            #expect(model.products?.shownSizeUnknown == ["ceiling-light-1"])
            #expect(model.products?.revealedRowID == "ceiling-light-1")
            #expect(model.sizesBeingFound(inRow: "ceiling-light-1") == 2)
            model.leaveProducts()
            loader.release(100)
        }

        @Test func theLaunchAsksImportAllAndStartsNothing() async throws {
            let (model, _) = try await openScripted()
            await model.openProducts(for: ProductsLaunch(flags: [.products, .importAll]), environment: [:])
            #expect(model.products?.importAllAsked?.isEmpty == false)
            #expect(model.listingRows.isEmpty)
        }
    }
#endif
