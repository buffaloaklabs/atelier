import AtelierCore
import AtelierTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `RetextureJob` over stand-ins (decision 568): no service is reached, and every path keeps the ledger and the pending
/// record as a generation does.
@Suite(.serialized)
final class RetextureJobTests {
    private let folder: URL
    private let catalog: LocalProductCatalog

    init() throws {
        folder = try temporaryDirectory()
        catalog = LocalProductCatalog(url: folder.appending(path: "catalog"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A made-up file that begins as a zip does, which the catalog takes as a USDZ.
    private func fakeModel(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private static let finishes = [
        AppliedFinish(
            part: .upholstery, optionValue: "Fennel Snow", color: LabColor(l: 90, a: 0, b: 3),
            source: .swatch(url: "https://img.example.com/swatch.jpg")),
        AppliedFinish(
            part: .legs, optionValue: "Walnut", color: LabColor(l: 40, a: 10, b: 20), source: .builtIn(name: "walnut")),
    ]

    private func entry() throws -> CatalogEntry {
        try catalog.add(
            CatalogEntryDraft(
                identifiers: [.canonicalURL("https://www.example.com/products/made-up-sofa")!], name: "Made-Up Sofa",
                productURL: "https://www.example.com/products/made-up-sofa",
                provenance: .pageModel(url: "https://www.example.com/models/made-up-sofa.glb"), frontTurnDegrees: 90),
            workingModel: try fakeModel("original.usdz"), fullModel: nil, photos: [])
    }

    private func job(
        _ entry: CatalogEntry, _ mode: StandInRetexturer.Mode, spending: StandInSpending,
        preparer: (any ModelPreparing)? = nil
    ) throws -> (RetextureJob, StandInRetexturer) {
        let retexturer = StandInRetexturer(mode)
        let services = ListingServices(
            pageLoader: StandInPageLoader(result: .failure(.notAWebAddress)), transport: StandInTransport(),
            catalog: catalog,
            preparer: try preparer
                ?? StandInPreparer(working: try fakeModel("working.usdz"), full: try fakeModel("full.usdz")),
            generator: nil, spending: spending, photos: StandInPhotoSampler([:]), extractor: nil,
            retexturer: retexturer)
        let prompt = RetexturePrompt.make(
            finishes: Self.finishes, kind: .sofa, imageFile: try fakeModel("swatch.jpg"))
        let job = RetextureJob(
            entry: entry, prompt: prompt, services: services,
            workFolder: folder.appending(path: "work-\(UUID().uuidString)"))
        return (job, retexturer)
    }

    /// A kind with no name of its own is "a piece of furniture", never "an other".
    @Test func anOtherKindIsAPieceOfFurniture() {
        #expect(RetexturePrompt.noun(.other) == "piece of furniture")
        #expect(RetexturePrompt.noun(.tvStand) == "tv stand")
    }

    /// A photo stays a view while only its address is known, so a retry sends it as it was sent (decision 603).
    @Test func theImagesRoleIsKeptBeforeItsDownload() {
        let prompt = RetexturePrompt(text: "A sofa.", imageRole: .view, imageSource: "https://img.example.com/p.jpg")
        #expect(prompt.imageRole == .view)
        #expect(RetexturePrompt(text: "A sofa.", imageRole: .view).imageRole == nil)
        let record = RetextureRecord(
            service: "tripo", requestID: "t", cost: Money(amount: 1, currency: "USD"), at: Date(), prompt: "A sofa.",
            imageRole: .view)
        #expect(record.imageRole == nil)
    }

    @Test func thePromptNamesTheFabricAndTheLegs() {
        let prompt = RetexturePrompt.make(finishes: Self.finishes, kind: .sofa, imageFile: URL(filePath: "/tmp/s.jpg"))
        #expect(prompt.text == "A sofa upholstered in Fennel Snow fabric, with walnut legs.")
        #expect(prompt.imageRole == .style && prompt.imageSource == "https://img.example.com/swatch.jpg")
        let legs = RetexturePrompt.make(finishes: [Self.finishes[1]], kind: .tableLamp)
        #expect(legs.text == "A table lamp with walnut legs." && legs.image == nil && legs.imageRole == nil)
    }

    /// Paid: the price reserved, the cost settled, the original model sent, the result prepared, the record kept
    /// until the owner chooses.
    @Test func aRetextureIsPaidForAndPrepared() async throws {
        let spending = StandInSpending(capUSD: 10, spentUSD: 2)
        let entry = try entry()
        let (job, retexturer) = try job(entry, .done(model: try fakeModel("tripo.glb")), spending: spending)
        let offer = try await job.offer()
        #expect(offer.estimate == Money(amount: Decimal(string: "0.10")!, currency: "USD"))
        #expect(offer.monthToDate.amount == 2 && offer.earlier == nil)
        let model = try await job.run(offer)
        #expect(spending.reservations == 1 && spending.settled.map(\.amount) == [Decimal(string: "0.10")!])
        #expect(retexturer.requests.first?.model == catalog.modelURL(for: entry))
        #expect(model.working.lastPathComponent == "working.usdz" && model.full != nil)
        #expect(model.frontTurnDegrees == 90)
        #expect(model.record.prompt == "A sofa upholstered in Fennel Snow fabric, with walnut legs.")
        #expect(model.record.imageURL == "https://img.example.com/swatch.jpg" && model.record.imageRole == .style)
        // The record stays until the owner chooses (decision 1610).
        let record = try #require(try catalog.pendingRetextures(of: entry.id, now: Date()).first)
        #expect(record.canRetry && record.chargedCost == model.record.cost && model.pending == record)
        catalog.forgetPending(record)
        #expect(try catalog.pendingRetextures(of: entry.id, now: Date()).isEmpty)
        // The catalog's original is untouched.
        #expect(try catalog.entries().map(\.modelFile) == [entry.modelFile])
    }

    @Test func aRefusalReleasesTheReservation() async throws {
        let spending = StandInSpending()
        let (job, _) = try job(try entry(), .rejecting, spending: spending)
        await #expect(throws: ListingFailure.self) { try await job.run(try await job.offer()) }
        #expect(spending.released == 1 && spending.settled.isEmpty)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// A busy service started nothing: the price is given back and no record is left (decision 1341).
    @Test func aBusyServiceReleasesTheReservation() async throws {
        let spending = StandInSpending()
        let (job, _) = try job(try entry(), .busy, spending: spending)
        await #expect(throws: ListingFailure.generation(.busy)) { try await job.run(try await job.offer()) }
        #expect(spending.released == 1 && spending.settled.isEmpty)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// A model the service cannot be sent is refused before any money is reserved (decision 605).
    @Test func aModelTooLargeReservesNothing() async throws {
        let spending = StandInSpending()
        let (job, retexturer) = try job(try entry(), .tooLarge, spending: spending)
        await #expect(throws: ListingFailure.self) { _ = try await job.run(try await job.offer()) }
        #expect(spending.reservations == 0 && retexturer.submitCount == 0)
        #expect(catalog.pendingGenerations(now: Date()).isEmpty)
    }

    /// A lost answer keeps the reservation and an unconfirmed record, counted as charged (decision 453).
    @Test func aLostAnswerIsCountedAsCharged() async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let (job, _) = try job(entry, .losingAnswer, spending: spending)
        await #expect(throws: ListingFailure.self) { try await job.run(try await job.offer()) }
        #expect(spending.released == 0 && spending.reservations == 1)
        let records = try catalog.pendingRetextures(of: entry.id, now: Date())
        #expect(records.count == 1 && records.first?.isConfirmed == false)
    }

    /// After a lost answer the next offer shows the earlier retexture with why it cannot be downloaded, and refuses to
    /// pay again until it is discarded, which settles it as charged; then a new one is offered (decision 600).
    @Test func aLostAnswerIsShownAndDiscardedBeforePayingAgain() async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let (first, _) = try job(entry, .losingAnswer, spending: spending)
        await #expect(throws: ListingFailure.self) { try await first.run(try await first.offer()) }

        let (second, retexturer) = try job(entry, .done(model: try fakeModel("tripo.glb")), spending: spending)
        let offer = try await second.offer()
        let earlier = try #require(offer.earlier)
        #expect(!earlier.canRetry)
        #expect(RetextureJob.unfinishableReason(earlier).contains("was lost"))
        #expect(RetextureJob.unfinishableReason(earlier).contains("counted as charged"))
        await #expect(throws: ListingFailure.self) { _ = try await second.run(offer) }
        #expect(retexturer.submitCount == 0 && spending.reservations == 1)

        await second.discard(earlier)
        #expect(spending.settled.map(\.amount) == [Decimal(string: "0.10")!])
        #expect(try catalog.pendingRetextures(of: entry.id, now: Date()).isEmpty)
        let again = try await second.offer()
        #expect(again.earlier == nil)
        _ = try await second.run(again)
        #expect(retexturer.submitCount == 1 && spending.reservations == 2)
    }

    /// An interrupted retexture is downloaded later without paying again, and no import of the product takes it for
    /// its model.
    @Test func anInterruptedRetextureIsResumedWithoutPaying() async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let (first, _) = try job(entry, .timingOut, spending: spending)
        await #expect(throws: ListingFailure.self) { try await first.run(try await first.offer()) }
        let records = try catalog.pendingRetextures(of: entry.id, now: Date())
        #expect(records.count == 1 && records.first?.isConfirmed == true)
        #expect(
            try catalog.pending(matching: entry.identifiers.compactMap(ProductIdentifier.init(key:)), now: Date())
                == nil)

        let (second, retexturer) = try job(entry, .done(model: try fakeModel("tripo.glb")), spending: spending)
        let offer = try await second.offer()
        #expect(offer.earlier?.taskID == records.first?.taskID)
        _ = try await second.run(offer)
        #expect(retexturer.submitCount == 0 && spending.reservations == 1 && spending.settled.count == 1)
        #expect(try catalog.pendingRetextures(of: entry.id, now: Date()).map(\.taskID) == records.map(\.taskID))
    }

    /// Prepared, a retexture is only in the work folder: until the owner chooses, the next try downloads it again
    /// without paying or settling again (decision 1610).
    @Test func aRetextureNotYetChosenIsDownloadedAgainWithoutPaying() async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let (first, _) = try job(entry, .done(model: try fakeModel("tripo.glb")), spending: spending)
        let made = try await first.run(try await first.offer())
        #expect(spending.settled.count == 1)

        // As after a relaunch: another job over the same catalog.
        let (second, retexturer) = try job(entry, .done(model: try fakeModel("tripo.glb")), spending: spending)
        let offer = try await second.offer()
        #expect(offer.earlier?.canRetry == true)
        let again = try await second.run(offer)
        #expect(retexturer.submitCount == 0 && retexturer.waitCount == 1 && spending.reservations == 1)
        #expect(spending.settled.count == 1)
        #expect(again.record.requestID == made.record.requestID && again.record.cost == made.record.cost)
    }

    /// Canceled while the model is prepared, the paid retexture is downloaded by the next try, whether the preparation
    /// then succeeds or fails for the files a cancel took away (decision 1610).
    @Test(arguments: [true, false])
    func aCancelDuringPreparationKeepsTheRetexture(prepares: Bool) async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let preparer = HeldPreparer(
            base: StandInPreparer(working: try fakeModel("working.usdz"), full: nil), succeeds: prepares)
        let (job, _) = try job(
            entry, .done(model: try fakeModel("tripo.glb")), spending: spending, preparer: preparer)
        let offer = try await job.offer()
        let running = Task { try await job.run(offer) }
        try await Wait.until("the model's preparation to start") { preparer.hasStarted }
        running.cancel()
        preparer.release()
        await #expect(throws: ListingFailure.canceledAfterCharge) { _ = try await running.value }
        let record = try #require(try catalog.pendingRetextures(of: entry.id, now: Date()).first)
        #expect(record.canRetry && spending.settled.count == 1 && spending.released == 0)
    }

