#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A piece linked to a catalog entry whose model it lacks (decision 835): the cause (a piece saved before its page
    /// model failed to attach), an import of the product giving the house's piece the model, never a second piece, the
    /// review's words, and Use the Saved Model… for a piece left without it. Over scripted services, a made-up page and
    /// a catalog in a temporary folder.
    @MainActor
    final class StudioSavedModelTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private static let page = "listings/pages/jsonld-product-3dmodel.page.json"
        private static let url = URL(string: "https://shop.example.com/p/made-up-lounge-chair/")!

        /// A model over services whose catalog holds the page's entry with its model, and that entry.
        private func cataloged() async throws -> (StudioModel, ScriptedListingServices, CatalogEntry) {
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: Self.page, cataloged: true), fixtures: try FixtureCatalog(),
                assets: assets, catalogURL: directory.appending(path: "catalog"))
            try await scripted.primeCatalog(url: Self.url, workFolder: directory.appending(path: "prime"))
            let entry = try #require(try scripted.services.catalog.entries().first)
            #expect(scripted.services.catalog.modelURL(for: entry) != nil)
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            return (model, scripted, entry)
        }

        /// A piece in the house linked to `entry`, as one saved before its model attached is.
        @discardableResult
        private func linkedPiece(to entry: CatalogEntry, in model: StudioModel, withModel: Bool = false) throws -> Piece
        {
            let catalog = PieceCatalog(house: house)
            var piece = try catalog.add(
                PieceDraft(
                    name: "Made-Up Lounge Chair", kind: .armchair,
                    size: ItemSize(width: 0.8, depth: 0.8, height: 0.8), status: .owned, catalogEntryID: entry.id))
            if withModel { piece = try catalog.attachModel(from: assets.model, to: piece.id) }
            model.reloadPieces(readingPlacements: false)
            return piece
        }

        /// Adds the page's row, waits for its search and opens its sheet.
        @discardableResult
        private func open(_ model: StudioModel) async throws -> UUID {
            let id = try #require(model.startListing(url: Self.url))
            await model.waitForListing()
            model.openListingRow(id)
            return id
        }

        /// Ends the placing step and sets the piece sheet's size to the model's at its turn, its depth multiplied by
        /// `depthStretch`.
        private func finishPlacing(_ model: StudioModel, depthStretch: Double = 1) async throws {
            await model.waitForCapture()
            guard case .placing? = model.captureSheet?.phase else {
                Issue.record("expected the placing step, got \(String(describing: model.captureSheet?.phase))")
                return
            }
            await model.finishCapture()
            let pending = try #require(model.pieceSheet?.pendingModel)
            model.updateForm { form in
                let unit = form.unit
                form.set(.width, to: PieceForm.format(pending.size.width, in: unit))
                form.set(.depth, to: PieceForm.format(pending.size.depth * depthStretch, in: unit))
                form.set(.height, to: PieceForm.format(pending.size.height, in: unit))
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
        }

        /// Deleting promises a free model only when this Mac's product catalog has it (decision 2013).
        @Test func deletingPromisesASavedModelOnlyWhenThisMacHasIt() async throws {
            let (model, _, entry) = try await cataloged()
            let piece = try linkedPiece(to: entry, in: model, withModel: true)
            model.requestPieceDeletion(piece.id)
            #expect(model.pieceDeletionText?.message.contains("at no charge") == true)
            model.pendingPieceDeletion = nil

            // Another Mac's catalog, which lacks the product.
            let elsewhere = try ScriptedListingServices(
                script: ListingScript(page: Self.page), fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "other-catalog"))
            model.listingServices = elsewhere.services
            model.requestPieceDeletion(piece.id)
            #expect(model.pendingPieceDeletion == piece.id)
            #expect(model.pieceDeletionText?.message.contains("at no charge") == false)
        }

        // MARK: The cause

        /// The owner's case, made up: the piece's width and depth stretch the page's model at its turn past the bound,
        /// so the copy scaled to the piece's size is refused. Save used to write the piece, linked to the entry, and
        /// only then fail to attach the model, leaving the piece without it; now Save refuses before writing anything.
        @Test func aSizeThatStretchesThePagesModelIsRefusedBeforeThePieceIsSaved() async throws {
            let (model, _, entry) = try await cataloged()
            try await open(model)
            model.continueToPlacing()
            try await finishPlacing(model, depthStretch: 3)
            let before = model.pieces.count
            #expect(throws: PieceModelNormalizeError.self) { try model.savePiece() }
            await model.waitForPendingAttach()
            model.reloadPieces(readingPlacements: false)
            #expect(model.pieces.count == before)
            #expect(!model.pieces.contains { $0.catalogEntryID == entry.id })
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.pendingModel != nil)
            #expect(sheet.saveProblem?.contains("does not fit this size") == true)
            // Within the bound, the same sheet saves the piece with its model.
            model.updateForm { form in
                let pending = sheet.pendingModel!
                form.set(.depth, to: PieceForm.format(pending.size.depth, in: form.unit))
            }
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            #expect(piece.modelFile != nil)
        }

        /// A made-up full bed, 2.1 m long, 1.4 m wide and 1.1 m high at its headboard, lying with its length along x,
        /// as the owner's beds' models lay at the turn they saved: the page's width (the short side, across the foot)
        /// and depth (the length) are the other way round, so the scaled copy would stretch it 2.25 times. Save says
        /// so and writes nothing.
        @Test func aBedTurnedAcrossItsPagesSizeIsRefused() async throws {
            var bed = assets
            bed.model = directory.appending(path: "made-up-bed.usdz")
            try SyntheticPieceModel.write(
                [
                    SyntheticPieceModel.Box(
                        min: SIMD3(-1.05, 0.1, -0.7), max: SIMD3(0.95, 0.45, 0.7),
                        color: SyntheticPieceModel.chairFabric),
                    SyntheticPieceModel.Box(
                        min: SIMD3(0.95, 0, -0.7), max: SIMD3(1.05, 1.1, 0.7), color: SyntheticPieceModel.chairWood),
                ], to: bed.model)
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: Self.page, cataloged: true), fixtures: try FixtureCatalog(), assets: bed,
                catalogURL: directory.appending(path: "catalog"))
            try await scripted.primeCatalog(url: Self.url, workFolder: directory.appending(path: "prime"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            try await open(model)
            model.continueToPlacing()
            try await finishPlacing(model)
            let pending = try #require(model.pieceSheet?.pendingModel)
            #expect(abs(pending.size.width - 2.1) < 0.01 && abs(pending.size.depth - 1.4) < 0.01)
            model.updateForm { form in
                form.setKind(.bed)
                form.set(.width, to: PieceForm.format(1.4, in: form.unit))
                form.set(.depth, to: PieceForm.format(2.1, in: form.unit))
            }
            #expect(throws: PieceModelNormalizeError.self) { try model.savePiece() }
            #expect(!model.pieces.contains { $0.kind == .bed })
            #expect(model.pieceSheet?.saveProblem?.contains("does not fit this size") == true)
        }

        /// A generated bed is not to scale: a page that gives only its height scales the model's width and depth with
        /// it, rather than leave the model's own 1 m length beside a full bed's height (the owner's second bed).
        @Test func aSizeThePageLeavesOutScalesWithTheOnesItGives() {
            let generated = ItemSize(width: 0.8, depth: 1.0, height: 0.4)
            let filled = StudioModel.listingSize(width: nil, depth: nil, height: 1.0, model: generated)
            #expect(abs(filled.width - 2.0) < 1e-9 && abs(filled.depth - 2.5) < 1e-9 && filled.height == 1.0)
            #expect(PieceModelNormalizer.stretch(from: generated, to: filled) == nil)
            // The model's own length beside the page's height is the stretch that was refused.
            #expect(
                PieceModelNormalizer.stretch(from: generated, to: ItemSize(width: 0.8, depth: 1.0, height: 1.0)) != nil)
            // Given every size, the page's stand; given none, the model's.
            let page = ItemSize(width: 1.4, depth: 2.1, height: 1.1)
            #expect(StudioModel.listingSize(width: 1.4, depth: 2.1, height: 1.1, model: generated) == page)
            #expect(StudioModel.listingSize(width: nil, depth: nil, height: nil, model: generated) == generated)
        }

        // MARK: An import of a piece the house has

        /// An import whose model the catalog has, of a piece the house has without it, gives that piece the model and
        /// makes no second piece.
        @Test func anImportGivesTheHousesPieceTheModel() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            try await open(model)
            #expect(model.listingHousePiece?.id == bare.id)
            #expect(ListingSheetText.placeButton(entry: entry, housePiece: bare) == "Add Model to Piece…")
            model.continueToPlacing()
            #expect(model.captureSheet?.returnTo?.pieceID == bare.id)
            try await finishPlacing(model)
            #expect(model.pieceSheet?.pieceID == bare.id)
            try model.savePiece()
            await model.waitForPendingAttach()
            let linked = model.pieces.filter { $0.catalogEntryID == entry.id }
            #expect(linked.count == 1)
            #expect(linked.first?.id == bare.id)
            #expect(linked.first?.modelFile != nil)
            #expect(try PieceCatalog(house: house).modelURL(for: try #require(linked.first)).get() != nil)
            // Saving ended the import.
            #expect(model.listingRows.isEmpty)
        }

        /// An import of a piece the house has with its model ends, and opens that piece: no duplicate.
        @Test func anImportOfAPieceWithItsModelOpensIt() async throws {
            let (model, _, entry) = try await cataloged()
            let modeled = try linkedPiece(to: entry, in: model, withModel: true)
            try await open(model)
            #expect(ListingSheetText.placeButton(entry: entry, housePiece: modeled) == "Open Piece")
            let before = model.pieces.count
            model.continueToPlacing()
            #expect(model.captureSheet == nil)
            #expect(model.pieceSheet?.pieceID == modeled.id)
            #expect(model.listingRows.isEmpty)
            #expect(model.pieces.count == before)
        }

        /// Add as New Piece… makes a second piece even when the house has one linked to the entry, and leaves the
        /// linked piece as it was.
        @Test func addAsNewPieceMakesASecondPiece() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            try await open(model)
            model.continueToPlacing(asNewPiece: true)
            #expect(model.captureSheet?.returnTo?.pieceID == nil)
            try await finishPlacing(model)
            try model.savePiece()
            await model.waitForPendingAttach()
            let linked = model.pieces.filter { $0.catalogEntryID == entry.id }
            #expect(linked.count == 2)
            #expect(model.pieces.first { $0.id == bare.id }?.modelFile == nil)
        }

        /// Add Model to Piece… finishes the model to the piece's own selection, not the page's.
        @Test func theLinkedPiecesSelectionIsTheOneFinished() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            let own = ProductSelection(
                options: [SelectedOption(name: "Made-up cover", value: "Made-Up Moss", role: .fabric)],
                handedness: nil, variantSKU: nil, variantURL: nil, sources: [.controls])
            var piece = bare
            piece.selection = own
            try PieceCatalog(house: house).update(piece)
            model.reloadPieces(readingPlacements: false)
            try await open(model)
            model.continueToPlacing()
            #expect(model.captureSheet?.listing?.selection == own)
            #expect(model.captureSheet?.returnTo?.selection == own)
        }

        /// A piece deleted while its sheet was open is not added again silently: Save says so, and the next Save adds
        /// it as a new piece.
        @Test func aPieceDeletedMeanwhileIsOfferedAsNew() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            try await open(model)
            model.continueToPlacing()
            try await finishPlacing(model)
            try PieceCatalog(house: house).remove(bare.id)
            #expect(throws: PieceCatalogError.self) { try model.savePiece() }
            #expect(model.pieceSheet?.saveProblem == PieceSheetText.deletedMeanwhile)
            #expect(model.pieceSheet?.pieceID == nil)
            try model.savePiece()
            await model.waitForPendingAttach()
            #expect(model.pieces.contains { $0.catalogEntryID == entry.id && $0.modelFile != nil })
        }

        /// A piece given a model while its sheet was open keeps it until the owner saves again.
        @Test func aModelGainedMeanwhileIsReplacedOnlyWhenAskedTwice() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            try await open(model)
            model.continueToPlacing()
            try await finishPlacing(model)
            try PieceCatalog(house: house).attachModel(from: assets.model, to: bare.id)
            let before = try Data(
                contentsOf: try PieceCatalog(house: house).modelURL(
                    for: try #require(
                        try PieceCatalog(house: house).piece(bare.id))
                ).get())
            #expect(throws: PieceSheetSaveRefusal.gainedModel) { try model.savePiece() }
            #expect(model.pieceSheet?.saveProblem == PieceSheetText.gainedModelMeanwhile)
            try model.savePiece()
            await model.waitForPendingAttach()
            let after = try Data(
                contentsOf: try PieceCatalog(house: house).modelURL(
                    for: try #require(
                        try PieceCatalog(house: house).piece(bare.id))
                ).get())
            #expect(after != before)
        }

        /// A model that fails to attach after Save is said in the piece's sheet until one attaches, not only in a
        /// passing notice; the turn went back to the entry, since the piece was saved.
        @Test func anAttachFailureStaysInThePiecesSheet() async throws {
            let (model, scripted, entry) = try await cataloged()
            try await open(model)
            model.continueToPlacing()
            try await finishPlacing(model)
            // `pieces/models` as a file, so the copy cannot be written.
            let models = PieceCatalog(house: house).url.appending(path: "models")
            try? FileManager.default.removeItem(at: models)
            try Data().write(to: models)
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            #expect(piece.modelFile == nil)
            let problem = try #require(model.attachProblems[piece.id])
            #expect(problem.contains("was not attached"))
            #expect(PieceSheetText.attachProblem(problem).hasSuffix("Use the Saved Model… to place it again."))
            #expect(try scripted.services.catalog.entries().first { $0.id == entry.id }?.planOutline != nil)
            // The repair offers the saved model, and once the folder is back, attaches it and clears the line.
            try FileManager.default.removeItem(at: models)
            model.openPiece(piece.id)
            await model.waitForSavedModelLookup()
            #expect(model.pieceSheet?.savedModel?.id == entry.id)
            model.useSavedModel()
            try await finishPlacing(model)
            try model.savePiece()
            await model.waitForPendingAttach()
            #expect(model.attachProblems[piece.id] == nil)
            #expect(model.pieces.first { $0.id == piece.id }?.modelFile != nil)
        }

        /// Canceling the piece sheet after placing leaves the entry's turn as it was.
        @Test func aCanceledPlacingDoesNotWriteTheTurn() async throws {
            let (model, scripted, entry) = try await cataloged()
            try await open(model)
            model.continueToPlacing()
            await model.waitForCapture()
            model.turnCapture(by: 90)
            await model.waitForCapture()
            await model.finishCapture()
            model.dismissPieceSheet()
            let read = try #require(try scripted.services.catalog.entries().first { $0.id == entry.id })
            #expect(read.frontTurnDegrees == entry.frontTurnDegrees)
            #expect(read.planOutline == entry.planOutline)
        }

        // MARK: The words

        /// The model line says a model is saved, not "In your catalog", and the house line says whether the house has
        /// the piece and whether it has the model.
        @Test func theReviewSaysWhatWasFoundAndWhatTheHouseHas() {
            let entry = CatalogEntry(
                id: "made-up-shelf", identifiers: [], name: "Made-Up Shelf",
                productURL: "https://shop.example.com/p/made-up-shelf/",
                provenance: .pageModel(url: "https://models.example.com/shelf.usdz"),
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
            let search = ModelSearch(result: .inCatalog(entry), notes: [])
            #expect(ListingSheetText.modelLine(search) == "A model for this product is already saved")
            var piece = Piece(
                id: "made-up-shelf", name: "Made-Up Shelf", kind: .bookshelf,
                size: ItemSize(width: 0.8, depth: 0.3, height: 1.8), status: .owned,
                catalogEntryID: entry.id)
            #expect(ListingSheetText.houseLine(nil) == nil)
            #expect(
                ListingSheetText.houseLine(piece)
                    == "Your house has this piece, Made-Up Shelf, without the model. Placing adds the model to it.")
            piece.modelFile = Piece.modelFileName(for: piece.id)
            #expect(ListingSheetText.houseLine(piece) == "Your house has this piece, Made-Up Shelf, with the model.")
            #expect(ListingSheetText.placeButton(entry: nil, housePiece: nil) == "Add Piece")
            #expect(ListingSheetText.placeButton(entry: entry, housePiece: nil) == "Confirm Fields…")
        }

        /// A page whose viewer control gave no model says so only while no model was found by another route.
        @Test func theViewerNoteGoesOnceAModelIsFound() {
            let note = ListingNotes.viewerGaveNoModel("View in 3D")
            #expect(note == "Drawing Room clicked the page's \"View in 3D\" button and no model arrived.")
            let review = ListingReview(
                listing: ProductListing(productURL: "https://shop.example.com/p/made-up-shelf/"),
                proposal: PieceFormProposal(), notes: [note, "Made-up other note."])
            let entry = CatalogEntry(
                id: "made-up-shelf", identifiers: [], name: "Made-Up Shelf",
                productURL: "https://shop.example.com/p/made-up-shelf/",
                provenance: .pageModel(url: "https://models.example.com/shelf.usdz"),
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
            let found = ModelSearch(result: .inCatalog(entry), notes: [])
            #expect(ListingNotes.shown(review: review, search: found) == ["Made-up other note."])
            let none = ModelSearch(result: .none(reason: "Made-up reason."), notes: [])
            #expect(ListingNotes.shown(review: review, search: none) == [note, "Made-up other note."])
        }

        // MARK: The repair

        /// A piece left without the model its entry has offers Use the Saved Model…, whose placing step returns to the
        /// piece's sheet; saving attaches the model to that piece.
        @Test func useTheSavedModelRepairsAPieceWithoutIt() async throws {
            let (model, _, entry) = try await cataloged()
            let bare = try linkedPiece(to: entry, in: model)
            model.openPiece(bare.id)
            await model.waitForSavedModelLookup()
            #expect(model.pieceSheet?.savedModel?.id == entry.id)
            model.useSavedModel()
            #expect(model.pieceSheet == nil)
            #expect(model.captureSheet?.listing?.entryID == entry.id)
            try await finishPlacing(model)
            #expect(model.pieceSheet?.pieceID == bare.id)
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.id == bare.id })
            #expect(piece.modelFile != nil)
            #expect(model.pieces.filter { $0.catalogEntryID == entry.id }.count == 1)
            // With its model, the piece is offered nothing.
            model.openPiece(bare.id)
            await model.waitForSavedModelLookup()
            #expect(model.pieceSheet?.savedModel == nil)
        }

        /// A piece with no catalog entry, or whose entry is not in the catalog, is offered nothing.
        @Test func onlyALinkedPieceWhoseEntryHasAModelIsOffered() async throws {
            let (model, _, _) = try await cataloged()
            let catalog = PieceCatalog(house: house)
            let plain = try catalog.add(
                PieceDraft(name: "Made-Up Stool", kind: .other, size: ItemSize(width: 0.4, depth: 0.4, height: 0.5)))
            let unknown = try catalog.add(
                PieceDraft(
                    name: "Made-Up Bench", kind: .other, size: ItemSize(width: 1.2, depth: 0.4, height: 0.5),
                    catalogEntryID: "made-up-missing-entry"))
            model.reloadPieces(readingPlacements: false)
            #expect(await StudioModel.savedModel(for: plain, in: model.listingServices?.catalog) == nil)
            #expect(await StudioModel.savedModel(for: unknown, in: model.listingServices?.catalog) == nil)
        }
    }
#endif
