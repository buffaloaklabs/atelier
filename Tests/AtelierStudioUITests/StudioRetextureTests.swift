#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Synchronization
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
            guard let entry = try await openPlacing(model) else { return nil }
            return (model, scripted, entry)
        }

        /// Imports the page and opens its placing step with the fabric and legs baked, as a new piece.
        private func openPlacing(_ model: StudioModel) async throws -> CatalogEntry? {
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
            model.continueToPlacing(asNewPiece: true)
            await model.waitForCapture()
            return entry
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
            // Saved, it need not be downloaded again (decision 1610).
            #expect(scripted.services.catalog.pendingGenerations(now: Date()).isEmpty)
            #expect(try Data(contentsOf: original) == bytes)
        }

        /// Keep Drawing Room's gives up the retexture, its pending record too, and leaves the finish as it was.
        @Test func keepingDrawingRoomsLeavesTheFinish() async throws {
            guard let (model, scripted, _) = try await finishedPlacing() else { return }
            let before = try #require(model.captureSheet?.listing)
            model.retexturePlacingModel()
            await model.waitForRetexture()
            try await confirmInBackground(model)
            #expect(scripted.services.catalog.pendingGenerations(now: Date()).count == 1)
            model.declineRetexture()
            #expect(model.retexture == nil && model.captureSheet?.listing == before)
            #expect(scripted.services.catalog.pendingGenerations(now: Date()).isEmpty)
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

        // MARK: A paid result is never lost (decision 1610)

        /// The saved piece's sheet, its retexture offered.
        private func offerForSavedPiece(_ model: StudioModel, _ entry: CatalogEntry) async throws -> RetextureOffer? {
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            if model.pieceSheet == nil { model.openPiece(piece.id) }
            model.retexturePiece(piece.id)
            await model.waitForRetexture()
            guard case .offering(let offer)? = model.retexture?.phase else {
                Issue.record("expected an offer, got \(String(describing: model.retexture?.phase))")
                return nil
            }
            return offer
        }

        /// Canceled while its model is prepared, a piece's retexture is downloaded by the next try without paying again,
        /// and its folder goes only once the preparation is done with it.
        @Test func cancelingDuringPreparationKeepsThePaidModel() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            let retexturer = try #require(scripted.services.retexturer as? StandInRetexturer)
            let preparer = GatedPreparer(base: scripted.services.preparer)
            model.listingServices?.preparer = preparer
            _ = try await offerForSavedPiece(model, entry)
            let folder = try #require(model.retexture?.workFolder)
            model.confirmRetexture()
            await preparer.started.wait()
            let task = try #require(model.retextureTask)
            model.dismissRetexture()
            #expect(FileManager.default.fileExists(atPath: folder.path))
            preparer.released.open()
            await task.value
            await model.waitForRetexture()
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(preparer.foundItsFile)
            let offer = try #require(try await offerForSavedPiece(model, entry))
            #expect(offer.earlier?.canRetry == true)
            model.confirmRetexture()
            await model.waitForRetexture()
            guard case .comparing? = model.retexture?.phase else {
                Issue.record("expected the comparison")
                return
            }
            #expect(retexturer.submitCount == 1 && scripted.spending.settled.count == 1)
        }

        /// A mirror that fails leaves the paid model to be downloaded again.
        @Test func aFailedMirrorKeepsThePaidModel() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            var piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            piece.mirrored = true
            try model.pieceCatalog.update(piece)
            model.reloadPieces(readingPlacements: false)
            model.listingServices?.finisher = FailingFinisher()
            _ = try await offerForSavedPiece(model, entry)
            model.confirmRetexture()
            await model.waitForRetexture()
            guard case .failed(let reason)? = model.retexture?.phase else {
                Issue.record("expected the mirror to fail")
                return
            }
            #expect(reason.contains("could not be mirrored"))
            model.dismissRetexture()
            let offer = try #require(try await offerForSavedPiece(model, entry))
            #expect(offer.earlier?.canRetry == true && scripted.spending.settled.count == 1)
        }

        /// Close, which Escape presses, leaves the comparison and keeps what was paid for: only Keep Drawing Room's
        /// gives it up.
        @Test func closingTheComparisonKeepsThePaidModel() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            _ = try await offerForSavedPiece(model, entry)
            model.confirmRetexture()
            await model.waitForRetexture()
            guard case .comparing? = model.retexture?.phase else {
                Issue.record("expected the comparison")
                return
            }
            model.dismissRetexture()
            await model.waitForRetexture()
            let offer = try #require(try await offerForSavedPiece(model, entry))
            #expect(offer.earlier?.canRetry == true && scripted.spending.reservations == 1)
        }

        /// The app quits with an import's comparison waiting: a later launch downloads the result again.
        @Test func quittingAtTheComparisonLosesNothing() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            model.retexturePlacingModel()
            await model.waitForRetexture()
            let prompt = try #require(model.retexture?.prompt)
            model.confirmRetexture()
            await model.waitForListing()
            await model.stopEverything(endChildProcesses: {})
            let job = RetextureJob(
                entry: entry, prompt: prompt, services: scripted.services,
                workFolder: directory.appending(path: "relaunch"))
            #expect(try await job.offer().earlier?.canRetry == true)
        }

        /// An import stopped while its retexture is prepared says it was charged, and the next try downloads it.
        @Test func stoppingARowDuringPreparationKeepsThePaidModel() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            let preparer = GatedPreparer(base: scripted.services.preparer)
            model.listingServices?.preparer = preparer
            model.retexturePlacingModel()
            await model.waitForRetexture()
            let row = try #require(model.captureSheet?.returnTo?.listingRowID)
            model.confirmRetexture()
            await preparer.started.wait()
            model.stopListingRow(row)
            preparer.released.open()
            await model.waitForListing()
            #expect(model.listingRow(row) == nil)
            let pending = try scripted.services.catalog.pendingRetextures(of: entry.id, now: Date())
            #expect(pending.map(\.canRetry) == [true])
            #expect(model.notice?.message.contains("the next time you retexture this piece") == true)
        }

        // MARK: Another model on a finished piece (decisions 2009 to 2012)

        private func otherModel() throws -> URL {
            let url = directory.appending(path: "made-up-other.usdz")
            try SyntheticPieceModel.write([SyntheticPieceModel.chair[0]], to: url)
            return url
        }

        /// A model dropped on a finished piece, or none, is not the product's, so nothing paid is offered for it.
        @Test(arguments: [true, false])
        func aPieceWithAnotherModelIsNotRetextured(dropped: Bool) async throws {
            guard let (model, _, entry) = try await finishedPlacing() else { return }
            try await save(model)
            let id = try #require(model.pieces.first { $0.catalogEntryID == entry.id }).id
            model.openPiece(id)
            #expect(model.canRetexturePiece(id))
            if dropped {
                let drop = Task.immediate { await model.attachModel(from: try self.otherModel(), to: id) }
                #expect(!model.canRetexturePiece(id))
                try await drop.value
            } else {
                try model.detachModel(from: id)
            }
            let piece = try #require(model.pieces.first { $0.id == id })
            #expect((piece.modelFile != nil) == dropped)
            #expect(piece.finishes == nil && piece.mirrored == nil && piece.retexture == nil)
            #expect(!model.canRetexturePiece(id))
        }

        /// A drop while the saved model is still baked would be replaced when the bake lands, so it is refused.
        @Test func aDropWaitsForTheModelBeingBaked() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            await model.finishCapture()
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            let finisher = GatedFinisher(base: try #require(scripted.services.finisher))
            model.listingServices?.finisher = finisher
            try model.savePiece()
            await finisher.started.wait()
            let id = try #require(model.pieces.first { $0.catalogEntryID == entry.id }).id
            model.openPiece(id)
            #expect(model.isAttachingModel(to: id) && !model.canRetexturePiece(id))
            let other = try otherModel()
            await model.attachModel(from: other, to: id)
            #expect(model.notice?.message == PieceSheetText.stillAttaching)
            #expect(model.pieceSheet?.isAttaching == false)
            finisher.released.open()
            await model.waitForPendingAttach()
            var piece = try #require(model.pieces.first { $0.id == id })
            #expect(piece.finishes?.isEmpty == false)
            #expect(try Data(contentsOf: model.pieceCatalog.modelURL(for: piece).get()) != Data(contentsOf: other))
            // Once it is in, the drop takes its place.
            await model.attachModel(from: other, to: id)
            piece = try #require(model.pieces.first { $0.id == id })
            #expect(try Data(contentsOf: model.pieceCatalog.modelURL(for: piece).get()) == Data(contentsOf: other))
            #expect(piece.finishes == nil)
        }

        /// Save, pressed while the retexture kept is prepared, waits: the sheet stays with the model to save.
        @Test func savingWhileAKeptRetextureIsPreparedWaits() async throws {
            guard let (model, _, entry) = try await finishedPlacing() else { return }
            try await save(model)
            _ = try await offerForSavedPiece(model, entry)
            model.confirmRetexture()
            await model.waitForRetexture()
            let keeping = Task.immediate { await model.keepRetexture() }
            #expect(model.pieceSheet?.isAttaching == true)
            await model.savePieceSheet()
            await keeping.value
            #expect(model.pieceSheet?.isAttaching == false)
            #expect(model.pieceSheet?.pendingModel?.listing?.retexture != nil)
        }

        /// The sheet closed meanwhile: the owner is told how to get what was paid for, and it is still there.
        @Test func closingTheSheetWhileAKeptRetextureIsPreparedSaysHowToGetIt() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            _ = try await offerForSavedPiece(model, entry)
            model.confirmRetexture()
            await model.waitForRetexture()
            let keeping = Task.immediate { await model.keepRetexture() }
            model.dismissPieceSheet()
            await keeping.value
            #expect(model.pieceSheet == nil)
            #expect(model.notice?.message == RetextureText.sheetClosedLine)
            let offer = try #require(try await offerForSavedPiece(model, entry))
            #expect(offer.earlier?.canRetry == true && scripted.spending.reservations == 1)
        }

        /// While an import retextures an entry, the piece's sheet is told so: not that an answer was lost, and nothing
        /// to discard or pay for again (decision 1616).
        @Test func aRetextureUnderWayInAnImportIsNotOfferedAgain() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            try await save(model)
            let retexturer = GatedRetexturer(base: try #require(scripted.services.retexturer as? StandInRetexturer))
            model.listingServices?.retexturer = retexturer
            guard try await openPlacing(model) != nil else { return }
            model.captureSheet?.listing?.kind = .armchair
            model.retexturePlacingModel()
            await model.waitForRetexture()
            model.confirmRetexture()
            await retexturer.started.wait()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            model.openPiece(piece.id)
            model.retexturePiece(piece.id)
            await model.waitForRetexture()
            if case .failed(let reason)? = model.retexture?.phase {
                #expect(reason.contains("another import"))
            } else {
                Issue.record("expected to be told of the other, got \(String(describing: model.retexture?.phase))")
            }
            model.dismissRetexture()
            retexturer.released.open()
            await model.waitForListing()
            #expect(retexturer.base.submitCount == 1 && scripted.spending.reservations == 1)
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

    /// Prepares only once released, whatever happens to the task meanwhile, and fails when its file is gone, as the live
    /// one does.
    private final class GatedPreparer: ModelPreparing {
        let started = StepGate()
        let released = StepGate()
        private let base: any ModelPreparing
        private let found = Mutex(false)

        init(base: any ModelPreparing) { self.base = base }

        var foundItsFile: Bool { found.withLock { $0 } }

        func prepare(_ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void)
            async throws(ModelPreparationError) -> PreparedPageModel
        {
            try await base.prepare(links, workFolder: workFolder, progress: progress)
        }

        func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
            started.open()
            await Task.detached { [released] in await released.wait() }.value
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw .noUsableModel(["The made-up file is gone."])
            }
            found.withLock { $0 = true }
            return try await base.prepare(file: file, workFolder: workFolder)
        }
    }

    /// Sends its task only once released.
    private final class GatedRetexturer: ModelRetexturing {
        let started = StepGate()
        let released = StepGate()
        let base: StandInRetexturer

        init(base: StandInRetexturer) { self.base = base }

        var service: String { base.service }
        func estimate(_ quality: GenerationOptions.TextureQuality) -> Money { base.estimate(quality) }
        func checkUpload(_ model: URL) async throws(GenerationError) { try await base.checkUpload(model) }
        func submit(_ request: RetextureRequest) async throws(GenerationError) -> SubmittedGeneration {
            started.open()
            await released.wait()
            return try await base.submit(request)
        }
        func waitForRetexture(
            _ task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
        ) async throws(GenerationError) -> GeneratedModel {
            try await base.waitForRetexture(task, into: folder, progress: progress)
        }
    }

    /// Finishes only once released.
    private final class GatedFinisher: ModelFinishing {
        let started = StepGate()
        let released = StepGate()
        private let base: any ModelFinishing

        init(base: any ModelFinishing) { self.base = base }

        func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL)
            async throws(ModelFinishError) -> FinishedModel
        {
            started.open()
            await released.wait()
            return try await base.finish(working: working, full: full, request: request, workFolder: workFolder)
        }
    }

    private struct FailingFinisher: ModelFinishing {
        func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL)
            async throws(ModelFinishError) -> FinishedModel
        {
            throw .failed("a made-up reason")
        }
    }
#endif