    /// A record already gone was settled when it went: discarding it counts nothing (decisions 640 and 1613).
    @Test func aRetextureThatIsGoneIsNotSettledByADiscard() async throws {
        let spending = StandInSpending()
        let entry = try entry()
        let (job, _) = try job(entry, .timingOut, spending: spending)
        await #expect(throws: ListingFailure.self) { try await job.run(try await job.offer()) }
        let earlier = try #require(try await job.offer().earlier)
        _ = await job.discard(earlier)
        _ = await job.discard(earlier)
        #expect(spending.settled.count == 1)
    }

    @Test func theCapIsKept() async throws {
        let spending = StandInSpending(capUSD: 1, spentUSD: Decimal(string: "0.95")!)
        let (job, retexturer) = try job(try entry(), .done(model: try fakeModel("tripo.glb")), spending: spending)
        await #expect(throws: ListingFailure.self) { try await job.run(try await job.offer()) }
        #expect(retexturer.submitCount == 0)
    }
}

/// A preparer held until it is released, whatever happens to the task meanwhile, as the live one does not look for a
/// cancel; then it prepares, or fails as when its files are gone.
final class HeldPreparer: ModelPreparing {
    private let base: any ModelPreparing
    private let succeeds: Bool
    private let state = Mutex((started: false, released: false))

    init(base: any ModelPreparing, succeeds: Bool) {
        self.base = base
        self.succeeds = succeeds
    }

    var hasStarted: Bool { state.withLock { $0.started } }
    func release() { state.withLock { $0.released = true } }

    func prepare(_ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void)
        async throws(ModelPreparationError) -> PreparedPageModel
    {
        try await base.prepare(links, workFolder: workFolder, progress: progress)
    }

    func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
        state.withLock { $0.started = true }
        while !state.withLock({ $0.released }) {
            await Task.detached { try? await Task.sleep(for: .milliseconds(5)) }.value
        }
        guard succeeds else { throw .noUsableModel(["The made-up files are gone."]) }
        return try await base.prepare(file: file, workFolder: workFolder)
    }
}
