import AtelierCore
import AtelierTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// A piece from the owner's photos, with no page (decision 2102), over stand-ins and a temporary catalog: what stands
/// for the product, and that no photo's model is paid for unasked, twice, or past the cap, or lost once paid for.
@Suite(.serialized)
final class ListingJobPhotosTests {
    private let folder: URL
    private let catalog: LocalProductCatalog

    init() throws {
        folder = try temporaryDirectory()
        catalog = LocalProductCatalog(url: folder.appending(path: "catalog"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func fakeModel(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    /// A made-up file that begins as a PNG does; `fill` makes its bytes, and so its digest, its own.
    private func photo(_ name: String, fill: UInt8) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: fill, count: 60)).write(to: url)
        return url
    }

    private struct Setup {
        var services: ListingServices
        var transport: StandInTransport
        var generator: StandInGenerator
        var spending: StandInSpending
        var datasets: RecordingDatasetLookup
    }

    private func setup(
        _ mode: StandInGenerator.Mode? = nil, spending: StandInSpending = StandInSpending()
    ) throws -> Setup {
        let transport = StandInTransport()
        let datasets = RecordingDatasetLookup()
        let generator = try StandInGenerator(mode ?? .done(model: try fakeModel("generated.glb")))
        let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
        let services = ListingServices(
            pageLoader: StandInPageLoader(result: .failure(.timedOut)), transport: transport, catalog: catalog,
            preparer: StandInPreparer(working: try fakeModel("working.usdz"), full: try fakeModel("full.usdz")),
            generator: generator, spending: spending, photos: StandInPhotoSampler(["png": room]), extractor: nil,
            datasets: datasets)
        return Setup(
            services: services, transport: transport, generator: generator, spending: spending, datasets: datasets)
    }

    private func job(_ setup: Setup) -> ListingJob {
        ListingJob(
            photosNamed: "my-chair", services: setup.services,
            workFolder: folder.appending(path: "work-\(UUID().uuidString)"))
    }

    private func offer(_ job: ListingJob, _ photos: [URL]) async throws -> GenerationOffer {
        guard case .offerGeneration(let offer) = await job.offerPhotos(photos).result else {
            throw ListingFailure.catalog("expected an offer")
        }
        return offer
    }

    private func sha(_ url: URL) throws -> String { SHA256Digest.hex(of: try Data(contentsOf: url)) }

    /// A stand-in cut-out of `offer`'s first photo.
    private func cutOut(of offer: GenerationOffer, fill: UInt8) throws -> PreparedPhoto {
        let file = try photo("cut-\(fill).png", fill: fill)
        return PreparedPhoto(
            source: offer.photos[0], file: file, instruction: "Isolate part \(fill).",
            input: GenerationInput(
                instruction: "Isolate part \(fill).", method: .cutOut, sourceSHA256: try sha(offer.photos[0]),
                preparedSHA256: try sha(file)))
    }

    // MARK: What stands for the product

    @Test func aPhotosIdentityIsItsDigestAndThePreparedImages() throws {
        let whole = ProductIdentifier.photo(sha256: "aa")
        let part = ProductIdentifier.photo(sha256: "aa", prepared: "bb")
        #expect(whole.key == "retailer:photo:aa")
        #expect(whole.photoSHA256 == "aa" && part.photoSHA256 == "aa")
        #expect(!ProductIdentifier.sameProduct([whole], [part]) && !ProductIdentifier.samePage([whole], [part]))
        #expect(ProductIdentifier.sameProduct([whole], [try #require(ProductIdentifier(key: whole.key))]))
        #expect(ProductIdentifier.retailerID(retailer: "ikea", id: "10203040").photoSHA256 == nil)
    }

    @Test func aPhotosModelIsSavedWithNoPageAndNothingIsLookedUp() async throws {
        let setup = try setup()
        let job = job(setup)
        let mine = try photo("mine.png", fill: 1)
        let offer = try await offer(job, [mine])
        #expect(offer.earlierModels == [[]])
        #expect(setup.generator.callCount == 0 && setup.spending.reservations == 0)
        let consent = try #require(await job.confirm(photo: 0))
        let entry = try await job.generate(consent)
        #expect(entry.productURL.isEmpty && entry.schemaVersion == CatalogEntry.photoSchemaVersion)
        #expect(entry.identifiers == [ProductIdentifier.photo(sha256: try sha(mine)).key])
        #expect(setup.transport.requests.isEmpty)
        #expect(setup.datasets.listings.isEmpty)
        #expect(try catalog.entries().map(\.id) == [entry.id])
    }

    @Test func filesThatAreNotPhotosMakeNoOffer() async throws {
        let setup = try setup()
        let notes = folder.appending(path: "notes.txt")
        try Data("made-up".utf8).write(to: notes)
        guard case .none(let reason) = await job(setup).offerPhotos([notes]).result else {
            Issue.record("expected no offer")
            return
        }
        #expect(reason == ListingJob.noOwnPhotoReason)
    }

    // MARK: Paid for only with consent, within the cap

    @Test func theMonthsCapHolds() async throws {
        let setup = try setup(spending: StandInSpending(capUSD: 10, spentUSD: Decimal(string: "9.90")!))
        let job = job(setup)
        _ = try await offer(job, [try photo("mine.png", fill: 1)])
        let consent = try #require(await job.confirm(photo: 0))
        await #expect(
            throws: ListingFailure.capReached(
                "This month's generations come to $9.90 of the $10.00 cap; this one would cost $0.30.")
        ) { _ = try await job.generate(consent) }
        #expect(setup.generator.callCount == 0)
    }

