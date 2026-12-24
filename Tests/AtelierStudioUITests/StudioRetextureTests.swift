#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Retexture with Tripo… over scripted services (decision 568): a fixture page, the made-up chair finished by the
    /// stand-in finisher, the stand-in retexturer and spending, and a catalog in a temporary folder, so no test reaches
    /// a page or Tripo.
    @MainActor
    final class StudioRetextureTests {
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

        /// The placing step with the page's fabric and legs baked, as `StudioListingTests` makes it.
        private func finishedPlacing() async throws -> (StudioModel, ScriptedListingServices, CatalogEntry)? {
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: Self.page), fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "catalog"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            let id = try #require(model.startListing(url: Self.url))
            await model.waitForListing()
            guard case .review(_, let search?)? = model.listingRow(id)?.phase, let entry = search.entry,
                let photo = model.listingRow(id)?.review?.listing.photos.first
            else {
                Issue.record("expected the page's model")
                return nil
            }
            model.updateListingRow(id) {
                $0.review?.listing.selection = ProductSelection(
                    options: [
                        SelectedOption(name: "Pick your cover", value: "Made-Up Snow", role: .fabric),
                        SelectedOption(name: "Pick your legs", value: "Walnut", role: .legs),
                    ], handedness: nil, variantSKU: nil, variantURL: nil, sources: [.controls])
                $0.review?.listing.swatches = [photo]
            }
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForCapture()
            return (model, scripted, entry)
        }

        /// Confirms the placing step's retexture, which runs on the import's row with the sheet down, then opens the
        /// row again at the comparison (decision 615).
        private func confirmInBackground(_ model: StudioModel) async throws {
            let row = try #require(model.captureSheet?.returnTo?.listingRowID)
            model.confirmRetexture()
            #expect(model.captureSheet == nil && model.retexture == nil)
            await model.waitForListing()
            let stopped = try #require(model.listingRow(row))
            #expect(model.importStatus(stopped) == .needsYou(.compareRetexture))
            model.openListingRow(row)
            await model.waitForCapture()
            #expect(model.listingRow(row)?.phase == .placing)
        }

        private func save(_ model: StudioModel) async throws {
            await model.finishCapture()
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            await model.waitForPendingAttach()
        }

        /// The price is asked first; the retexture runs on the catalog's original; kept, it replaces the Mac's finish
        /// in the placing step and on the saved piece, and the original stays in the catalog.
        @Test func aRetextureKeptInThePlacingStepIsSaved() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            let retexturer = try #require(scripted.services.retexturer as? StandInRetexturer)
            let original = try #require(scripted.services.catalog.modelURL(for: entry))
            let bytes = try Data(contentsOf: original)
            #expect(model.canRetexturePlacing)
            model.retexturePlacingModel()
            await model.waitForRetexture()
            guard case .offering(let offer)? = model.retexture?.phase else {
                Issue.record("expected the price")
                return
            }
            #expect(offer.estimate.words == "$0.10" && offer.earlier == nil)
            #expect(
                offer.prompt.text == "An armchair upholstered in Made-Up Snow fabric, with walnut legs."
                    || offer.prompt.text.contains("Made-Up Snow fabric, with walnut legs."))
            #expect(offer.prompt.imageRole == .style && offer.prompt.image != nil)
            #expect(retexturer.submitCount == 0)

            try await confirmInBackground(model)
            guard case .comparing(let comparison)? = model.retexture?.phase else {
                Issue.record("expected the comparison")
                return
            }
            #expect(retexturer.requests.map(\.model) == [original])
            #expect(scripted.spending.settled.map(\.words) == ["$0.10"])

            await model.keepRetexture()
            await model.waitForCapture()
            #expect(model.retexture == nil)
            let listing = try #require(model.captureSheet?.listing)
            #expect(listing.retexture == comparison.record && listing.applied.isEmpty)
            #expect(listing.sourceWorking == comparison.working)
            guard case .placing(let placing)? = model.captureSheet?.phase else {
                Issue.record("expected the placing step")
                return
            }
            #expect(placing.working == comparison.working)
            try await save(model)
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            // Read back from the file, so its date is to the millisecond.
            #expect(piece.retexture?.requestID == comparison.record.requestID)
            #expect(piece.retexture?.prompt == comparison.record.prompt && piece.finishes == nil)
            #expect(try Data(contentsOf: original) == bytes)
        }

        /// Keep Drawing Room's drops the retexture and leaves the finish as it was.
        @Test func keepingDrawingRoomsLeavesTheFinish() async throws {
            guard let (model, _, _) = try await finishedPlacing() else { return }
            let before = try #require(model.captureSheet?.listing)
            model.retexturePlacingModel()
            await model.waitForRetexture()
            try await confirmInBackground(model)
            model.dismissRetexture()
            #expect(model.retexture == nil && model.captureSheet?.listing == before)
        }

        /// Once a quit has begun, a press on the price starts nothing (decision 1341).
        @Test func quittingStartsNoRetexture() async throws {
            guard let (model, scripted, _) = try await finishedPlacing() else { return }
            model.retexturePlacingModel()
            await model.waitForRetexture()
            let offered = model.retexture?.phase
            guard case .offering? = offered else {
                Issue.record("expected the price")
                return
            }
            await model.stopEverything(endChildProcesses: {})
            model.confirmRetexture()
            #expect(model.retexture?.phase == offered)
            await model.waitForListing()
            #expect(scripted.spending.reservations == 0)
        }

        /// A retexture from a piece's sheet is asked about before quitting, and the quit cancels it and waits, so its
        /// charge and its pending record are kept (decision 1494).
        @Test func quittingAsksAboutAPiecesRetextureAndWaitsForIt() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            let retexturer = StandInRetexturer(.running)
            model.listingServices?.retexturer = retexturer
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            model.openPiece(piece.id)
            model.retexturePiece(piece.id)
            await model.waitForRetexture()
            #expect(model.quitQuestion == nil)
            model.confirmRetexture()
            for _ in 0..<500 where scripted.services.catalog.pendingGenerations(now: Date()).isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(retexturer.submitCount == 1)
            #expect(model.quitQuestion == PhotoInstructionText.quitDuringRetextureLine)
            await model.stopEverything(endChildProcesses: {})
            if case .running? = model.retexture?.phase { Issue.record("the quit did not wait for the retexture") }
            #expect(model.quitQuestion == nil && scripted.spending.released == 0)
            #expect(scripted.services.catalog.pendingGenerations(now: Date()).filter(\.isRetexture).count == 1)
        }

        /// One from an import's placing step is asked about in the same words, not a generation's.
        @Test func quittingNamesAnImportsRetexture() async throws {
            guard let (model, _, _) = try await finishedPlacing() else { return }
            model.dismissRetexture()
            model.listingServices?.retexturer = StandInRetexturer(.running)
            model.retexturePlacingModel()
            await model.waitForRetexture()
            model.confirmRetexture()
            #expect(model.quitQuestion == PhotoInstructionText.quitDuringRetextureLine)
            await model.stopEverything(endChildProcesses: {})
        }

        /// A page-finished piece's sheet offers the retry; kept, the result is the sheet's pending model, saved with
        /// the retexture in place of the finishes.
        @Test func aPiecesSheetRetexturesItsModel() async throws {
            guard let (model, _, entry) = try await finishedPlacing() else { return }
            try await save(model)
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            #expect(piece.finishes?.isEmpty == false)
            model.openPiece(piece.id)
            #expect(model.canRetexturePiece(piece.id))
            model.retexturePiece(piece.id)
            await model.waitForRetexture()
            guard case .offering(let offer)? = model.retexture?.phase else {
                Issue.record("expected the price")
                return
            }
            #expect(offer.prompt.text.contains("Made-Up Snow"))
            model.confirmRetexture()
            await model.waitForRetexture()
            guard case .comparing(let comparison)? = model.retexture?.phase else {
                Issue.record("expected the comparison")
                return
            }
            await model.keepRetexture()
            #expect(model.pieceSheet?.pendingModel?.listing?.retexture == comparison.record)
            try model.savePiece()
            await model.waitForPendingAttach()
            let saved = try #require(model.pieces.first { $0.id == piece.id })
            #expect(saved.retexture?.requestID == comparison.record.requestID)
            #expect(saved.finishes == nil && saved.retexture?.imageRole == .style)
            // A retry sends the image as the kept retexture did (decision 603).
            model.openPiece(piece.id)
            model.retexturePiece(piece.id)
            await model.waitForRetexture()
            guard case .offering(let again)? = model.retexture?.phase else {
                Issue.record("expected the price again")
                return
            }
            #expect(again.prompt.imageRole == .style && again.prompt.text == saved.retexture?.prompt)
            #expect(!model.canRetexturePiece(piece.id) || saved.retexture != nil)
        }

        /// Without a retexturer nothing is offered.
        @Test func noRetexturerOffersNothing() async throws {
            guard let (model, scripted, _) = try await finishedPlacing() else { return }
            var services = scripted.services
            services.retexturer = nil
            model.listingServices = services
            #expect(!model.canRetexturePlacing)
        }
    }
#endif
