import AtelierCore
import AtelierTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `ListingJob` over stand-ins, one test per path (decision 446): no page, download or generation is real.
@Suite(.serialized)
final class ListingJobTests {
    private let folder: URL
    private let catalog: LocalProductCatalog

    init() throws {
        folder = try temporaryDirectory()
        catalog = LocalProductCatalog(url: folder.appending(path: "catalog"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func page(_ name: String) throws -> ProductPage {
        let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    /// A made-up file that begins as a zip does, which the catalog takes as a USDZ.
    private func fakeModel(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private func photoFile(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 1, count: 60)).write(to: url)
        return url
    }

    private static let clean = PhotoStats(pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: 0.99, coverage: 0.45)
    private static let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)

    private struct Setup {
        var services: ListingServices
        var transport: StandInTransport
        var generator: StandInGenerator
        var spending: StandInSpending
        var datasets: RecordingDatasetLookup
    }

    /// Services over `page` (or a failure), its photos served as made-up files (the second the clean one).
    private func setup(
        page: Result<ProductPage, PageLoadError>, generator mode: StandInGenerator.Mode? = nil,
        spending: StandInSpending = StandInSpending(), allClean: Bool = false
    ) throws -> Setup {
        let transport = StandInTransport()
        var stats: [String: PhotoStats] = [:]
        if case .success(let page) = page {
            for (index, photo) in ListingParser.parse(page).photos.enumerated() {
                let file = try photoFile("photo-\(index).png")
                transport.stub(photo.absoluteString, .file(file))
                stats[photo.lastPathComponent] = index == 1 || allClean ? Self.clean : Self.room
            }
        }
        // The owner's made-up photos sample as room scenes; a file that is not a PNG samples as nothing, as a file
        // that is not an image does (decision 1280).
        stats["png"] = Self.room
        let datasets = RecordingDatasetLookup()
        let generated = try fakeModel("generated.glb")
        let generator = StandInGenerator(mode ?? .done(model: generated))
        let services = ListingServices(
            pageLoader: StandInPageLoader(result: page), transport: transport, catalog: catalog,
            preparer: StandInPreparer(working: try fakeModel("working.usdz"), full: try fakeModel("full.usdz")),
            generator: generator, spending: spending, photos: StandInPhotoSampler(stats), extractor: nil,
            datasets: datasets)
        return Setup(
            services: services, transport: transport, generator: generator, spending: spending, datasets: datasets)
    }

    private func job(_ setup: Setup, url: String = "https://shop.example.com/p/made-up") -> ListingJob {
        ListingJob(
            url: URL(string: url)!, services: setup.services,
            workFolder: folder.appending(path: "work-\(UUID().uuidString)"))
    }

    /// A page with no model of its own and three photos.
    private func pageWithoutModel() throws -> ProductPage {
        let page = try Self.page("visible-text-only")
        #expect(ListingParser.parse(page).pageModels.isEmpty)
        #expect(ListingParser.parse(page).photos.count >= 2)
        return page
    }

    /// An IKEA page that lists no model: IKEA's 3D viewer is asked once, and its model is cataloged (decision 597).
    /// An extraction that answered without the fields asked for leaves one short note, not the model's reply
    /// (decision 802).
    @Test func aProseAnswerIsOneShortNote() async throws {
        struct ProseExtractor: PieceExtracting {
            var modelNames: [String] { ["made-up-model"] }
            func propose(from description: String, modelName: String) async throws(PieceExtractionError)
                -> PieceFormProposal
            {
                throw .unexpectedAnswer
            }
        }
        var setup = try setup(page: .success(try pageWithoutModel()))
        setup.services.extractor = ProseExtractor()
        let review = try await job(setup).read(extractionModel: "made-up-model")
        #expect(review.notes.contains("The model's reading was skipped: it didn't return the expected fields."))
    }

    @Test func anIKEAPageWithoutAModelAsksIKEAsViewer() async throws {
        let page = try Self.page("ikea-like")
        #expect(ListingParser.parse(page).pageModels.isEmpty)
        let setup = try setup(page: .success(page))
        let model = "https://web-api.ikea.com/us/en/rotera/static/models/10203040-mini.glb"
        setup.transport.stub(IKEAViewerModelTests.requestURL, .body(IKEAViewerModelTests.answer(modelURL: model)))
        let job = job(setup, url: IKEAViewerModelTests.pageURL)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .fromPage(let entry) = search.result else {
            Issue.record("expected IKEA's viewer's model, got \(search.result)")
            return
        }
        #expect(entry.provenance == .pageModel(url: model))
        #expect(setup.transport.requests.filter { $0.url.host() == "web-api.ikea.com" }.count == 1)
        #expect(setup.generator.callCount == 0)
    }

    /// With no model from IKEA's viewer, the search goes on to a generation and says why.
    @Test func anIKEAPageWithNoViewerModelFallsBack() async throws {
        let setup = try setup(page: .success(try Self.page("ikea-like")))
        setup.transport.stub(IKEAViewerModelTests.requestURL, .body(Data(), status: 204))
        let job = job(setup, url: IKEAViewerModelTests.pageURL)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .offerGeneration = search.result else {
            Issue.record("expected an offer, got \(search.result)")
            return
        }
        #expect(search.notes.contains("IKEA's 3D viewer has no model of this product."))
    }

    /// A page on any other host never asks IKEA's viewer.
    @Test func anotherSitesPageNeverAsksIKEAsViewer() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        #expect(!setup.transport.requests.contains { $0.url.host() == "web-api.ikea.com" })
    }

    @Test func catalogHitStopsTheSearch() async throws {
        let page = try Self.page("jsonld-product-3dmodel")
        let first = try setup(page: .success(page))
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        let found = await firstJob.findModel()
        let entry = try #require(found.entry)
        let second = try setup(page: .success(page))
        let job = job(second)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        #expect(search.result == .inCatalog(try catalog.entry(id: entry.id)))
        #expect(second.transport.requests.isEmpty)
        #expect(second.generator.callCount == 0)
    }

    /// A found entry whose model shows the other hand is finished mirrored, the catalog's file untouched; with no
    /// finisher the model is left as found (decision 545).
    @Test func aFoundModelIsMirroredToTheHandChosen() async throws {
        var setup = try setup(page: .success(try Self.page("jsonld-product-3dmodel")))
        let finisher = StandInFinisher()
        setup.services.finisher = finisher
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        var entry = try #require(await job.findModel().entry)
        entry.modelHand = .left
        let original = try #require(setup.services.catalog.modelURL(for: entry))
        let bytes = try Data(contentsOf: original)
        let work = folder.appending(path: "finish")
        let first = await ListingJob.finish(
            entry, selection: SelectionPhotoMatchTests.rightSnowWalnut, kind: .sectional, mirror: nil,
            services: setup.services, workFolder: work)
        let (finished, notes) = (first.model, first.notes)
        let walnut = try #require(BuiltInFinish.match("walnut")).color
        #expect(
            finisher.requests == [FinishRequest(mirror: true, frontTurnDegrees: entry.frontTurnDegrees, legs: walnut)])
        // With no page, the fabric has no swatch or photo, which is said.
        #expect(finished?.mirrored == true)
        #expect(notes == ["The page shows no swatch or photo of the fabric, Made-Up Snow, so the model keeps its own."])
        #expect(finished?.working.path.hasPrefix(work.path) == true)
        #expect(try Data(contentsOf: original) == bytes)
        // Mirror turned over by hand asks for the opposite, and an unknown hand says so.
        entry.modelHand = nil
        let second = await ListingJob.finish(
            entry, selection: SelectionPhotoMatchTests.rightSnowWalnut, kind: .sectional, mirror: nil,
            services: setup.services, workFolder: work)
        #expect(second.model?.mirrored == false)
        #expect(
            second.notes.first == "Drawing Room does not know which hand the model shows; use Mirror if it is wrong.")
        _ = await ListingJob.finish(
            entry, selection: nil, kind: .sectional, mirror: true, services: setup.services, workFolder: work)
        #expect(finisher.requests.last?.mirror == true)
        setup.services.finisher = nil
        let none = await ListingJob.finish(
            entry, selection: SelectionPhotoMatchTests.rightSnowWalnut, kind: .sectional, mirror: nil,
            services: setup.services, workFolder: work)
        #expect(none.model == nil)
    }

    /// A Cylindo viewer's model is the maker's own, made in the page's selection: it is still mirrored to the hand
    /// chosen, and neither its fabric nor its legs is finished (decision 858).
    @Test func aCylindoModelIsMirroredAndNotFinished() async throws {
        var setup = try setup(page: .success(try Self.page("jsonld-product-3dmodel")))
        let finisher = StandInFinisher()
        setup.services.finisher = finisher
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        var entry = try #require(await job.findModel().entry)
        entry.modelHand = .left
        let link = try #require(CylindoViewerModel.links(for: .init(customerID: "1234", code: "MADE-UP")).first)
        entry.provenance = .pageModel(url: link.url)
        let finish = await ListingJob.finish(
            entry, selection: SelectionPhotoMatchTests.rightSnowWalnut, kind: .sectional, mirror: nil,
            services: setup.services, workFolder: folder.appending(path: "finish"))
        #expect(finisher.requests == [FinishRequest(mirror: true, frontTurnDegrees: entry.frontTurnDegrees)])
        #expect(finish.model?.mirrored == true)
        #expect(finish.notes == [FinishPlan.makersOwnModelSentence])
        #expect(finish.available.isEmpty && finish.applied.isEmpty)
    }

    /// The page's swatch is downloaded through the transport once and baked at the page's stated width; legs the
    /// model does not have are said and cannot be turned on (decision 547).
    @Test func theSwatchIsDownloadedAndLegsNotFoundIsSaid() async throws {
        var setup = try setup(page: .success(try Self.page("jsonld-product-3dmodel")))
        let finisher = StandInFinisher(legsFound: false)
        setup.services.finisher = finisher
        let job = job(setup)
        let review = try await job.read(extractionModel: nil)
        let entry = try #require(await job.findModel().entry)
        let swatch = URL(string: "https://img.example.com/swatches/made-up-snow.jpg")!
        setup.transport.stub(swatch.absoluteString, .file(try photoFile("swatch.png")))
        var listing = review.listing
        listing.selection = SelectionPhotoMatchTests.rightSnowWalnut
        listing.swatches = [swatch]
        listing.swatchMeters = 0.1016
        let work = folder.appending(path: "finish")
        let finish = await ListingJob.finish(
            entry, selection: listing.selection, listing: listing, kind: .sectional, mirror: false,
            services: setup.services, workFolder: work)
        guard case .swatch(let file, let meters)? = finisher.requests.last?.upholstery else {
            Issue.record("expected the swatch in the request")
            return
        }
        #expect(meters == 0.1016 && file.path.hasPrefix(work.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(finish.notes == [FinishPlan.noLegsSentence])
        #expect(finish.available == [.upholstery])
        #expect(finish.applied.map(\.part) == [.upholstery])
        #expect(finish.applied.first?.source == .swatch(url: swatch.absoluteString))
        // Finishing again reads the swatch already downloaded.
        _ = await ListingJob.finish(
            entry, selection: listing.selection, listing: listing, kind: .sectional, mirror: false,
            parts: [.upholstery], services: setup.services, workFolder: work)
        #expect(setup.transport.requests.filter { $0.url == swatch }.count == 1)
        #expect(finisher.requests.last?.legs == nil)
    }

    @Test func pageModelIsCataloged() async throws {
        let page = try Self.page("jsonld-product-3dmodel")
        let setup = try setup(page: .success(page))
        let job = job(setup)
        let review = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .fromPage(let entry) = search.result else {
            Issue.record("expected the page's model, got \(search.result)")
            return
        }
        #expect(entry.provenance == .pageModel(url: review.listing.pageModels[0].url))
        #expect(Set(entry.productIdentifiers) == Set(review.listing.identifiers))
        #expect(catalog.modelURL(for: entry).map { FileManager.default.fileExists(atPath: $0.path) } == true)
        #expect(catalog.fullModelURL(for: entry) != nil)
        #expect(setup.generator.callCount == 0)
    }

    @Test func noPageModelOffersGeneration() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .offerGeneration(let offer) = search.result else {
            Issue.record("expected an offer, got \(search.result)")
            return
        }
        #expect(search.notes.contains("The page has no 3D model."))
        #expect(offer.preselected == 1)
        #expect(offer.estimate.words == "$0.30")
        #expect(offer.monthToDate.words == "$0.00" && offer.cap.words == "$10.00")
        #expect(setup.generator.callCount == 0)
    }

    @Test func generationRequiresConsent() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        #expect(await job.confirm(photo: 99) == nil)
        let consent = try #require(await job.confirm(photo: 1))
        let entry = try await job.generate(consent)
        #expect(setup.generator.submitCount == 1 && setup.generator.waitCount == 1)
        guard case .generated(let service, _, _, let cost, _) = entry.provenance else {
            Issue.record("expected a generated entry")
            return
        }
        #expect(service == "tripo" && cost.words == "$0.30")
        #expect(entry.frontTurnDegrees == 270)
        #expect(setup.spending.settled.map(\.words) == ["$0.30"])
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// The selection read from the page is kept on the entry generated for it (decision 542).
    @Test func aGeneratedEntryKeepsTheSelection() async throws {
        // Each fabric variant carries its own made-up GTIN, as most retailers publishing GTINs give (decision 553).
        var page = try Self.page("sectional-variants")
        page.jsonLD = page.jsonLD.map {
            $0.replacingOccurrences(
                of: #""sku": "made-up-sectional-right-245-regular-g20""#,
                with: #""sku": "made-up-sectional-right-245-regular-g20", "gtin13": "2000000000206""#
            ).replacingOccurrences(
                of: #""sku": "made-up-sectional-right-245-regular-g10""#,
                with: #""sku": "made-up-sectional-right-245-regular-g10", "gtin13": "2000000000107""#)
        }
        #expect(page.jsonLD.contains { $0.contains("2000000000206") && $0.contains("2000000000107") })
        let setup = try setup(page: .success(page))
        let job = job(setup, url: page.finalURL)
        let review = try await job.read(extractionModel: nil)
        let selection = try #require(review.listing.selection)
        guard case .offerGeneration = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let consent = try #require(await job.confirm(photo: 0))
        let entry = try await job.generate(consent)
        #expect(entry.selection == selection)
        #expect(try catalog.entry(id: entry.id).selection == selection)
        #expect(!entry.productIdentifiers.contains { $0.key.hasPrefix("retailer:example.com:") })
        #expect(entry.selection?.variantSKU == "made-up-sectional-right-245-regular-g20")
        #expect(entry.selection?.variantGTIN == "2000000000206")
        #expect(!entry.productIdentifiers.contains { $0.key.hasPrefix("gtin:") })

        // Another fabric of the same page, with another GTIN, is offered the model to reuse and recolor, not a second
        // generation (decision 553).
        var other = page
        other.finalURL = "https://www.example.com/products/made-up-sectional?variant=900007"
        let again = self.job(try self.setup(page: .success(other)), url: other.finalURL)
        _ = try await again.read(extractionModel: nil)
        guard case .samePageEntry(let found) = await again.findModel().result else {
            Issue.record("expected the entry offered from the same page")
            return
        }
        #expect(found.id == entry.id)
    }

    // MARK: The photo's hand (decision 543)

    private func sectionalOffer(_ setup: Setup, _ page: ProductPage) async throws -> (ListingJob, GenerationOffer) {
        let job = job(setup, url: page.finalURL)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            throw ListingFailure.catalog("expected an offer")
        }
        return (job, offer)
    }

    @Test func theOfferPreselectsTheChosenHand() async throws {
        let page = try Self.page("sectional-variants")
        let (_, offer) = try await sectionalOffer(try setup(page: .success(page), allClean: true), page)
        let chosen = try #require(offer.preselected)
        #expect(offer.match(at: chosen)?.hand == .same)
        #expect(offer.photos[chosen].lastPathComponent.contains("ash-right"))
        #expect(offer.line(at: chosen) == "Right-hand chaise, walnut legs")
        let left = try #require(offer.photos.indices.first { offer.match(at: $0)?.photoHand == .left })
        #expect(offer.isMirroredAfter(left))
        #expect(offer.line(at: left) == "Left-hand chaise: to be mirrored")
    }

    @Test func aGenerationRemembersThePhotosHand() async throws {
        let page = try Self.page("sectional-variants")
        let (job, offer) = try await sectionalOffer(try setup(page: .success(page), allClean: true), page)
        let left = try #require(offer.photos.indices.first { offer.match(at: $0)?.photoHand == .left })
        let consent = try #require(await job.confirm(photo: left))
        #expect(consent.photoHand == .left)
        let entry = try await job.generate(consent)
        #expect(entry.modelHand == .left)
    }

    @Test func aPendingGenerationKeepsThePhotosHand() async throws {
        let page = try Self.page("sectional-variants")
        let first = try setup(page: .success(page), generator: .running, allClean: true)
        let (firstJob, offer) = try await sectionalOffer(first, page)
        let left = try #require(offer.photos.indices.first { offer.match(at: $0)?.photoHand == .left })
        let consent = try #require(await firstJob.confirm(photo: left))
        let running = Task { try await firstJob.generate(consent) }
        try await Wait.until("the first import's generation to run") { first.generator.waitCount > 0 }
        running.cancel()
        _ = try? await running.value
        #expect(catalog.pendingGenerations(now: Date()).map(\.photoHand) == [.left])
        let second = try setup(page: .success(page))
        let job = job(second, url: page.finalURL)
        _ = try await job.read(extractionModel: nil)
        guard case .generatedEarlier(let entry) = await job.findModel().result else {
            Issue.record("expected the earlier generation")
            return
        }
        #expect(entry.modelHand == .left)
    }

    @Test func olderPendingRecordsDecode() throws {
        let record = PendingGeneration(
            taskID: "t-1", service: "tripo", identifiers: [], name: "Made-Up", maker: nil,
            productURL: "https://shop.example.com/p/made-up", photoURL: "0-a.jpg",
            estimate: Money(amount: 0.3, currency: "USD"), ledgerReservationID: nil,
            submittedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try ContractCoding.encoder.encode(record)
        #expect(!String(decoding: data, as: UTF8.self).contains("photoHand"))
        #expect(try ContractCoding.decoder.decode(PendingGeneration.self, from: data) == record)
    }

    @Test func capReachedRefusesBeforeUpload() async throws {
        let setup = try setup(
            page: .success(try pageWithoutModel()),
            spending: StandInSpending(capUSD: 10, spentUSD: Decimal(string: "9.90")!))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(
            throws: ListingFailure.capReached(
                "This month's generations come to $9.90 of the $10.00 cap; this one would cost $0.30.")
        ) {
            _ = try await job.generate(consent)
        }
        #expect(setup.generator.callCount == 0)
    }

    @Test func cancelAfterSubmitKeepsPending() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .running)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        let running = Task { try await job.generate(consent) }
        try await Wait.until("the generation to run") { setup.generator.waitCount > 0 }
        running.cancel()
        await #expect(throws: ListingFailure.canceledAfterCharge) { _ = try await running.value }
        #expect(catalog.pendingGenerations(now: Date()).count == 1)
        #expect(setup.spending.released == 0 && setup.spending.settled.isEmpty)
        #expect(try await setup.spending.monthToDate().words == "$0.30")
    }

    @Test func pendingIsFinishedNotPaidAgain() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .running)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        let running = Task { try await firstJob.generate(consent) }
        try await Wait.until("the first import's generation to run") { first.generator.waitCount > 0 }
        running.cancel()
        _ = try? await running.value
        let second = try setup(page: .success(page))
        let job = job(second)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .generatedEarlier(let entry) = search.result else {
            Issue.record("expected the earlier generation, got \(search.result)")
            return
        }
        #expect(second.generator.submitCount == 0 && second.generator.waitCount == 1)
        #expect(entry.frontTurnDegrees == 270)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// No second generation of a product is paid for while one is pending (decision 612).
    @Test func noSecondGenerationIsPaidForWhileOneIsPending() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .running)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        let running = Task { try await firstJob.generate(consent) }
        try await Wait.until("the first import's generation to run") { first.generator.waitCount > 0 }
        // An offer made before the other import paid is refused at the consent.
        let third = try setup(page: .success(page))
        let thirdJob = job(third)
        _ = try await thirdJob.read(extractionModel: nil)
        _ = await thirdJob.offer(droppedPhotos: [try photoFile("dropped.png")])
        let late = try #require(await thirdJob.confirm(photo: 0))
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await thirdJob.generate(late) }
        #expect(third.generator.submitCount == 0)
        running.cancel()
        _ = try? await running.value
    }

    // MARK: One payment for one product (decision 1900)

    /// Spending whose reservations wait for a second caller, at most half a second, so two generations that could both
    /// be paid for are.
    private final class MeetingSpending: GenerationSpending {
        let base = StandInSpending()
        private let arrived = Mutex(0)

        func monthToDate() async throws(SpendingError) -> Money { try await base.monthToDate() }
        func cap() async throws(SpendingError) -> Money { try await base.cap() }
        func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation {
            arrived.withLock { $0 += 1 }
            for _ in 0..<50 where arrived.withLock({ $0 }) < 2 { try? await Task.sleep(for: .milliseconds(10)) }
            return try await base.reserve(estimate: estimate, service: service)
        }
        func settle(_ reservation: SpendingReservation, cost: Money) async {
            await base.settle(reservation, cost: cost)
        }
        func release(_ reservation: SpendingReservation) async { await base.release(reservation) }
    }

    /// A generator whose tasks finish once `open()` is called.
    private final class GatedGenerator: ModelGenerating {
        let base: StandInGenerator
        private let isOpen = Mutex(false)

        init(model: URL) { base = StandInGenerator(.done(model: model)) }

        var service: String { base.service }
        func open() { isOpen.withLock { $0 = true } }
        func estimate(_ options: GenerationOptions) -> Money { base.estimate(options) }
        func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
            try await base.submit(photo: photo, options: options)
        }
        func wait(
            for task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
        ) async throws(GenerationError) -> GeneratedModel {
            let result = try await base.wait(for: task, into: folder, progress: progress)
            while !isOpen.withLock({ $0 }) {
                if Task.isCancelled { throw .canceled }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return result
        }
    }

    private func offered(_ setup: Setup) async throws -> (job: ListingJob, consent: GenerationConsent) {
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration = await job.findModel().result else {
            throw ListingFailure.catalog("expected an offer")
        }
        return (job, try #require(await job.confirm(photo: 1)))
    }

    /// The entry a search found by its page alone: the made-up page gives no number of its product (decision 453).
    private func samePageEntry(_ search: ModelSearch) -> CatalogEntry? {
        if case .samePageEntry(let entry) = search.result { return entry }
        return nil
    }

    /// Two generations of one product confirmed together are paid for once: neither had written its pending record
    /// when the other looked for one.
    @Test func twoGenerationsOfAProductAtOnceArePaidForOnce() async throws {
        var setup = try setup(page: .success(try pageWithoutModel()))
        let spending = MeetingSpending()
        setup.services.spending = spending
        let first = try await offered(setup)
        let second = try await offered(setup)
        async let one = try? first.job.generate(first.consent)
        async let two = try? second.job.generate(second.consent)
        let made = await [one, two].compactMap(\.self)
        #expect(made.count == 1)
        #expect(setup.generator.submitCount == 1)
        #expect(spending.base.reservations == 1)
    }

    /// A model made and cataloged between a product's offer and its Generate is used, not paid for again.
    @Test func aModelMadeSinceTheOfferIsNotPaidForAgain() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let first = try await offered(setup)
        let second = try await offered(setup)
        let entry = try await first.job.generate(first.consent)
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await second.job.generate(second.consent) }
        #expect(setup.generator.submitCount == 1)
        #expect(samePageEntry(await second.job.findModel())?.id == entry.id)
    }

    /// An owner who looked past an older model of the same page can still generate: only a model saved since the search
    /// began stops the payment.
    @Test func anOlderModelLookedPastDoesNotStopAGeneration() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let url = try #require(ProductIdentifier.canonicalURL("https://shop.example.com/p/made-up"))
        let first = try await offered(setup)
        let identifiers = await first.job.identifiers
        let page = try #require(identifiers.first { $0.key.hasPrefix("url:") } ?? url)
        let older = try catalog.add(
            CatalogEntryDraft(
                identifiers: [page], name: "Made-Up Older", maker: nil, dimensions: nil, price: nil,
                productURL: "https://shop.example.com/p/made-up", photoURLs: [],
                provenance: .pageModel(url: "https://shop.example.com/made-up.usdz"), frontTurnDegrees: 0),
            workingModel: try fakeModel("older.usdz"), fullModel: nil, photos: [])
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .samePageEntry(let found) = await job.findModel().result else {
            Issue.record("expected the page's older model")
            return
        }
        #expect(found.id == older.id)
        guard case .offerGeneration = await job.findModel(pastSamePage: true).result else {
            Issue.record("expected an offer")
            return
        }
        let consent = try #require(await job.confirm(photo: 1))
        let entry = try await job.generate(consent)
        #expect(entry.id != older.id)
        #expect(setup.generator.submitCount == 1)
    }

    /// A search made while the product's model is being generated waits for it, rather than download it beside it and
    /// catalog it twice.
    @Test func aSearchWaitsForTheGenerationUnderWay() async throws {
        var setup = try setup(page: .success(try pageWithoutModel()))
        let generator = GatedGenerator(model: try fakeModel("gated.glb"))
        setup.services.generator = generator
        let first = try await offered(setup)
        let making = Task { try await first.job.generate(first.consent) }
        try await Wait.until("the generation to be waited for") { generator.base.waitCount > 0 }
        let other = job(setup)
        _ = try await other.read(extractionModel: nil)
        let searching = Task { await other.findModel() }
        try await Task.sleep(for: .milliseconds(200))
        generator.open()
        let entry = try await making.value
        #expect(samePageEntry(await searching.value)?.id == entry.id)
        #expect(generator.base.waitCount == 1)
        #expect(try catalog.entries().count == 1)
    }

    /// A generation paid for earlier reports its download's progress (decision 613).
    @Test func thePendingDownloadReportsProgress() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .running)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        let running = Task { try await firstJob.generate(consent) }
        try await Wait.until("the first import's generation to run") { first.generator.waitCount > 0 }
        running.cancel()
        _ = try? await running.value
        let second = try setup(page: .success(page))
        let job = job(second)
        _ = try await job.read(extractionModel: nil)
        let seen = ProgressRecorder()
        let search = await job.findModel(generationProgress: { seen.append($0.fraction) })
        guard case .generatedEarlier = search.result else {
            Issue.record("expected the earlier generation, got \(search.result)")
            return
        }
        #expect(seen.values.contains(1))
    }

    // MARK: The charge kept (decision 453)

    @Test func aLostAnswerKeepsTheReservationAndAPendingRecord() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .losingAnswer)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(throws: ListingFailure.generation(.outcomeUnknown("made-up dropped connection"))) {
            _ = try await job.generate(consent)
        }
        #expect(setup.spending.released == 0 && setup.spending.settled.isEmpty)
        let pending = try #require(catalog.pendingGenerations(now: Date()).first)
        #expect(!pending.isConfirmed && !pending.canRetry)
        #expect(pending.ledgerReservationID != nil)
        #expect(catalog.pendingGenerations(now: Date()).count == 1)
    }

    @Test func aRefusalReleasesTheReservationAndLeavesNoRecord() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .rejecting)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(throws: ListingFailure.generation(.rejected(code: 2010, message: "made-up refusal"))) {
            _ = try await job.generate(consent)
        }
        #expect(setup.spending.released == 1)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// A busy service started nothing: the price is given back and no record is left (decision 1341).
    @Test func aBusyServiceReleasesTheReservationAndLeavesNoRecord() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .busy)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(throws: ListingFailure.generation(.busy)) { _ = try await job.generate(consent) }
        #expect(setup.spending.released == 1 && setup.spending.settled.isEmpty)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    @Test func nothingIsSubmittedWhenThePendingRecordCannotBeWritten() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        // `catalog/pending` as a file: no record can be written there.
        try FileManager.default.createDirectory(
            at: folder.appending(path: "catalog"), withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "catalog/pending"))
        do {
            _ = try await job.generate(consent)
            Issue.record("expected a refusal")
        } catch {
            guard case .catalog = error else {
                Issue.record("expected a catalog failure, got \(error)")
                return
            }
        }
        #expect(setup.generator.submitCount == 0)
        #expect(setup.spending.released == 1)
    }

    @Test func aLostAnswerIsNeverOfferedAgainUntilDiscarded() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .losingAnswer)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        _ = try? await firstJob.generate(consent)
        let spending = StandInSpending()
        let second = try setup(page: .success(page), spending: spending)
        let job = job(second)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findModel()
        guard case .pendingGeneration(let pending, let reason) = search.result else {
            Issue.record("expected the pending generation, got \(search.result)")
            return
        }
        // The page gives only its address, so the pending generation may be another variant's (the re-review's R5).
        #expect(reason.hasPrefix("It may be another size or color's"))
        #expect(second.generator.callCount == 0)
        await #expect(throws: ListingFailure.self) { _ = try await job.retryPending(pending) }
        #expect(await job.discardPending(pending))
        #expect(spending.settled == [pending.estimate])
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
        // A record no longer in the catalog was settled when it went: discarding it again is refused, and counts
        // nothing (decision 640).
        #expect(!(await job.discardPending(pending)))
        #expect(spending.settled == [pending.estimate])
        guard case .offerGeneration = await job.findModel().result else {
            Issue.record("expected an offer once the pending generation is discarded")
            return
        }
    }

    /// A pending generation sharing a strong identifier with the product is this product's: no variant sentence.
    @Test func aPendingGenerationOfTheSameProductIsNotCalledAVariant() async throws {
        let page = try Self.page("jsonld-product-3dmodel")
        let identifiers = ListingParser.parse(page).identifiers
        #expect(identifiers.contains { $0.isStrong })
        try catalog.addPending(
            PendingGeneration(
                taskID: "made-up-task-strong", service: "tripo", identifiers: identifiers, name: "Made-up",
                maker: nil, productURL: "https://shop.example.com/p/made-up", photoURL: "photo.png",
                estimate: Money(amount: Decimal(string: "0.30")!, currency: "USD"), ledgerReservationID: nil,
                submittedAt: Date()))
        let setup = try setup(page: .success(page), generator: .timingOut)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .pendingGeneration(_, let reason) = await job.findModel().result else {
            Issue.record("expected the pending generation")
            return
        }
        #expect(!reason.contains("another size or color"))
    }

    @Test func aTimedOutGenerationStopsTheSearchAndIsRetried() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .timingOut)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        await #expect(throws: ListingFailure.generation(.timedOut)) { _ = try await firstJob.generate(consent) }
        #expect(first.spending.released == 0 && first.spending.settled.isEmpty)
        // Still timing out: the search stops at it, with no new offer.
        let second = try setup(page: .success(page), generator: .timingOut)
        let secondJob = job(second)
        _ = try await secondJob.read(extractionModel: nil)
        guard case .pendingGeneration(let pending, _) = await secondJob.findModel().result else {
            Issue.record("expected the pending generation")
            return
        }
        #expect(pending.canRetry && second.generator.submitCount == 0)
        // Retried once the service answers: downloaded without paying again.
        let third = try setup(page: .success(page))
        let thirdJob = job(third)
        _ = try await thirdJob.read(extractionModel: nil)
        let entry = try await thirdJob.retryPending(pending)
        #expect(entry.frontTurnDegrees == 270)
        #expect(third.generator.submitCount == 0)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// A model that cannot be cataloged keeps its record, whose discard and retry settle nothing more: the ledger holds
    /// what Tripo charged, not the estimate (decision 1613).
    @Test func aDiscardAfterCatalogingFailedKeepsTheActualCost() async throws {
        var setup = try setup(page: .success(try pageWithoutModel()))
        let actual = Money(amount: Decimal(string: "0.37")!, currency: "USD")
        setup.services.generator = CostlyGenerator(base: setup.generator, cost: actual)
        setup.services.catalog = RecordingCatalog(base: catalog, calls: CallRecorder(), addFails: true)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(throws: ListingFailure.self) { _ = try await job.generate(consent) }
        #expect(setup.spending.settled == [actual])
        let pending = try #require(catalog.pendingGenerations(now: Date()).first)
        #expect(pending.canRetry)
        await #expect(throws: ListingFailure.self) { _ = try await job.retryPending(pending) }
        #expect(setup.spending.settled == [actual])
        #expect(await job.discardPending(pending))
        #expect(setup.spending.settled == [actual])
    }

    /// Canceled while its model is prepared, a generation whose files are gone can still be downloaded (decision 1610).
    @Test func aCancelDuringAFailedPreparationKeepsTheGeneration() async throws {
        var setup = try setup(page: .success(try pageWithoutModel()))
        let preparer = HeldPreparer(
            base: StandInPreparer(working: try fakeModel("working.usdz"), full: nil), succeeds: false)
        setup.services.preparer = preparer
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        let running = Task { try await job.generate(consent) }
        try await Wait.until("the model's preparation to start") { preparer.hasStarted }
        running.cancel()
        preparer.release()
        await #expect(throws: ListingFailure.canceledAfterCharge) { _ = try await running.value }
        #expect(catalog.pendingGenerations(now: Date()).first?.canRetry == true)
    }

    /// A generation found only by the page's address may be another variant's: it is said, and the entry takes nothing
    /// from the variant on the page now (decision 1614).
    @Test func aGenerationFoundByItsPageTakesNothingFromThisVariant() async throws {
        let page = try pageWithoutModel()
        let first = try setup(page: .success(page), generator: .timingOut)
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        _ = await firstJob.findModel()
        let consent = try #require(await firstJob.confirm(photo: 1))
        _ = try? await firstJob.generate(consent)

        var other = page
        other.selectedControls = [ProductPage.SelectedControl(group: "Color", value: "Made-Up Blue")]
        let job = job(try setup(page: .success(other)))
        let review = try await job.read(extractionModel: nil)
        #expect(review.listing.selection != nil && !review.listing.photos.isEmpty)
        let search = await job.findModel()
        let entry = try #require(search.entry)
        #expect(search.notes.contains { $0.hasPrefix("It may be another size or color's") })
        #expect(entry.selection == nil && entry.dimensions == nil && entry.photoURLs.isEmpty && entry.prices.isEmpty)
    }

    /// The same job's own generation, finished later, keeps the page's details.
    @Test func aJobsOwnGenerationKeepsThePagesDetails() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .timingOut)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        _ = try? await job.generate(consent)
        let pending = try #require(catalog.pendingGenerations(now: Date()).first)
        #expect(await job.isThisProducts(pending))
    }

    /// What a task cost is an optional field: a record an earlier build wrote reads without it, and one without it is
    /// written as before (decision 1610).
    @Test func aPendingRecordsCostIsOptional() throws {
        var record = PendingGeneration(
            taskID: "t-1", service: "tripo", identifiers: [], name: "Made-Up", maker: nil,
            productURL: "https://shop.example.com/p/made-up", photoURL: "0-a.jpg",
            estimate: Money(amount: 0.3, currency: "USD"), ledgerReservationID: nil,
            submittedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let before = try ContractCoding.encoder.encode(record)
        #expect(!String(decoding: before, as: UTF8.self).contains("chargedCost"))
        #expect(try !ContractCoding.decoder.decode(PendingGeneration.self, from: before).isCostSettled)
        record.chargedCost = Money(amount: Decimal(string: "0.37")!, currency: "USD")
        let after = try ContractCoding.decoder.decode(
            PendingGeneration.self, from: try ContractCoding.encoder.encode(record))
        #expect(after.chargedCost == record.chargedCost && after.isCostSettled && after.canRetry)
    }

    @Test func failedGenerationIsFree() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()), generator: .failing)
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let consent = try #require(await job.confirm(photo: 1))
        await #expect(throws: ListingFailure.generation(.ended(status: "failed"))) {
            _ = try await job.generate(consent)
        }
        #expect(setup.spending.settled.map(\.words) == ["$0.00"])
        #expect(try catalog.entries().isEmpty)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    @Test func unreadablePageSaysWhy() async throws {
        let setup = try setup(page: .failure(.unreachable("made-up reason")))
        await #expect(throws: ListingFailure.pageUnreadable("The page did not load: made-up reason")) {
            _ = try await self.job(setup).read(extractionModel: nil)
        }
        #expect(setup.datasets.listings.isEmpty)
    }

    /// Each product read is looked up in the datasets once, measurement only (decision 452).
    @Test func aReadProductIsLookedUpInTheDatasets() async throws {
        let setup = try setup(page: .success(try Self.page("jsonld-product-3dmodel")))
        _ = try await job(setup).read(extractionModel: nil)
        #expect(setup.datasets.names == ["Made-Up Lounge Chair"])
    }

    @Test func blockedPageFallsBack() async throws {
        let setup = try setup(page: .failure(.blocked(site: "shop.example.com", status: 403)))
        do {
            _ = try await job(setup).read(extractionModel: nil)
            Issue.record("a blocked page was read")
        } catch {
            guard case .noProduct = error else { throw error }
            #expect(error.description.contains("Paste the product's description"))
            #expect(error.description.contains("drop its photos"))
            #expect(error.description.contains(ListingJob.refusedHint))
            #expect(!error.description.contains(ListingJob.refusedCapturedHint))
        }
    }

    /// A refusal page that loads with 200 is told apart from a page without a product, naming the site (decision 450).
    @Test func aRefusalPageNamesTheSiteAndFallsBack() async throws {
        let setup = try setup(page: .success(try Self.page("refusal-page")))
        await #expect(
            throws: ListingFailure.noProduct(
                "shop.example.com refused to show the page to Drawing Room. \(ListingJob.refusedHint)")
        ) {
            _ = try await self.job(setup).read(extractionModel: nil)
        }
    }

    @Test func newPriceOnCatalogHitIsRecorded() async throws {
        var page = try Self.page("jsonld-product-3dmodel")
        let first = try setup(page: .success(page))
        let firstJob = job(first)
        _ = try await firstJob.read(extractionModel: nil)
        let entry = try #require(await firstJob.findModel().entry)
        let before = entry.prices.count
        // The same product at a new made-up price.
        page.jsonLD = page.jsonLD.map { $0.replacingOccurrences(of: "\"80.00\"", with: "\"95.00\"") }
        let second = try setup(page: .success(page))
        let job = job(second)
        _ = try await job.read(extractionModel: nil)
        guard case .inCatalog(let updated) = await job.findModel().result else {
            Issue.record("expected a catalog hit")
            return
        }
        #expect(updated.prices.count == before + 1)
        #expect(updated.latestPrice?.price.words == "$95.00")
    }

    @Test func droppedPhotosCanBeGenerated() async throws {
        let setup = try setup(page: .failure(.blocked(site: "shop.example.com", status: 403)))
        let job = job(setup, url: "https://shop.example.com/p/made-up-blocked-chair?ref=made-up")
        _ = try? await job.read(extractionModel: nil)
        let photos = [try photoFile("dropped-a.png"), try photoFile("dropped-b.png")]
        let offer = try #require(await job.offer(droppedPhotos: photos))
        #expect(offer.photos.count == 2)
        let consent = try #require(await job.confirm(photo: 0))
        let entry = try await job.generate(consent)
        #expect(entry.identifiers == ["url:https://shop.example.com/p/made-up-blocked-chair"])
    }

    /// The owner's photo is added after the page's, which stay, and is selected (decision 1280).
    @Test func addingToAnOfferKeepsThePagesPhotosAndSelectsTheAddedOne() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let added = try #require(await job.offer(adding: [try photoFile("own-a.png")]))
        #expect(added.photos.count == offer.photos.count + 1)
        #expect(Array(added.photos.prefix(offer.photos.count)) == offer.photos)
        #expect(added.preselected == offer.photos.count)
        #expect(added.ownPhotos == [offer.photos.count])
        #expect(added.stats.count == added.photos.count)
        // A second addition keeps the first, and its copy does not overwrite the first's.
        let again = try #require(await job.offer(adding: [try photoFile("own-a.png")]))
        #expect(again.photos.count == offer.photos.count + 2)
        #expect(again.ownPhotos == [offer.photos.count, offer.photos.count + 1])
        #expect(again.preselected == offer.photos.count + 1)
        #expect(Set(again.photos).count == again.photos.count)
        #expect(again.photos.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // The chosen photo is the one generated from.
        let consent = try #require(await job.confirm(photo: offer.photos.count + 1))
        #expect(consent.photo == again.photos[offer.photos.count + 1])
    }

    /// Adding holds `maximumPhotos`, the page's photos giving way from their end (decision 1280).
    @Test func addingHoldsTheCap() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let ownCount = ListingJob.maximumPhotos - 1
        let own = try (0..<ownCount).map { try photoFile("own-\($0).png") }
        let added = try #require(await job.offer(adding: own))
        #expect(added.photos.count == ListingJob.maximumPhotos)
        #expect(added.photos.first == offer.photos.first)
        #expect(added.ownPhotos == Set(1..<ListingJob.maximumPhotos))
        #expect(added.preselected == 1)
        // One more: the page's last photo gives way before the owner's earlier ones.
        let more = try #require(await job.offer(adding: [try photoFile("own-last.png")]))
        #expect(more.photos.count == ListingJob.maximumPhotos)
        #expect(!more.photos.contains(offer.photos[0]))
        #expect(Array(more.photos.prefix(ownCount)) == Array(added.photos.suffix(ownCount)))
        #expect(more.ownPhotos == Set(0..<ListingJob.maximumPhotos))
        // More than the cap keeps the first of the owner's.
        let many = try (0..<(ListingJob.maximumPhotos + 2)).map { try photoFile("many-\($0).png") }
        let full = try #require(await job.offer(adding: many))
        #expect(full.photos.count == ListingJob.maximumPhotos)
        #expect(full.ownPhotos.count == ListingJob.maximumPhotos)
        #expect(full.photos.first?.lastPathComponent.hasSuffix("many-0.png") == true)
    }

    /// An owner's photo is never dimmed, and is captioned "Your photo" (decision 1280).
    @Test func anOwnersPhotoIsNotDimmedAndSaysSo() async throws {
        var setup = try setup(page: .success(try pageWithoutModel()))
        // The owner's photo reads as busy, and is captioned as theirs all the same.
        setup.services.photoContent = StandInPhotoContent(
            ["own-room.png": PhotoContent(textCharacters: 40, salientObjects: 3)])
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
        let added = try #require(await job.offer(adding: [try photoFile("own-room.png")]))
        let own = try #require(added.ownPhotos.first)
        #expect(added.isDimmed(0))
        #expect(!added.isDimmed(own))
        #expect(added.line(at: own) == "Your photo")
        #expect(added.line(at: 0) != "Your photo")
        #expect(!added.isOwnPhoto(0) && added.isOwnPhoto(own))
    }

    /// With no offer yet, adding builds one from the owner's photos alone (decision 1280).
    @Test func addingWithNoOfferBuildsOne() async throws {
        let setup = try setup(page: .failure(.blocked(site: "shop.example.com", status: 403)))
        let job = job(setup, url: "https://shop.example.com/p/made-up-blocked-chair?ref=made-up")
        _ = try? await job.read(extractionModel: nil)
        let offer = try #require(
            await job.offer(adding: [try photoFile("dropped-a.png"), try photoFile("dropped-b.png")]))
        #expect(offer.photos.count == 2)
        #expect(offer.ownPhotos == [0, 1])
        let consent = try #require(await job.confirm(photo: 0))
        let entry = try await job.generate(consent)
        #expect(entry.identifiers == ["url:https://shop.example.com/p/made-up-blocked-chair"])
    }

    /// Two additions at once are taken one after the other, and both photos stay (decision 1280).
    @Test func twoAdditionsAtOnceKeepBoth() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let first = try photoFile("own-first.png")
        let second = try photoFile("own-second.png")
        async let a = job.offer(adding: [first])
        async let b = job.offer(adding: [second])
        let results = await [a, b].compactMap { $0 }
        let last = try #require(results.max { $0.photos.count < $1.photos.count })
        #expect(last.photos.count == offer.photos.count + 2)
        #expect(last.photos.contains { $0.lastPathComponent.hasSuffix("own-first.png") })
        #expect(last.photos.contains { $0.lastPathComponent.hasSuffix("own-second.png") })
        #expect(last.ownPhotos.count == 2)
        let consent = try #require(await job.confirm(photo: offer.photos.count + 1))
        #expect(last.photos.contains(consent.photo))
    }

    /// A file that is not an image is not offered, and its copy is deleted (decision 1280).
    @Test func aFileThatIsNotAnImageIsDropped() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let text = folder.appending(path: "notes.txt")
        try Data("not a photo".utf8).write(to: text)
        #expect(await job.offer(adding: [text]) == nil)
        let added = try #require(await job.offer(adding: [text, try photoFile("own-photo.png")]))
        #expect(added.photos.count == offer.photos.count + 1)
        #expect(!added.photos.contains { $0.lastPathComponent.hasSuffix("notes.txt") })
        let copies = Set(added.photos.map { $0.deletingLastPathComponent() })
        for folder in copies {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(!names.contains { $0.hasSuffix("notes.txt") })
        }
        // With no offer, a text file alone makes none.
        let blocked = try self.setup(page: .failure(.blocked(site: "shop.example.com", status: 403)))
        let other = self.job(blocked)
        _ = try? await other.read(extractionModel: nil)
        #expect(await other.offer(adding: [text]) == nil)
    }

    /// A file over the size cap is not added, and the offer stays as it was (decision 1280).
    @Test func aFileTooBigIsNotAdded() async throws {
        let setup = try setup(page: .success(try pageWithoutModel()))
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            Issue.record("expected an offer")
            return
        }
        let big = folder.appending(path: "own-too-big.png")
        #expect(FileManager.default.createFile(atPath: big.path, contents: Data([0x89, 0x50, 0x4E, 0x47])))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(ListingJob.maximumPhotoBytes) + 1)
        try handle.close()
        #expect(await job.offer(adding: [big]) == nil)
        let consent = try #require(await job.confirm(photo: offer.photos.count - 1))
        #expect(consent.photo == offer.photos.last)
    }

    // MARK: Wall art (decision 1197)

    /// A scripted extraction that proposes `kind` and nothing else.
    private struct KindExtractor: PieceExtracting {
        var kind: FurnitureKind
        var modelNames: [String] { ["made-up-model"] }
        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            PieceFormProposal(kind: kind)
        }
    }

    /// Wall art downloads the page's photos and nothing else: no catalog, pending generation, page model, library,
    /// generation or spend is asked.
    @Test func wallArtSkipsTheModelSearchAndTheOffer() async throws {
        let page = try Self.page("wall-art-framed")
        var setup = try setup(page: .success(page))
        let calls = CallRecorder()
        setup.services.catalog = RecordingCatalog(base: catalog, calls: calls)
        setup.services.preparer = RecordingPreparer(calls: calls)
        setup.services.library = RecordingLibrary(calls: calls)
        setup.services.extractor = KindExtractor(kind: .wallArt)
        let job = job(setup, url: "https://shop.example.com/made-up-harbor-at-dusk/710001")
        let review = try await job.read(extractionModel: "made-up-model")
        #expect(review.isWallArt)
        let search = await job.findArtPhotos()
        guard case .wallArt(let photos) = search.result else {
            Issue.record("expected the artwork's photos, got \(search.result)")
            return
        }
        #expect(photos.count == 2)
        #expect(photos.map { $0.lastPathComponent } == ["0-room.jpg", "1-art.jpg"])
        #expect(search.entry == nil)
        #expect(calls.names.isEmpty)
        #expect(setup.generator.callCount == 0)
        let requested = setup.transport.requests.map(\.url.absoluteString)
        #expect(requested == ListingParser.parse(page).photos.map(\.absoluteString))
    }

    @Test func aWallArtPageIsMarkedAndSized() async throws {
        var setup = try setup(page: .success(try Self.page("wall-art-framed")))
        setup.services.extractor = KindExtractor(kind: .wallArt)
        let review = try await job(setup).read(extractionModel: "made-up-model")
        #expect(review.isWallArt)
        #expect(review.proposal.kind == .wallArt)
        let width = try #require(review.proposal.width)
        #expect(abs(width.meters - 0.6604) < 1e-9)
        #expect(width.quote == "Framed size 26 x 38 in")
        #expect(abs((review.proposal.height?.meters ?? 0) - 38 * 0.0254) < 1e-9)
        let depth = try #require(review.proposal.depth)
        #expect(abs(depth.meters - 0.035) < 1e-12)
        #expect(depth.quote == "Typical depth for wall art")
        #expect(review.notes.contains(ArtText.reviewLine))
    }

    /// A framed print read as something else, taken as wall art, is reviewed as one read as art, from what the job
    /// holds already: nothing is loaded, asked or spent (decision 1493).
    @Test func aMisreadPageTakenAsWallArtIsReviewedAsOne() async throws {
        let page = try Self.page("wall-art-framed")
        var misread = try setup(page: .success(page))
        misread.services.extractor = KindExtractor(kind: .armchair)
        let job = job(misread)
        let review = try await job.read(extractionModel: "made-up-model")
        #expect(!review.isWallArt)
        let taken = await job.wallArtReview(of: review)
        var art = try setup(page: .success(page))
        art.services.extractor = KindExtractor(kind: .wallArt)
        let read = try await self.job(art).read(extractionModel: "made-up-model")
        #expect(taken.isWallArt && taken.proposal == read.proposal && taken.listing == read.listing)
        #expect(taken.notes == read.notes)
        #expect(await job.wallArtReview(of: taken) == taken)
        #expect(misread.transport.requests.isEmpty && misread.generator.callCount == 0)
    }

    @Test func aKeywordMakesWallArtWithoutAnExtraction() async throws {
        let page = try Self.page("wall-art-lettered")
        #expect(ListingParser.parse(page).name == "Made-up Framed Print")
        let setup = try setup(page: .success(page))
        let review = try await job(setup).read(extractionModel: nil)
        #expect(review.isWallArt)
        #expect(review.proposal.kind == .wallArt)
        // The page's own depth is kept, not the typical one.
        #expect(abs((review.proposal.depth?.meters ?? 0) - 1.5 * 0.0254) < 1e-9)
    }

    @Test func aSofaPageIsNotWallArt() async throws {
        let page = try pageWithoutModel()
        let setup = try setup(page: .success(page))
        let job = job(setup)
        let review = try await job.read(extractionModel: nil)
        let listing = ListingParser.parse(page)
        #expect(!review.isWallArt)
        #expect(
            review
                == ListingReview(
                    listing: listing, proposal: ListingProposal.merged(listing: listing, extracted: nil),
                    notes: listing.notes))
        guard case .offerGeneration = await job.findModel().result else {
            Issue.record("expected the model route's offer")
            return
        }
    }

    /// A scripted extraction that proposes wall art with `width` and `height` in inches.
    private struct SizedExtractor: PieceExtracting {
        var width: Double
        var height: Double
        var depth: Double?
        var modelNames: [String] { ["made-up-model"] }
        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            PieceFormProposal(
                kind: .wallArt,
                width: PieceFormProposal.Dimension(meters: width * 0.0254, quote: Self.quote(width)),
                depth: depth.map { PieceFormProposal.Dimension(meters: $0 * 0.0254, quote: Self.quote($0)) },
                height: PieceFormProposal.Dimension(meters: height * 0.0254, quote: Self.quote(height)))
        }
        static func quote(_ inches: Double) -> String {
            inches == inches.rounded() ? "\(Int(inches)) in" : "\(inches) in"
        }
    }

    /// The extraction's width and height are a guess when the page states no art size: they are cleared, each with a
    /// sentence, never kept as read.
    @Test func aGuessedArtSizeIsNotKeptAsRead() async throws {
        var page = try Self.page("wall-art-framed")
        page.detailsText = "Frame: black wood, 1 in wide\nReady to hang."
        page.visibleText = "Made-Up Harbor at Dusk\nBy Made-Up Print House\n$189.00\nReady to hang."
        var setup = try setup(page: .success(page))
        setup.services.extractor = SizedExtractor(width: 20, height: 30)
        let review = try await job(setup).read(extractionModel: "made-up-model")
        #expect(review.isWallArt)
        #expect(review.proposal.width == nil)
        #expect(review.proposal.height == nil)
        #expect(
            review.proposal.dropped.contains(
                "The width it gave, 20 in, is not a size the page states; type the artwork's size."))
        #expect(
            review.proposal.dropped.contains(
                "The height it gave, 30 in, is not a size the page states; type the artwork's size."))
    }

    /// The page's framed size replaces the lettered one the merge kept: the merge's sentence about the lettered size is
    /// gone, and the extraction's value is set against the framed size instead.
    @Test func theArtSizeReplacesAStaleDroppedSentence() async throws {
        var page = try Self.page("wall-art-lettered")
        page.visibleText += "\nFramed size 26 x 38 in"
        var setup = try setup(page: .success(page))
        setup.services.extractor = SizedExtractor(width: 24.5, height: 38)
        let review = try await job(setup).read(extractionModel: "made-up-model")
        #expect(abs((review.proposal.width?.meters ?? 0) - 26 * 0.0254) < 1e-9)
        #expect(!review.proposal.dropped.contains { $0.contains("24\"W") })
        #expect(
            review.proposal.dropped.contains(
                "The width it gave, 24.5 in, differs from the page's Framed size 26 x 38 in; the page's is kept."))
        // The height it gave is the framed height: nothing is said of it.
        #expect(!review.proposal.dropped.contains { $0.hasPrefix("The height it gave") })
    }

    /// The page's framed depth replaces the lettered one: the merge's sentence about the lettered depth is gone, and
    /// the extraction's depth is set against the framed one instead.
    @Test func theArtDepthReplacesAStaleDroppedSentence() async throws {
        var page = try Self.page("wall-art-lettered")
        page.visibleText += "\nFramed size 26 x 38 x 2 in"
        var setup = try setup(page: .success(page))
        setup.services.extractor = SizedExtractor(width: 26, height: 38, depth: 1.75)
        let review = try await job(setup).read(extractionModel: "made-up-model")
        #expect(abs((review.proposal.depth?.meters ?? 0) - 2 * 0.0254) < 1e-9)
        #expect(!review.proposal.dropped.contains { $0.contains("1.5\"D") })
        #expect(
            review.proposal.dropped.contains(
                "The depth it gave, 1.75 in, differs from the page's Framed size 26 x 38 x 2 in; the page's is kept."))
    }

    /// A page that lists no photos asks for none and says to drop one.
    @Test func aPageWithNoPhotosSaysDropOne() async throws {
        var page = try Self.page("wall-art-framed")
        page.images = []
        page.openGraphImages = []
        page.jsonLD = [
            #"{"@context": "https://schema.org/", "@type": "Product", "name": "Made-Up Harbor at Dusk", "#
                + #""offers": {"@type": "Offer", "price": "189.00", "priceCurrency": "USD"}}"#
        ]
        #expect(ListingParser.parse(page).photos.isEmpty)
        var setup = try setup(page: .success(page))
        setup.services.extractor = KindExtractor(kind: .wallArt)
        let job = job(setup)
        #expect(try await job.read(extractionModel: "made-up-model").isWallArt)
        let search = await job.findArtPhotos()
        #expect(search.result == .none(reason: ListingJob.noArtPhotoListedReason))
        #expect(ListingJob.noArtPhotoListedReason.hasSuffix(ArtText.dropThePhoto))
        #expect(setup.transport.requests.isEmpty)
        #expect(setup.generator.callCount == 0)
    }

    @Test func noPhotoDownloadedSaysDropOne() async throws {
        let page = try Self.page("wall-art-framed")
        let setup = try setup(page: .success(page))
        for photo in ListingParser.parse(page).photos {
            setup.transport.stub(photo.absoluteString, .failure(.unreachable("made-up failure")))
        }
        let job = job(setup)
        _ = try await job.read(extractionModel: nil)
        let search = await job.findArtPhotos()
        #expect(
            search.result
                == .none(
                    reason:
                        "None of the page's photos could be downloaded. Drop the artwork's photo on the piece sheet."))
    }
}

