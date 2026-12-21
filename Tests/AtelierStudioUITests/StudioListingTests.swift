#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Add from Product Page… over scripted services: a fixture page, made-up models and photos, the stand-in
    /// generator and spending, and a catalog in a temporary folder, so no test loads a page or generates (decision 448).
    @MainActor
    final class StudioListingTests {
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

        private func model(_ script: ListingScript) throws -> (StudioModel, ScriptedListingServices) {
            let scripted = try ScriptedListingServices(
                script: script, fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "catalog"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            return (model, scripted)
        }

        /// Adds `url`'s row, waits for its work and opens its sheet, as a click on the row would (decision 610).
        @discardableResult
        private func open(_ model: StudioModel, url: URL = StudioListingTests.url) async throws -> UUID {
            let id = try #require(model.startListing(url: url))
            await model.waitForListing()
            model.openListingRow(id)
            return id
        }

        /// Waits until row `id` is generating, past its place in line.
        private func waitUntilGenerating(_ model: StudioModel, _ id: UUID) async throws {
            for _ in 0..<500 {
                if case .generating? = model.listingRow(id)?.phase { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("the row never started generating")
        }

        private static let page = "listings/pages/jsonld-product-3dmodel.page.json"
        private static let url = URL(string: "https://shop.example.com/p/made-up-lounge-chair/")!

        /// A page's model never placed opens squared up; one the owner has turned, and a generated one, open at the
        /// entry's turn (decision 599).
        @Test func aPagesModelOpensSquaredUpOnlyTheFirstTime() {
            var entry = CatalogEntry(
                id: "made-up", identifiers: [], name: "Made-Up Table", productURL: "https://shop.example.com/p/table",
                provenance: .pageModel(url: "https://models.example.com/a.usdz"), frontTurnDegrees: 30,
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
            #expect(StudioModel.startingYaw(for: entry) == nil)
            entry.planOutline = [Vec2(x: -0.5, z: -0.5), Vec2(x: 0.5, z: -0.5), Vec2(x: 0.5, z: 0.5)]
            #expect(StudioModel.startingYaw(for: entry) == 30)
            entry.planOutline = nil
            entry.provenance = .generated(
                service: "tripo", model: "v3.1-20260211", requestID: "made-up",
                cost: Money(amount: 0.3, currency: "USD"),
                at: Date(timeIntervalSince1970: 0))
            #expect(StudioModel.startingYaw(for: entry) == 30)
        }

        @Test func noServicesHidesTheMenuItem() {
            let model = StudioModel(house: house, playbook: nil)
            #expect(!model.canAddFromProductPage)
            model.startListing(url: StudioListingTests.url)
            #expect(model.listingSheet == nil)
        }

        @Test func pageModelFlowSavesAPiece() async throws {
            let (model, scripted) = try model(ListingScript(page: StudioListingTests.page))
            #expect(model.canAddFromProductPage)
            _ = try await open(model, url: StudioListingTests.url)
            let sheet = try #require(model.listingSheet)
            guard case .review(let review, let search?) = sheet.phase, case .fromPage(let entry) = search.result else {
                Issue.record("expected the page's model, got \(sheet.phase)")
                return
            }
            #expect(review.proposal.maker == "Harbor & Pine")
            model.continueToPlacing()
            #expect(model.listingSheet == nil)
            #expect(model.captureSheet?.listing?.entryID == entry.id)
            await model.waitForCapture()
            guard case .placing(let placing)? = model.captureSheet?.phase else {
                Issue.record("expected the placing step")
                return
            }
            #expect(placing.yawDegrees == entry.frontTurnDegrees)
            model.turnCapture(by: 90)
            await model.waitForCapture()
            await model.finishCapture()
            // The turn goes back to the entry only once the piece is saved (decision 835).
            let unsaved = try #require(try scripted.services.catalog.entries().first { $0.id == entry.id })
            #expect(unsaved.frontTurnDegrees == entry.frontTurnDegrees)
            let pieceSheet = try #require(model.pieceSheet)
            #expect(pieceSheet.pendingModel?.listing?.entryID == entry.id)
            // The page's dimensions stand; the model's measure does not overwrite them.
            let width = try #require(review.proposal.width?.meters)
            #expect(pieceSheet.form.text(.width) == PieceForm.format(width, in: pieceSheet.form.unit))
            #expect(!pieceSheet.form.proposed.isEmpty)
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            let saved = try #require(try scripted.services.catalog.entries().first { $0.id == entry.id })
            #expect(saved.frontTurnDegrees == Angle.normalized(entry.frontTurnDegrees + 90))
            // Saving the piece ends its row (decision 610).
            #expect(model.listingRows.isEmpty)
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            let stored = try PieceCatalog(house: house).modelURL(for: piece).get()
            let measured = try PieceModelCheck.measurement(modelAt: stored).bounds
            #expect(abs(measured.width - piece.size.width) < 0.005)
            #expect(abs(measured.depth - piece.size.depth) < 0.005)
            #expect(abs(measured.height - piece.size.height) < 0.005)
        }

        /// Mirror in the placing step finishes the catalog's models again with the mirror turned over, and the
        /// piece saved says so; the turn and outline saved back to the entry are its own model's (decision 545).
        @Test func mirrorTogglesThePlacingModel() async throws {
            let (model, scripted) = try model(ListingScript(page: StudioListingTests.page))
            let finisher = try #require(scripted.services.finisher as? StandInFinisher)
            _ = try await open(model, url: StudioListingTests.url)
            guard case .review(_, let search?)? = model.listingSheet?.phase, let entry = search.entry else {
                Issue.record("expected the page's model")
                return
            }
            model.continueToPlacing()
            await model.waitForCapture()
            let before = try #require(model.captureSheet?.listing)
            #expect(!before.mirrored && finisher.requests.map(\.mirror) == [false])
            #expect(before.sourceWorking != before.originalWorking)
            model.mirrorPlacingModel()
            await model.waitForCapture()
            let mirrored = try #require(model.captureSheet?.listing)
            #expect(mirrored.mirrored && finisher.requests.map(\.mirror) == [false, true])
            #expect(mirrored.originalWorking == before.originalWorking)
            guard case .placing(let placing)? = model.captureSheet?.phase else {
                Issue.record("expected the placing step")
                return
            }
            #expect(placing.working == mirrored.sourceWorking)
            model.turnCapture(by: 90)
            await model.finishCapture()
            let pending = try #require(model.pieceSheet?.pendingModel)
            #expect(pending.listing?.mirrored == true)
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            // The entry keeps its own model's turn, 2F − θ, and the outline mirrored back, once the piece is saved.
            let saved = try #require(try scripted.services.catalog.entries().first { $0.id == entry.id })
            let turn = Angle.normalized(entry.frontTurnDegrees + 90)
            #expect(saved.frontTurnDegrees == Angle.normalized(2 * entry.frontTurnDegrees - turn))
            if let outline = pending.outline {
                #expect(saved.planOutline == outline.map { Vec2(x: -$0.x, z: $0.z) }.reversed())
            }
            await model.waitForPendingAttach()
            #expect(model.pieces.first { $0.catalogEntryID == entry.id }?.mirrored == true)
        }

        /// The placing step with the page's fabric and legs baked: the review's listing given a selection with a fabric,
        /// walnut legs and a swatch the scripted transport serves (decision 547).
        private func finishedPlacing() async throws -> (StudioModel, ScriptedListingServices, CatalogEntry)? {
            let (model, scripted) = try model(ListingScript(page: StudioListingTests.page))
            let id = try await open(model, url: StudioListingTests.url)
            guard case .review(_, let search?)? = model.listingSheet?.phase, let entry = search.entry,
                let photo = model.listingSheet?.review?.listing.photos.first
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
            model.continueToPlacing()
            await model.waitForCapture()
            return (model, scripted, entry)
        }

        /// Either finish can be turned off, the fallback for a part the split got wrong: the models are finished again
        /// without it, and the piece saves only the finishes baked (decision 547).
        @Test func theOwnerCanTurnEitherPartOff() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            let finisher = try #require(scripted.services.finisher as? StandInFinisher)
            let listing = try #require(model.captureSheet?.listing)
            #expect(listing.available == [.upholstery, .legs] && listing.parts == [.upholstery, .legs])
            #expect(finisher.requests.last?.parts == [.upholstery, .legs])
            model.toggleFinish(.legs)
            await model.waitForCapture()
            let off = try #require(model.captureSheet?.listing)
            #expect(off.parts == [.upholstery] && off.available == [.upholstery, .legs])
            #expect(finisher.requests.last?.parts == [.upholstery])
            #expect(off.applied.map(\.part) == [.upholstery])
            guard case .placing(let placing)? = model.captureSheet?.phase else {
                Issue.record("expected the placing step")
                return
            }
            #expect(placing.working == off.sourceWorking)
            await model.finishCapture()
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.catalogEntryID == entry.id })
            #expect(piece.finishes?.map(\.part) == [.upholstery])
            #expect(piece.finishes?.first?.optionValue == "Made-Up Snow")
        }

        /// The placing step's size is the piece's, which its models are scaled to on saving, not the model's own: a
        /// catalog hit whose model is not to scale (as a generated one is not), finished to the page's fabric and legs,
        /// reads the page's width, depth and height, and says the model's size apart (decision 681).
        @Test func thePlacingStepGivesThePiecesSizeNotTheModels() async throws {
            var small = assets
            small.model = directory.appending(path: "small-chair.usdz")
            try SyntheticPieceModel.write(
                SyntheticPieceModel.chair.map { box in
                    var box = box
                    box.min *= 0.43
                    box.max *= 0.43
                    return box
                }, to: small.model)
            let scripted = try ScriptedListingServices(
                script: ListingScript(page: StudioListingTests.page, cataloged: true), fixtures: try FixtureCatalog(),
                assets: small, catalogURL: directory.appending(path: "catalog"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = scripted.services
            try await scripted.primeCatalog(url: StudioListingTests.url, workFolder: directory.appending(path: "prime"))
            let id = try await open(model, url: StudioListingTests.url)
            guard case .review(let review, let search?)? = model.listingSheet?.phase, case .inCatalog = search.result,
                let photo = review.listing.photos.first
            else {
                Issue.record("expected the catalog's entry")
                return
            }
            model.updateListingRow(id) {
                $0.review?.listing.selection = ProductSelection(
                    options: [
                        SelectedOption(name: "Pick your cover", value: "Made-Up Snow", role: .fabric),
                        SelectedOption(name: "Pick your legs", value: "Walnut", role: .legs),
                    ], handedness: nil, variantSKU: nil, variantURL: nil, sources: [.controls])
                $0.review?.listing.swatches = [photo]
            }
            model.continueToPlacing()
            await model.waitForCapture()
            let state = try #require(model.captureSheet)
            guard case .placing(let placing) = state.phase else {
                Issue.record("expected the placing step")
                return
            }
            #expect(state.listing?.applied.isEmpty == false)
            let page = ItemSize(
                width: try #require(review.proposal.width?.meters), depth: try #require(review.proposal.depth?.meters),
                height: try #require(review.proposal.height?.meters))
            let lines = CaptureSheetText.sizeLines(state, placing)
            #expect(lines.line.contains(PieceText.size(page)))
            #expect(!lines.line.contains(PieceText.size(placing.size)))
            #expect(lines.note?.contains(PieceText.size(placing.size)) == true)
            // The model as made is under half the page's height; the line is not.
            #expect(placing.size.height < page.height / 2)
        }

        /// Finishing writes copies; the catalog's model is never changed.
        @Test func theOriginalStaysInTheCatalog() async throws {
            guard let (model, scripted, entry) = try await finishedPlacing() else { return }
            let original = try #require(scripted.services.catalog.modelURL(for: entry))
            let bytes = try Data(contentsOf: original)
            let listing = try #require(model.captureSheet?.listing)
            #expect(listing.originalWorking == original && listing.sourceWorking != original)
            model.toggleFinish(.upholstery)
            await model.waitForCapture()
            #expect(try Data(contentsOf: original) == bytes)
            #expect(try scripted.services.catalog.modelURL(for: entry) == original)
        }

        /// The page's selection reaches the piece sheet and is saved with the piece (decision 542).
        @Test func theSavedPieceKeepsTheSelection() async throws {
            let url = URL(string: "https://www.example.com/products/made-up-sectional?variant=900008&o.Legs=Walnut")!
            let (model, _) = try model(
                ListingScript(
                    page: "listings/pages/sectional-variants.page.json", withoutPageModels: true, generator: .none))
            _ = try await open(model, url: url)
            let review = try #require(model.listingSheet?.review)
            let selection = try #require(review.listing.selection)
            model.continueToPlacing()
            #expect(model.pieceSheet?.selection == selection)
            model.updateForm { form in
                form.set(.name, to: "Made-Up Sectional")
                form.setKind(.sectional)
                form.set(.width, to: "92")
                form.set(.depth, to: "56")
                form.set(.height, to: "33")
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            let piece = try #require(model.pieces.first { $0.name == "Made-Up Sectional" })
            #expect(piece.selection == selection)
        }

        /// A script with `cataloged` primes the catalog, so the listing finds its entry there (the catalog hit's
        /// screenshot; decision 451).
        @Test func aCatalogedScriptFindsTheEntryInTheCatalog() async throws {
            let (model, scripted) = try model(ListingScript(page: StudioListingTests.page, cataloged: true))
            try await scripted.primeCatalog(url: StudioListingTests.url, workFolder: directory.appending(path: "prime"))
            _ = try await open(model, url: StudioListingTests.url)
            let sheet = try #require(model.listingSheet)
            guard case .review(_, let search?) = sheet.phase, case .inCatalog = search.result else {
                Issue.record("expected the catalog's entry, got \(sheet.phase)")
                return
            }
        }

        @Test func generationFlowConfirmsThePrice() async throws {
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            let (model, scripted) = try model(
                ListingScript(page: StudioListingTests.page, withoutPageModels: true, photoStats: [clean]))
            let id = try await open(model, url: StudioListingTests.url)
            guard case .offer(let offer, let selected)? = model.listingSheet?.phase else {
                Issue.record("expected an offer, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(selected == 0)
            #expect(offer.estimate.amount > 0)
            // Nothing is submitted until the owner confirms.
            #expect(scripted.generator?.submitCount == 0)
            model.confirmGeneration()
            // Confirming closes the sheet; the generation runs on the row (decision 610).
            #expect(model.listingSheet == nil)
            await model.waitForListing()
            #expect(scripted.generator?.submitCount == 1)
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.readyToPlace))
            model.openListingRow(id)
            guard case .review(_, let search?)? = model.listingSheet?.phase, case .generated = search.result else {
                Issue.record("expected the generated model, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(model.listingSheet?.entry != nil)
        }

        @Test func failedPageOffersPasteAndPhotoDrop() async throws {
            let (model, _) = try model(ListingScript(page: nil, pageFailure: .blocked))
            _ = try await open(model, url: StudioListingTests.url)
            guard case .failed(_, let reason)? = model.listingSheet?.phase else {
                Issue.record("expected a failure")
                return
            }
            #expect(reason.contains("Paste the product's description"))
            // Photos dropped on the sheet make an offer.
            model.dropListingPhotos([assets.productPhoto])
            await model.waitForListing()
            guard case .offer(let offer, let selected)? = model.listingSheet?.phase else {
                Issue.record("expected an offer from the dropped photo")
                return
            }
            #expect(offer.photos.count == 1 && selected == 0)
            model.cancelListing()
            // The paste area is the way on without photos.
            let (other, _) = try self.model(ListingScript(page: nil, pageFailure: .blocked))
            let id = try await open(other, url: StudioListingTests.url)
            other.continueToPlacing()
            #expect(other.listingRow(id)?.phase == .placing)
            #expect(other.listingSheet == nil)
            #expect(other.pieceSheet?.form.text(.productURL) == StudioListingTests.url.absoluteString)
        }

        /// A drop on the sheet over an offer adds the owner's photos to the page's and selects the first added
        /// (decision 1280).
        @Test func aDropKeepsThePagesPhotos() async throws {
            let (model, _) = try model(ListingScript(page: StudioListingTests.page, withoutPageModels: true))
            _ = try await open(model, url: StudioListingTests.url)
            guard case .offer(let offer, _)? = model.listingSheet?.phase else {
                Issue.record("expected an offer")
                return
            }
            model.dropListingPhotos([assets.productPhoto])
            await model.waitForListing()
            guard case .offer(let added, let selected)? = model.listingSheet?.phase else {
                Issue.record("expected an offer with the dropped photo")
                return
            }
            #expect(added.photos.count == offer.photos.count + 1)
            #expect(Array(added.photos.prefix(offer.photos.count)) == offer.photos)
            #expect(selected == offer.photos.count)
            #expect(added.line(at: offer.photos.count) == "Your photo")
        }

        /// A file that can't be used leaves the offer as it was and says so (decision 1280).
        @Test func aFileThatCantBeUsedIsRefused() async throws {
            let (model, _) = try model(ListingScript(page: StudioListingTests.page, withoutPageModels: true))
            _ = try await open(model, url: StudioListingTests.url)
            let before = model.listingSheet?.phase
            let big = directory.appending(path: "too-big.png")
            #expect(FileManager.default.createFile(atPath: big.path, contents: Data([0x89, 0x50, 0x4E, 0x47])))
            let handle = try FileHandle(forWritingTo: big)
            try handle.truncate(atOffset: UInt64(ListingJob.maximumPhotoBytes) + 1)
            try handle.close()
            model.addOwnListingPhotos([big])
            await model.waitForListing()
            #expect(model.listingSheet?.problem == "That file couldn't be used to generate a model.")
            #expect(model.listingSheet?.phase == before)
            // Pasted bytes that are not an image are refused the same way.
            model.pasteOwnListingPhoto(Data("not an image".utf8))
            await model.waitForListing()
            #expect(model.listingSheet?.problem == "That file couldn't be used to generate a model.")
            #expect(model.listingSheet?.phase == before)
        }

        /// A pasted image is written as a PNG in the import's folder and added as a file is (decision 1280).
        @Test func aPastedImageIsAdded() async throws {
            let (model, _) = try model(ListingScript(page: StudioListingTests.page, withoutPageModels: true))
            _ = try await open(model, url: StudioListingTests.url)
            guard case .offer(let offer, _)? = model.listingSheet?.phase else {
                Issue.record("expected an offer")
                return
            }
            model.pasteOwnListingPhoto(try Data(contentsOf: assets.productPhoto))
            await model.waitForListing()
            guard case .offer(let added, let selected)? = model.listingSheet?.phase else {
                Issue.record("expected an offer with the pasted photo")
                return
            }
            #expect(added.photos.count == offer.photos.count + 1)
            #expect(selected == offer.photos.count)
            #expect(added.photos.last?.pathExtension == "png")
            #expect(model.listingSheet?.problem == nil)
            // The pasted PNG's first copy is deleted once the import has its own.
            let folder = try #require(model.listingSheet?.workFolder).appending(path: "dropped-photos")
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(!names.contains { $0.hasPrefix("pasted-") })
        }

        /// Waits until row `id` has no addition of the owner's photos under way.
        private func waitForOwnPhotos(_ model: StudioModel, _ id: UUID) async throws {
            for _ in 0..<500 {
                if model.listingRow(id)?.addingOwnPhotos == 0 { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("the addition never ended")
        }

        /// An addition that lands after the row has moved on leaves its phase alone, and Generate waits for an
        /// addition under way (decision 1280).
        @Test func anAdditionThatLandsLateLeavesThePhaseAlone() async throws {
            let (model, scripted) = try model(ListingScript(page: StudioListingTests.page, withoutPageModels: true))
            let id = try await open(model, url: StudioListingTests.url)
            guard case .offer? = model.listingSheet?.phase else {
                Issue.record("expected an offer")
                return
            }
            #expect(model.addOwnListingPhotos([assets.productPhoto]))
            #expect(model.listingRow(id)?.addingOwnPhotos == 1)
            model.selectListingPhoto(0)
            model.confirmGeneration()
            #expect(model.listingSheet != nil)
            if case .offer? = model.listingRow(id)?.phase {} else { Issue.record("Generate ran during an addition") }
            model.continueToPlacing()
            #expect(model.listingRow(id)?.phase == .placing)
            try await waitForOwnPhotos(model, id)
            #expect(model.listingRow(id)?.phase == .placing)
            #expect(scripted.generator?.submitCount == 0)
        }

        /// No photo is added while a generation runs (decision 1280).
        @Test func anAdditionDuringAGenerationIsRefused() async throws {
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            let (model, _) = try model(
                ListingScript(
                    page: StudioListingTests.page, withoutPageModels: true, generator: .running, photoStats: [clean]))
            let id = try await open(model, url: StudioListingTests.url)
            model.confirmGeneration()
            try await waitUntilGenerating(model, id)
            model.openListingRow(id)
            #expect(!model.addOwnListingPhotos([assets.productPhoto]))
            #expect(!model.pasteOwnListingPhoto(try Data(contentsOf: assets.productPhoto)))
            model.dropListingPhotos([assets.productPhoto])
            #expect(model.listingRow(id)?.addingOwnPhotos == 0)
            if case .generating? = model.listingRow(id)?.phase {
            } else {
                Issue.record("the generation's phase changed")
            }
            model.cancelListing()
        }

        @Test func aNoteIsShownOnce() async throws {
            let (model, _) = try model(
                ListingScript(page: StudioListingTests.page, withoutPageModels: true, generator: .running))
            _ = try await open(model, url: StudioListingTests.url)
            let notes = try #require(model.listingSheet).notes
            #expect(notes.filter { $0 == "The page has no 3D model." }.count == 1)
        }

        /// A model from IKEA's 3D viewer says so on the model line, and the sheet's notes do not say the page has no
        /// model beside it (decision 614).
        @Test func aModelFromIKEAsViewerSaysSo() {
            let entry = CatalogEntry(
                id: "made-up-shelf", identifiers: [], name: "Made-Up Shelf",
                productURL: "https://www.ikea.com/us/en/p/made-up-shelf-10203040/",
                provenance: .pageModel(url: "https://web-api.ikea.com/made-up/shelf.glb"),
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
            let search = ModelSearch(result: .fromPage(entry), notes: [ListingNotes.noPageModel])
            #expect(ListingSheetText.modelLine(search) == "From IKEA's 3D viewer")
            let review = ListingReview(
                listing: ProductListing(productURL: entry.productURL), proposal: PieceFormProposal(),
                notes: [ListingNotes.noPageModel])
            #expect(ListingNotes.shown(review: review, search: search).isEmpty)
            var pageEntry = entry
            pageEntry.provenance = .pageModel(url: "https://shop.example.com/made-up/shelf.usdz")
            #expect(ListingSheetText.modelLine(ModelSearch(result: .fromPage(pageEntry), notes: [])) == "From the page")
        }

        @Test func photoPickerChangesTheChoice() async throws {
            // No photo reads as clean, so none is chosen until the owner picks one.
            let (model, _) = try model(ListingScript(page: StudioListingTests.page, withoutPageModels: true))
            _ = try await open(model, url: StudioListingTests.url)
            guard case .offer(let offer, nil)? = model.listingSheet?.phase else {
                Issue.record("expected an offer with no photo chosen")
                return
            }
            model.confirmGeneration()
            #expect(model.listingTasks.isEmpty && model.listingSheet != nil)
            model.selectListingPhoto(offer.photos.count)
            if case .offer(_, nil)? = model.listingSheet?.phase {} else { Issue.record("an index past the photos") }
            model.selectListingPhoto(0)
            if case .offer(_, 0)? = model.listingSheet?.phase {} else { Issue.record("expected photo 0 chosen") }
        }

        @Test func quitAsksWhileGenerating() async throws {
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            let (model, _) = try model(
                ListingScript(
                    page: StudioListingTests.page, withoutPageModels: true, generator: .running, photoStats: [clean]))
            #expect(model.quitQuestion == nil)
            let id = try #require(model.startListing(url: StudioListingTests.url))
            #expect(model.quitQuestion == "A product page is being read. Stop it and quit?")
            await model.waitForListing()
            model.openListingRow(id)
            model.confirmGeneration()
            try await waitUntilGenerating(model, id)
            #expect(model.quitQuestion?.hasPrefix("A model is being generated.") == true)
            model.stopListingRow(id)
            await model.waitForListing()
        }

        @Test func cancelWhileGeneratingKeepsPending() async throws {
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            let (model, scripted) = try model(
                ListingScript(
                    page: StudioListingTests.page, withoutPageModels: true, generator: .running, photoStats: [clean]))
            let id = try await open(model, url: StudioListingTests.url)
            model.confirmGeneration()
            try await waitUntilGenerating(model, id)
            #expect(model.quitQuestion?.contains("charges for it") == true)
            for _ in 0..<500 where scripted.generator?.submitCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(scripted.generator?.submitCount == 1)
            let folder = try #require(model.listingRow(id)?.workFolder)
            model.stopListingRow(id)
            await model.waitForListing()
            #expect(model.listingRow(id) == nil)
            #expect(model.notice?.message.contains("within 7 days") == true)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        @Test func anAddressThatIsNotAWebPageIsRefusedInTheSheet() throws {
            let (model, _) = try model(ListingScript(page: StudioListingTests.page))
            model.openListing()
            model.readListing(address: "file:///etc/hosts")
            #expect(model.listingAddress?.problem != nil)
            #expect(model.listingRows.isEmpty)
            model.cancelListingAddress()
            #expect(model.listingAddress == nil)
        }
    }
#endif