    /// A photo whose bytes can no longer be read could not be known again, so it is not sent.
    @Test func aPhotoThatCannotBeReadIsNotConsentedTo() async throws {
        let setup = try setup()
        let job = job(setup)
        // The offer reads and remembers each photo's digest, so the file goes before the offer looks.
        let offer = try await offer(job, [try photo("mine.png", fill: 1)])
        #expect(offer.photoDigests.count == 1)
        let changed = GenerationInput(
            method: .cutOut, sourceSHA256: try sha(offer.photos[0]),
            preparedSHA256: String(repeating: "a", count: 64))
        let other = PreparedPhoto(source: folder.appending(path: "other.png"), file: offer.photos[0], input: changed)
        #expect(await job.confirm(photo: 0, prepared: other) == nil)
        #expect(await job.confirm(photo: 3) == nil)
    }

    // MARK: Never twice without the owner knowing

    @Test func anotherImportOfThePhotoSaysItsModelIsMade() async throws {
        let setup = try setup()
        let mine = try photo("mine.png", fill: 1)
        let first = job(setup)
        _ = try await offer(first, [mine])
        let entry = try await first.generate(try #require(await first.confirm(photo: 0)))
        // A copy under another name is the same photo.
        let copy = try photo("copy.png", fill: 1)
        let second = job(setup)
        let again = try await offer(second, [copy, try photo("other.png", fill: 2)])
        let index = try #require(again.photos.firstIndex { $0.lastPathComponent.hasSuffix("copy.png") })
        #expect(again.earlierModels[index].map(\.id) == ["made-\(entry.id)"])
        #expect(again.earlierModels[1 - index].isEmpty)
    }

    /// The owner who was told, and pays again, gets a second model beside the first.
    @Test func payingAgainAfterBeingToldMakesASecondModel() async throws {
        let setup = try setup()
        let mine = try photo("mine.png", fill: 1)
        let first = job(setup)
        _ = try await offer(first, [mine])
        let one = try await first.generate(try #require(await first.confirm(photo: 0)))
        let second = job(setup)
        _ = try await offer(second, [mine])
        let two = try await second.generate(try #require(await second.confirm(photo: 0)))
        #expect(one.id != two.id)
        #expect(setup.generator.submitCount == 2 && setup.spending.reservations == 2)
        #expect(Set(try catalog.entries().map(\.id)) == [one.id, two.id])
    }

    /// A model made between this import's offer and its Generate was never shown: nothing is paid for, and the search
    /// that follows finds it.
    @Test func aModelMadeSinceTheOfferIsNotPaidForAgain() async throws {
        let setup = try setup()
        let mine = try photo("mine.png", fill: 1)
        let first = job(setup)
        let second = job(setup)
        _ = try await offer(first, [mine])
        _ = try await offer(second, [mine])
        let entry = try await first.generate(try #require(await first.confirm(photo: 0)))
        let late = try #require(await second.confirm(photo: 0))
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await second.generate(late) }
        #expect(setup.generator.submitCount == 1)
        guard case .inCatalog(let found) = await second.findModel().result else {
            Issue.record("expected the model made meanwhile")
            return
        }
        #expect(found.id == entry.id)
    }

    /// The same with another part of the photo: the offer is made again and says what there is, and only the press
    /// after that pays.
    @Test func aModelOfAnotherPartMadeSinceTheOfferIsShownFirst() async throws {
        let setup = try setup()
        let mine = try photo("mine.png", fill: 1)
        let first = job(setup)
        let second = job(setup)
        let firstOffer = try await offer(first, [mine])
        let secondOffer = try await offer(second, [mine])
        let entry = try await first.generate(
            try #require(await first.confirm(photo: 0, prepared: try cutOut(of: firstOffer, fill: 21))))
        let part = try cutOut(of: secondOffer, fill: 22)
        let late = try #require(await second.confirm(photo: 0, prepared: part))
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await second.generate(late) }
        guard case .offerGeneration(let told) = await second.findModel().result else {
            Issue.record("expected the photos offered again")
            return
        }
        #expect(told.earlierModels.map { $0.map(\.id) } == [["made-\(entry.id)"]])
        _ = try await second.generate(try #require(await second.confirm(photo: 0, prepared: part)))
        #expect(setup.generator.submitCount == 2)
    }

    @Test func twoPiecesFromOnePhotoAreTwoModels() async throws {
        let setup = try setup()
        let mine = try photo("mine.png", fill: 1)
        let job = job(setup)
        let first = try await offer(job, [mine])
        let one = try await job.generate(
            try #require(await job.confirm(photo: 0, prepared: try cutOut(of: first, fill: 21))))
        guard case .offerGeneration(let told) = await job.offerPhotosAgain().result else {
            Issue.record("expected the photos offered again")
            return
        }
        #expect(told.earlierModels.map { $0.map(\.id) } == [["made-\(one.id)"]])
        let two = try await job.generate(
            try #require(await job.confirm(photo: 0, prepared: try cutOut(of: told, fill: 22))))
        #expect(one.id != two.id && Set(one.identifiers).isDisjoint(with: two.identifiers))
        #expect(one.productIdentifiers.first?.photoSHA256 == two.productIdentifiers.first?.photoSHA256)
    }

    // MARK: Nothing paid for is lost

    /// Leaves a generation of `mine` paid for and running, as a quit does.
    private func leavePending(_ mine: URL) async throws {
        let setup = try setup(.running)
        let job = job(setup)
        _ = try await offer(job, [mine])
        let consent = try #require(await job.confirm(photo: 0))
        let running = Task { try await job.generate(consent) }
        try await Wait.until("the generation to run") { setup.generator.waitCount > 0 }
        running.cancel()
        await #expect(throws: ListingFailure.canceledAfterCharge) { _ = try await running.value }
        #expect(catalog.pendingGenerations(now: Date()).count == 1)
        #expect(setup.spending.released == 0)
    }

    @Test func anInterruptedGenerationIsDownloadedForNothing() async throws {
        let mine = try photo("mine.png", fill: 1)
        try await leavePending(mine)
        let setup = try setup()
        let job = job(setup)
        let offer = try await offer(job, [mine])
        guard case .paidFor(let pending)? = offer.earlierModels.first?.first else {
            Issue.record("expected the offer to say the model is paid for")
            return
        }
        #expect(pending.productURL.isEmpty)
        // Generate pressed anyway for the same image: refused, and the search downloads it.
        let consent = try #require(await job.confirm(photo: 0))
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await job.generate(consent) }
        guard case .generatedEarlier(let entry) = await job.findModel().result else {
            Issue.record("expected the earlier generation")
            return
        }
        #expect(setup.generator.submitCount == 0 && setup.spending.reservations == 0)
        #expect(entry.productURL.isEmpty && catalog.pendingGenerations(now: Date()).isEmpty)
    }

    @Test func aLostAnswerIsNotPaidForAgain() async throws {
        let mine = try photo("mine.png", fill: 1)
        let losing = try setup(.losingAnswer)
        let first = job(losing)
        _ = try await offer(first, [mine])
        let consent = try #require(await first.confirm(photo: 0))
        await #expect(throws: ListingFailure.generation(.outcomeUnknown("made-up dropped connection"))) {
            _ = try await first.generate(consent)
        }
        guard
            case .pending(let search) = await first.afterFailedGeneration(
                .generation(.outcomeUnknown("made-up dropped connection"))),
            case .pendingGeneration(let pending, _) = search.result
        else {
            Issue.record("expected the record to be kept")
            return
        }
        #expect(!pending.canRetry)
        let setup = try setup()
        let second = job(setup)
        _ = try await offer(second, [mine])
        let again = try #require(await second.confirm(photo: 0))
        await #expect(throws: ListingFailure.alreadyGenerating) { _ = try await second.generate(again) }
        #expect(setup.generator.submitCount == 0)
    }
}