/// The names of the calls made to the recording stand-ins below.
private final class CallRecorder: Sendable {
    private let log = Mutex<[String]>([])
    func record(_ name: String) { log.withLock { $0.append(name) } }
    var names: [String] { log.withLock { $0 } }
}

/// A catalog that records each call before passing it to `base`.
private struct RecordingCatalog: ProductCatalogStoring {
    let base: LocalProductCatalog
    let calls: CallRecorder
    /// Whether every new entry is refused, as on a full disk.
    var addFails = false

    func entry(matching identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry? {
        calls.record("entry(matching:)")
        return try base.entry(matching: identifiers)
    }
    func entry(fromSamePageAs identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry? {
        calls.record("entry(fromSamePageAs:)")
        return try base.entry(fromSamePageAs: identifiers)
    }
    func entries() throws(CatalogError) -> [CatalogEntry] {
        calls.record("entries()")
        return try base.entries()
    }
    func add(_ draft: CatalogEntryDraft, workingModel: URL, fullModel: URL?, photos: [URL]) throws(CatalogError)
        -> CatalogEntry
    {
        calls.record("add")
        if addFails { throw .writeFailed(path: "catalog", reason: "made-up full disk") }
        return try base.add(draft, workingModel: workingModel, fullModel: fullModel, photos: photos)
    }
    func record(identifiers: [ProductIdentifier], price: PriceSighting?, in id: String) throws(CatalogError)
        -> CatalogEntry
    {
        calls.record("record")
        return try base.record(identifiers: identifiers, price: price, in: id)
    }
    func setFront(turn: Double, outline: [Vec2]?, bounds: OutlineBounds?, of id: String) throws(CatalogError) {
        calls.record("setFront")
        try base.setFront(turn: turn, outline: outline, bounds: bounds, of: id)
    }
    func modelURL(for entry: CatalogEntry) -> URL? {
        calls.record("modelURL")
        return base.modelURL(for: entry)
    }
    func fullModelURL(for entry: CatalogEntry) -> URL? {
        calls.record("fullModelURL")
        return base.fullModelURL(for: entry)
    }
    func photoURLs(for entry: CatalogEntry) -> [URL] {
        calls.record("photoURLs")
        return base.photoURLs(for: entry)
    }
    func addPending(_ pending: PendingGeneration) throws(CatalogError) {
        calls.record("addPending")
        try base.addPending(pending)
    }
    func pending(matching identifiers: [ProductIdentifier], now: Date) throws(CatalogError) -> PendingGeneration? {
        calls.record("pending(matching:)")
        return try base.pending(matching: identifiers, now: now)
    }
    func removePending(taskID: String) throws(CatalogError) {
        calls.record("removePending")
        try base.removePending(taskID: taskID)
    }
    func keepInput(_ file: URL, sha256: String) throws(CatalogError) {
        calls.record("keepInput")
        try base.keepInput(file, sha256: sha256)
    }
    func input(sha256: String) -> URL? {
        calls.record("input")
        return base.input(sha256: sha256)
    }
    func pendingRetextures(of entryID: String, now: Date) throws(CatalogError) -> [PendingGeneration] {
        calls.record("pendingRetextures")
        return try base.pendingRetextures(of: entryID, now: now)
    }
    func pendingGenerations(now: Date) -> [PendingGeneration] {
        calls.record("pendingGenerations")
        return base.pendingGenerations(now: now)
    }
}

/// A preparer that records each call and prepares nothing.
private struct RecordingPreparer: ModelPreparing {
    let calls: CallRecorder

    func prepare(_ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void)
        async throws(ModelPreparationError) -> PreparedPageModel
    {
        calls.record("prepare(links)")
        throw .noUsableModel([])
    }

    func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
        calls.record("prepare(file)")
        throw .noUsableModel([])
    }
}

/// A library that records each search and finds nothing.
private struct RecordingLibrary: LibrarySearching {
    let calls: CallRecorder

    func search(identifiers: [ProductIdentifier], name: String, maker: String?) async -> LibraryOffer? {
        calls.record("search")
        return nil
    }

    func download(_ offer: LibraryOffer, into folder: URL) async throws(TransportError) -> URL {
        calls.record("download")
        throw .unreachable("made-up library")
    }
}

/// Progress fractions gathered from several callbacks.
private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    func append(_ value: Double) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// `base`, its tasks charged `cost` rather than the estimate.
private struct CostlyGenerator: ModelGenerating {
    let base: StandInGenerator
    let cost: Money

    var service: String { base.service }
    func estimate(_ options: GenerationOptions) -> Money { base.estimate(options) }
    func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
        try await base.submit(photo: photo, options: options)
    }
    func wait(
        for task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel {
        let made = try await base.wait(for: task, into: folder, progress: progress)
        return GeneratedModel(
            file: made.file, taskID: made.taskID, cost: cost, frontTurnDegrees: made.frontTurnDegrees)
    }
}
