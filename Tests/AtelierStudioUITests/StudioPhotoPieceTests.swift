#if os(macOS)
    import AtelierCore
    import AtelierTestSupport
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// New Piece from a Photo… (decision 2103) over scripted services and drawn photos: no page, generation or Keychain
    /// is real.
    @MainActor
    final class StudioPhotoPieceTests {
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

        private func scripted(_ generator: ListingScript.Generator = .done, spent: Decimal = 0) throws
            -> ScriptedListingServices
        {
            let script = ListingScript(
                page: "listings/pages/jsonld-product-3dmodel.page.json", generator: generator, spentUSD: spent)
            return try ScriptedListingServices(
                script: script, fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "catalog"))
        }

        private func model(_ scripted: ScriptedListingServices) -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            return model
        }

        private func photo() throws -> URL {
            try ListingScriptAssets.ownPhoto(into: directory.appending(path: "mine"))
        }

        private var catalog: LocalProductCatalog { LocalProductCatalog(url: directory.appending(path: "catalog")) }

        /// Starts a row for `files` and waits for its offer, its sheet up.
        @discardableResult
        private func start(_ model: StudioModel, _ files: [URL]) async throws -> UUID {
            model.openPhotoPiece()
            let id = try #require(model.startPhotoPiece(files: files))
            await model.waitForListing(id)
            return id
        }

        private func isGenerating(_ model: StudioModel, _ id: UUID) -> Bool {
            if case .generating? = model.listingRow(id)?.phase { return true }
            return false
        }

        // MARK: The sheet and the row

        @Test func theSheetsPhotosBecomeARowWithAnOffer() async throws {
            let services = try scripted()
            let model = model(services)
            model.openPhotoPiece()
            #expect(model.isAnySheetOpen && !model.canAddFromProductPage)
            let id = try #require(model.startPhotoPiece(files: [try photo()]))
            #expect(model.photoPiece == nil && model.openListingRowID == id)
            await model.waitForListing()
            let row = try #require(model.listingRow(id))
            #expect(row.isFromPhotos && row.name == "my-chair")
            guard case .offer(let offer, let selected) = row.phase else {
                Issue.record("expected an offer, got \(row.phase)")
                return
            }
            #expect(offer.photos.count == 1 && selected == 0)
            #expect(model.earlierPhotoModels == nil)
            #expect(services.generator?.callCount == 0 && services.spending.reservations == 0)
        }

        @Test func aFileThatIsNoPhotoKeepsTheSheet() throws {
            let model = model(try scripted())
            model.openPhotoPiece()
            let notes = directory.appending(path: "notes.txt")
            try Data("made-up".utf8).write(to: notes)
            #expect(model.startPhotoPiece(files: [notes]) == nil)
            #expect(model.photoPiece?.problem == StudioModel.photoPieceRefused)
            #expect(model.listingRows.isEmpty)
        }

        @Test func aPastedPhotoIsOffered() async throws {
            let model = model(try scripted())
            model.openPhotoPiece()
            let id = try #require(model.startPhotoPiece(pasted: try Data(contentsOf: try photo())))
            await model.waitForListing()
            #expect(model.listingRow(id)?.name == "Pasted photo")
            guard case .offer? = model.listingRow(id)?.phase else {
                Issue.record("expected an offer")
                return
            }
        }

        @Test func withoutServicesThereIsNoSheet() {
            let model = StudioModel(house: house, playbook: nil)
            model.openPhotoPiece()
            #expect(model.photoPiece == nil)
        }

        /// The row goes on with its sheet closed, and several run at once.
        @Test func rowsOutliveTheirSheetAndRunTogether() async throws {
            let services = try scripted(.running)
            let model = model(services)
            let first = try await start(model, [try photo()])
            model.confirmGeneration()
            #expect(model.openListingRowID == nil)
            let second = try await start(model, [assets.roomPhoto])
            model.closeListingSheet()
            try await Wait.until("the first row to generate") { self.isGenerating(model, first) }
            model.openListingRow(second)
            model.confirmGeneration()
            try await Wait.until("both to be sent") { services.generator?.submitCount == 2 }
            model.stopListingRow(first)
            model.stopListingRow(second)
            await model.waitForListing()
        }

        // MARK: To a piece

        /// The generated model has no true size, so the sheet waits for one, a name and a kind (decision 2103).
        @Test func theSheetAsksForTheSizeBeforeItSaves() async throws {
            let model = model(try scripted())
            let id = try await start(model, [try photo()])
            model.confirmGeneration()
            await model.waitForListing()
            guard case .review(_, let search?)? = model.listingRow(id)?.phase,
                case .generated(let entry) = search.result
            else {
                Issue.record("expected the model to be ready")
                return
            }
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForCapture()
            await model.finishCapture()
            let form = try #require(model.pieceSheet?.form)
            #expect(form.name.isEmpty && form.width.isEmpty && form.depth.isEmpty && form.height.isEmpty)
            #expect(form.text(.productURL).isEmpty)
            #expect(throws: (any Error).self) { try model.savePiece() }
            #expect(!model.pieces.contains { $0.catalogEntryID == entry.id })
            model.updateForm {
                $0.set(.name, to: "Reading Chair")
                $0.setKind(.armchair)
                $0.set(.width, to: "30")
                $0.set(.depth, to: "32")
                $0.set(.height, to: "36")
            }
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            #expect(piece.name == "Reading Chair" && piece.productURL == nil && piece.modelFile != nil)
            #expect(model.listingRow(id) == nil)
        }

        // MARK: Money

        @Test func theSamePhotoInAnotherRowSaysItsModelIsMadeAndUsesItFree() async throws {
            let services = try scripted()
            let model = model(services)
            try await start(model, [try photo()])
            model.confirmGeneration()
            await model.waitForListing()
            let second = try await start(model, [try photo()])
            guard case .made(let entries)? = model.earlierPhotoModels, let entry = entries.first else {
                Issue.record("expected the offer to say a model is made")
                return
            }
            model.useEarlierPhotoModel(entry)
            #expect(model.listingRow(second)?.entry?.id == entry.id)
            #expect(services.generator?.submitCount == 1 && services.spending.reservations == 1)
            // And the photos can be gone back to.
            #expect(model.canReturnToPhotos)
            model.returnToPhotos()
            await model.waitForListing()
            guard case .offer? = model.listingRow(second)?.phase else {
                Issue.record("expected the photos again")
                return
            }
        }

        /// Two rows of one photo confirmed together: one generation, and the other row takes its model.
        @Test func twoRowsOfOnePhotoPayOnce() async throws {
            let services = try scripted(.running)
            let model = model(services)
            let first = try await start(model, [try photo()])
            model.closeListingSheet()
            let second = try await start(model, [try photo()])
            model.closeListingSheet()
            model.openListingRow(first)
            model.confirmGeneration()
            try await Wait.until("the first to be sent") { services.generator?.submitCount == 1 }
            model.openListingRow(second)
            #expect(model.earlierPhotoModels == .beingMade)
            model.confirmGeneration()
            try await Wait.until("the second to wait") {
                model.listingRow(second).map(model.importStatus)
                    == .working("Waiting for other work on this product…")
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(services.generator?.submitCount == 1 && services.spending.reservations == 1)
            model.stopListingRow(first)
            model.stopListingRow(second)
            await model.waitForListing()
        }

        @Test func theCapStopsAPhotosGenerationAndKeepsTheOffer() async throws {
            let services = try scripted(.done, spent: Decimal(string: "9.90")!)
            let model = model(services)
            let id = try await start(model, [try photo()])
            model.confirmGeneration()
            await model.waitForListing()
            guard case .offer? = model.listingRow(id)?.phase else {
                Issue.record("expected the offer kept")
                return
            }
            #expect(services.generator?.submitCount == 0)
        }

        /// A model paid for when the app quit comes back at launch, for nothing.
        @Test func aPendingPhotoResumesAtLaunch() async throws {
            let running = try scripted(.running)
            let before = model(running)
            let id = try await start(before, [try photo()])
            before.confirmGeneration()
            try await Wait.until("the generation to be sent") { running.generator?.submitCount == 1 }
            before.listingTasks[id]?.cancel()
            await before.waitForListing()
            #expect(catalog.pendingGenerations(now: Date()).count == 1)
            let done = try scripted(.done)
            let after = model(done)
            after.resumePendingGenerations()
            after.resumePendingGenerations()
            let row = try #require(after.listingRows.first)
            #expect(after.listingRows.count == 1 && row.isFromPhotos && row.name == "my-chair")
            await after.waitForListing()
            #expect(after.listingRow(row.id).map(after.importStatus) == .needsYou(.readyToPlace))
            #expect(done.generator?.submitCount == 0 && done.spending.reservations == 0)
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
        }

        // MARK: Wall art and rugs are free

        @Test func aRugTakesThePhotoAsItsPicture() async throws {
            let services = try scripted()
            let model = model(services)
            let id = try await start(model, [try photo()])
            model.takeListingAsRug()
            await model.rugPhotoTask?.value
            #expect(model.pieceSheet?.form.kind == .rug && model.pieceSheet?.surfaceImage != nil)
            #expect(model.pieceSheet?.listingRowID == id)
            model.dismissPieceSheet()
            guard case .offer? = model.listingRow(id)?.phase else {
                Issue.record("expected the offer back")
                return
            }
            #expect(services.generator?.callCount == 0 && services.spending.reservations == 0)
        }

        @Test func wallArtTakesThePhotoAsItsPicture() async throws {
            let services = try scripted()
            let model = model(services)
            let id = try await start(model, [try photo()])
            #expect(model.canTakeListingAsWallArt)
            model.takeListingAsWallArt()
            await model.waitForListing()
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.confirmPicture))
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForPieceSheetArtPreview()
            #expect(model.pieceSheet?.form.kind == .wallArt)
            #expect(services.generator?.callCount == 0 && services.spending.reservations == 0)
        }

        // MARK: The launch's option (decision 2105)

        @Test func photoPieceNeedsAScriptAMadeUpHouseAndARoom() throws {
            let house = ["app", "--fixture-house", "build/studio-house"]
            let room = ["--room", "living-rect"]
            let script = ["--listing-script", "Fixtures/studio/listing-script.json"]
            let options = try StudioLaunchOptions.parse(house + room + script + ["--photo-piece", "made"])
            #expect(options.photoPiece == .made)
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--photo-piece", "without --listing-script")) {
                try StudioLaunchOptions.parse(house + room + ["--photo-piece", "made"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.conflicting("--photo-piece", "without --room")) {
                try StudioLaunchOptions.parse(house + script + ["--photo-piece", "made"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--photo-piece", "later")) {
                try StudioLaunchOptions.parse(house + room + script + ["--photo-piece", "later"])
            }
        }
    }
#endif
