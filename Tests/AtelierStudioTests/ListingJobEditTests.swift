import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `ListingJob`'s paid edit of a generation's photo and its spending (decision 1337), over `StandInPhotoEditor`,
/// `StandInSpending` and a temporary catalog: no edit, page or generation is real.
@Suite(.serialized)
final class ListingJobEditTests {
    private let folder: URL
    private let catalog: LocalProductCatalog

    init() throws {
        folder = try temporaryDirectory()
        catalog = LocalProductCatalog(url: folder.appending(path: "catalog"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func dollars(_ text: String) -> Money { Money(amount: Decimal(string: text)!, currency: "USD") }

    /// A made-up file that begins as a zip does, which the catalog takes as a USDZ.
    private func fakeModel(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    /// A made-up file that begins as a PNG does; `fill` makes each file's bytes, and so its digest, its own.
    private func photoFile(_ name: String, fill: UInt8) throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: fill, count: 60)).write(to: url)
        return url
    }

    /// An editor whose submit and wait each do what the test says.
    private struct ScriptedEditor: PhotoEditing {
        let service = "tripo"
        let model = "made-up-edit"
        var submitError: GenerationError?
        var waitError: GenerationError?
        var result: EditedPhoto?
        /// Runs in `submit` or in `waitForEdit` until the task is canceled, then throws `.canceled`.
        var runsInSubmit = false
        var runsInWait = false
        /// Called when a request is about to be answered.
        var asked: @Sendable () -> Void = {}
        /// Called when a running step begins.
        var began: @Sendable () -> Void = {}

        func estimate() -> Money { ListingJobEditTests.dollars("0.05") }

        private func runUntilCanceled() async {
            began()
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        }

        func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
            asked()
            if runsInSubmit {
                await runUntilCanceled()
                throw .canceled
            }
            if let submitError { throw submitError }
            return SubmittedGeneration(taskID: "made-up-edit-1", submittedAt: Date())
        }

        func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError) -> EditedPhoto {
            if runsInWait {
                await runUntilCanceled()
                throw .canceled
            }
            if let result { return result }
            throw waitError ?? .timedOut
        }
    }

    /// Every record in the catalog.
    private var records: [PendingGeneration] { catalog.pendingGenerations(now: .distantPast) }

    private struct Offered {
        var job: ListingJob
        var offer: GenerationOffer
        var spending: StandInSpending
    }

    /// A job over the made-up sleeper sofa's page, read and offered a generation, its photos made-up files.
    /// Another `work` folder is another launch over the same catalog.
    private func offered(
        _ editor: (any PhotoEditing)?, spending: StandInSpending = StandInSpending(), work: String = "work"
    ) async throws -> Offered {
        let pageFile = fixtureCatalog.root.appending(path: "listings/pages/visible-text-only.page.json")
        let page = try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: pageFile))
        let transport = StandInTransport()
        for (index, photo) in ListingParser.parse(page).photos.enumerated() {
            transport.stub(
                photo.absoluteString, .file(try photoFile("photo-\(index).png", fill: UInt8(10 + index))))
        }
        let room = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
        var services = ListingServices(
            pageLoader: StandInPageLoader(result: .success(page)), transport: transport, catalog: catalog,
            preparer: StandInPreparer(working: try fakeModel("working.usdz"), full: try fakeModel("full.usdz")),
            generator: StandInGenerator(.done(model: try fakeModel("generated.glb"))), spending: spending,
            photos: StandInPhotoSampler(["jpg": room, "png": room]), extractor: nil)
        services.subjects = StandInSubjectFinder(
            ["": PhotoSubjects([PhotoSubject(number: 1, x: 0.2, y: 0.2, width: 0.6, height: 0.6, share: 0.3)])],
            cutOut: try photoFile("cut-out.png", fill: 99))
        services.editor = editor
        let job = ListingJob(
            url: URL(string: "https://shop.example.com/p/made-up")!, services: services,
            workFolder: folder.appending(path: work))
        _ = try await job.read(extractionModel: nil)
        guard case .offerGeneration(let offer) = await job.findModel().result else {
            throw ListingFailure.catalog("expected an offer")
        }
        return Offered(job: job, offer: offer, spending: spending)
    }

    private func finishing(cost: Money? = nil) throws -> StandInPhotoEditor {
        StandInPhotoEditor(.done(try photoFile("edited.png", fill: 42)), cost: cost)
    }

    /// The failure `edit` gives; an issue when it gives none.
    private func failure(of offered: Offered) async throws -> ListingFailure? {
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        do throws(ListingFailure) {
            _ = try await offered.job.edit(consent)
            Issue.record("expected a failure")
            return nil
        } catch {
            return error
        }
    }

    // MARK: Spending

    @Test func anEditReservesSubmitsAndSettlesItsCost() async throws {
        let editor = try finishing(cost: Self.dollars("0.07"))
        let offered = try await offered(editor)
        #expect(await offered.job.editEstimate() == Self.dollars("0.05"))
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        #expect(consent.estimate == Self.dollars("0.05"))
        #expect(offered.spending.reservations == 0)
        _ = try await offered.job.edit(consent)
        #expect(editor.submissions.count == 1)
        #expect(offered.spending.reservations == 1)
        #expect(offered.spending.settled == [Self.dollars("0.07")])
        #expect(offered.spending.released == 0)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0.07"))
        // Its record stays, marked with its cost, until a generation is made from it (decision 1791).
        let record = try #require(records.first)
        #expect(records.count == 1 && record.taskID == "made-up-edit-1" && record.isPhotoEdit)
        #expect(record.chargedCost == Self.dollars("0.07") && !record.isUnfinishedEdit)
        #expect(record.prompt == "Remove the books." && record.editModel == "made-up-edit")
    }

    @Test func anEditOverTheCapReservesAndSendsNothing() async throws {
        let editor = try finishing()
        let offered = try await offered(editor, spending: StandInSpending(capUSD: 1, spentUSD: 1))
        let failure = try await failure(of: offered)
        guard case .capReached = failure else {
            Issue.record("expected the cap, not \(String(describing: failure))")
            return
        }
        #expect(editor.submissions.isEmpty)
        #expect(offered.spending.reservations == 0)
    }

    @Test func aRefusedEditReleasesItsReservation() async throws {
        let offered = try await offered(StandInPhotoEditor(.refuses))
        let failure = try await failure(of: offered)
        #expect(failure == .photoEdit(.rejected(code: 2010, message: "made-up refusal"), submitted: false))
        #expect(offered.spending.released == 1)
        #expect(offered.spending.settled.isEmpty)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0"))
    }

    /// A busy service started nothing (decision 1341).
    @Test func aBusyServiceReleasesTheEditsReservation() async throws {
        let offered = try await offered(StandInPhotoEditor(.busy))
        #expect(try await failure(of: offered) == .photoEdit(.busy, submitted: false))
        #expect(offered.spending.released == 1 && offered.spending.settled.isEmpty)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0"))
        #expect(
            ListingFailure.photoEdit(.busy, submitted: false).description
                == "Tripo is busy with other work on this account, so nothing was started and nothing was charged. Try "
                + "again in a minute.")
    }

    @Test func aLostEditAnswerStaysReserved() async throws {
        let offered = try await offered(StandInPhotoEditor(.losesItsAnswer))
        let failure = try await failure(of: offered)
        #expect(failure == .photoEdit(.outcomeUnknown("made-up dropped connection"), submitted: true))
        #expect(offered.spending.released == 0)
        #expect(offered.spending.settled.isEmpty)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0.05"))
        #expect(records.map(\.isConfirmed) == [false])
        guard case .offerGeneration(let again) = await offered.job.findModel().result else {
            Issue.record("a lost edit stopped a later offer")
            return
        }
        #expect(again.monthToDate == Self.dollars("0.05"))
    }

    @Test func anEditThatEndsWithoutAnImageSettlesAtZero() async throws {
        let offered = try await offered(StandInPhotoEditor(.endsWithoutAnImage))
        let failure = try await failure(of: offered)
        #expect(failure == .photoEdit(.ended(status: "failed"), submitted: true))
        #expect(offered.spending.settled == [Self.dollars("0")])
        #expect(offered.spending.released == 0)
    }

    @Test func anEditWhoseImageExpiredSettlesAtItsEstimate() async throws {
        let offered = try await offered(ScriptedEditor(waitError: .expired))
        #expect(try await failure(of: offered) == .photoEdit(.expired, submitted: true))
        #expect(offered.spending.settled == [Self.dollars("0.05")])
    }

    /// Once the task exists, a wait that fails any other way leaves the reservation counted at the estimate.
    @Test(arguments: [
        GenerationError.timedOut, .downloadFailed("made-up"), .checkFailed(code: 500, message: "made-up"),
        .noKey(.missing(.tripo)),
    ])
    func aFailedWaitStaysReserved(_ error: GenerationError) async throws {
        let offered = try await offered(ScriptedEditor(waitError: error))
        #expect(try await failure(of: offered) == .photoEdit(error, submitted: true))
        #expect(offered.spending.released == 0)
        #expect(offered.spending.settled.isEmpty)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0.05"))
        #expect(records.map(\.isUnfinishedEdit) == [true])
    }

    /// Canceled before the editor sent its request, an edit costs nothing; canceled while waiting, it stays counted.
    @Test(arguments: [true, false])
    func aCanceledEditIsReleasedOnlyBeforeItIsSubmitted(inSubmit: Bool) async throws {
        let (begun, began) = AsyncStream.makeStream(of: Void.self)
        let editor = ScriptedEditor(runsInSubmit: inSubmit, runsInWait: !inSubmit, began: { began.finish() })
        let offered = try await offered(editor)
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let editing = Task { () -> ListingFailure? in
            do throws(ListingFailure) {
                _ = try await offered.job.edit(consent)
                return nil
            } catch {
                return error
            }
        }
        for await _ in begun {}
        editing.cancel()
        let failure = await editing.value
        #expect(failure == (inSubmit ? .canceled : .photoEdit(.canceled, submitted: true)))
        #expect(offered.spending.released == (inSubmit ? 1 : 0))
        #expect(offered.spending.settled.isEmpty)
        #expect(try await offered.spending.monthToDate() == Self.dollars(inSubmit ? "0" : "0.05"))
    }

    /// A finished edit whose image cannot be read was charged, so its cost is settled all the same.
    @Test func anUnreadableEditedImageIsStillSettled() async throws {
        let missing = EditedPhoto(
            file: folder.appending(path: "missing.png"), taskID: "made-up-edit-1", cost: Self.dollars("0.07"))
        let offered = try await offered(ScriptedEditor(result: missing))
        #expect(try await failure(of: offered) == .editedPhotoUnreadable)
        #expect(offered.spending.released == 0)
        #expect(offered.spending.settled == [Self.dollars("0.07")])
    }

    /// A photo that cannot be read is refused before any money is reserved.
    @Test func anUnreadablePhotoReservesNothing() async throws {
        let editor = try finishing()
        let offered = try await offered(editor)
        try FileManager.default.removeItem(at: offered.offer.photos[0])
        guard case .photoEdit(.unsuitablePhoto, submitted: false) = try await failure(of: offered) else {
            Issue.record("expected an unsuitable photo")
            return
        }
        #expect(offered.spending.reservations == 0)
        #expect(editor.submissions.isEmpty)
    }

    // MARK: Edits paid for earlier (decision 1791)

    /// Leaves an edit of photo `index` submitted and not downloaded, as a quit during the wait does.
    private func leaveAnEdit(_ spending: StandInSpending, photo index: Int = 0, adding own: [URL] = []) async throws {
        let first = try await offered(ScriptedEditor(waitError: .canceled), spending: spending)
        if !own.isEmpty { _ = await first.job.offer(adding: own) }
        let consent = try #require(await first.job.confirmEdit(photo: index, instruction: "Remove the books."))
        await #expect(throws: ListingFailure.photoEdit(.canceled, submitted: true)) {
            _ = try await first.job.edit(consent)
        }
    }

    /// Before the request leaves, the record and the photo are on disk, so an app killed then leaves the charge known.
    @Test func anEditIsRecordedBeforeItIsRequested() async throws {
        let catalog = catalog
        let atRequest = Mutex<[PendingGeneration]>([])
        let kept = Mutex<URL?>(nil)
        let editor = ScriptedEditor(
            submitError: .rejected(code: 2010, message: "made-up"),
            asked: {
                let found = catalog.pendingGenerations(now: .distantPast)
                atRequest.withLock { $0 = found }
                kept.withLock { $0 = found.first?.photoSHA256.flatMap { catalog.input(sha256: $0) } }
            })
        let offered = try await offered(editor)
        _ = try await failure(of: offered)
        let record = try #require(atRequest.withLock { $0 }.first)
        #expect(record.isPhotoEdit && !record.isConfirmed && record.ledgerReservationID != nil)
        #expect(record.photoSourceURL?.hasSuffix("a-1600.jpg") == true)
        #expect(kept.withLock { $0 } != nil)
        // The refusal leaves nothing behind.
        #expect(
            records.isEmpty && kept.withLock { $0 }.map { FileManager.default.fileExists(atPath: $0.path) } == false)
    }

    @Test func anEditThatCannotBeRecordedIsNotSent() async throws {
        let editor = try finishing()
        let offered = try await offered(editor)
        try? FileManager.default.removeItem(at: folder.appending(path: "catalog/pending"))
        try FileManager.default.createDirectory(
            at: folder.appending(path: "catalog"), withIntermediateDirectories: true)
        try Data("made up".utf8).write(to: folder.appending(path: "catalog/pending"))
        guard case .catalog(let reason) = try await failure(of: offered) else {
            Issue.record("expected the record to fail")
            return
        }
        #expect(reason.hasPrefix("Nothing was edited or charged"))
        #expect(editor.submissions.isEmpty && offered.spending.released == 1)
    }

    /// The app quit while Tripo worked: the next offer downloads the edit for nothing, and settles it once however
    /// often it is fetched.
    @Test func anEditLeftByAQuitIsFetchedLaterAndSettledOnce() async throws {
        let spending = StandInSpending()
        try await leaveAnEdit(spending)
        #expect(spending.settled.isEmpty && spending.released == 0)

        let editor = try finishing(cost: Self.dollars("0.04"))
        for launch in 1...2 {
            let later = try await offered(editor, spending: spending, work: "launch-\(launch)")
            let pending = try #require(await later.job.pendingEdits().first)
            #expect(pending.photo == later.offer.photos[0] && pending.record.canRetry)
            let edited = try await later.job.fetchEdit(pending.record)
            let placed = try await later.job.placeEdit(edited, of: pending.record)
            #expect(placed.photo.source == later.offer.photos[0] && placed.offer.photos == later.offer.photos)
            #expect(placed.photo.instruction == "Remove the books.")
            let input = placed.photo.input
            #expect(input.edit?.requestID == "made-up-edit-1" && input.edit?.model == "made-up-edit")
            #expect(input.edit?.cost == Self.dollars("0.04") && input.issues(at: "").isEmpty)
            #expect(input.sourceSHA256 == SHA256Digest.hex(of: try Data(contentsOf: later.offer.photos[0])))
            #expect(input.sourceURL?.hasSuffix("a-1600.jpg") == true)
            #expect(
                try Data(contentsOf: edited.file) == Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 42, count: 60))
        }
        #expect(editor.submissions.isEmpty)
        #expect(spending.reservations == 1 && spending.settled == [Self.dollars("0.04")])
        #expect(records.count == 1)
    }

    /// Tripo named no cost: the price agreed to is settled, not the current editor's.
    @Test func aRecoveredEditWithNoCostSettlesThePriceAgreedTo() async throws {
        let spending = StandInSpending()
        try await leaveAnEdit(spending)
        let result = EditedPhoto(
            file: try photoFile("later.png", fill: 43), taskID: "made-up-edit-1", cost: Self.dollars("0.10"),
            costSource: .estimate)
        let later = try await offered(ScriptedEditor(result: result), spending: spending, work: "later")
        let record = try #require(await later.job.pendingEdits().first?.record)
        #expect(try await later.job.fetchEdit(record).cost == Self.dollars("0.05"))
        #expect(spending.settled == [Self.dollars("0.05")])
    }

    /// Paid for and not downloaded, the same edit is refused before anything is reserved; other words are another edit.
    @Test func theSameEditIsNotPaidForAgainWhileItWaits() async throws {
        let spending = StandInSpending()
        try await leaveAnEdit(spending)
        let editor = try finishing()
        let later = try await offered(editor, spending: spending, work: "later")
        #expect(try await failure(of: later) == .photoEditPending(taskID: "made-up-edit-1"))
        #expect(editor.submissions.isEmpty && spending.reservations == 1)
        let other = try #require(await later.job.confirmEdit(photo: 0, instruction: "Remove the plant."))
        _ = try await later.job.edit(other)
        #expect(editor.submissions.count == 1 && spending.reservations == 2)
    }

    /// Tripo has no picture to give: nothing is charged for a failed task, the estimate for an expired one, and the
    /// record goes, so the edit can be paid for again.
    @Test(arguments: [(GenerationError.ended(status: "failed"), "0"), (.expired, "0.05")])
    func aFailedOrExpiredTaskIsSettledAndForgotten(_ error: GenerationError, cost: String) async throws {
        let spending = StandInSpending()
        try await leaveAnEdit(spending)
        let later = try await offered(ScriptedEditor(waitError: error), spending: spending, work: "later")
        let record = try #require(await later.job.pendingEdits().first?.record)
        await #expect(throws: ListingFailure.photoEdit(error, submitted: true)) {
            _ = try await later.job.fetchEdit(record)
        }
        #expect(spending.settled == [Self.dollars(cost)] && records.isEmpty)
        #expect(await later.job.pendingEdits().isEmpty)
        // A second try of the same record settles nothing more.
        _ = try? await later.job.fetchEdit(record)
        #expect(spending.settled == [Self.dollars(cost)])
    }

    /// A lost answer cannot be fetched; it stays counted, and giving it up settles the estimate once.
    @Test func aLostAnswerIsNeverFetchedAndStaysCounted() async throws {
        let spending = StandInSpending()
        _ = try await failure(of: offered(StandInPhotoEditor(.losesItsAnswer), spending: spending))
        let editor = try finishing()
        let later = try await offered(editor, spending: spending, work: "later")
        let record = try #require(await later.job.pendingEdits().first?.record)
        #expect(!record.canRetry)
        await #expect(throws: ListingFailure.self) { _ = try await later.job.fetchEdit(record) }
        #expect(spending.settled.isEmpty)
        #expect(await later.job.discardPending(record))
        #expect(await later.job.discardPending(record) == false)
        #expect(spending.settled == [Self.dollars("0.05")] && editor.submissions.isEmpty)
        #expect(try await spending.monthToDate() == Self.dollars("0.05"))
    }

    /// The owner's own photo is not in a later offer: it comes back from the copy kept, the choice unchanged.
    @Test func anEditOfTheOwnersPhotoBringsItsPhotoBack() async throws {
        let spending = StandInSpending()
        let mine = try photoFile("mine.png", fill: 77)
        let own = try await offered(nil, spending: spending).offer.photos.count
        try await leaveAnEdit(spending, photo: own, adding: [mine])
        let later = try await offered(try finishing(), spending: spending, work: "later")
        let pending = try #require(await later.job.pendingEdits().first)
        #expect(pending.photo == nil)
        let edited = try await later.job.fetchEdit(pending.record)
        let placed = try await later.job.placeEdit(edited, of: pending.record)
        #expect(placed.offer.photos.count == later.offer.photos.count + 1)
        #expect(placed.offer.preselected == later.offer.preselected)
        #expect(placed.photo.source == placed.offer.photos.last)
        #expect(try Data(contentsOf: placed.photo.source) == Data(contentsOf: mine))
        #expect(placed.photo.input.ownPhoto == true && placed.photo.input.sourceURL == nil)
        #expect(placed.photo.input.issues(at: "").isEmpty)
    }

    // MARK: What is sent

    @Test func theInstructionIsSentWithTheFixedSentence() async throws {
        let editor = try finishing()
        let offered = try await offered(editor)
        let consent = try #require(
            await offered.job.confirmEdit(photo: 0, instruction: "  Remove the\nbooks on the table. "))
        #expect(consent.instruction == "Remove the books on the table.")
        let edited = try await offered.job.edit(consent)
        #expect(
            editor.submissions.map(\.instruction) == [
                "Remove the books on the table. Show only the product on a plain white background. Keep its shape, "
                    + "proportions, colors and materials exactly as they are."
            ])
        #expect(edited.input.instruction == "Remove the books on the table.")

        // The owner's words are cut to the limit, never the fixed sentence.
        let long = try #require(
            await offered.job.confirmEdit(photo: 0, instruction: String(repeating: "a", count: 600)))
        #expect(long.instruction.count == GenerationInput.maximumInstructionLength)
        _ = try await offered.job.edit(long)
        #expect(editor.submissions.last?.instruction.hasSuffix("a " + PhotoInstructionText.editSuffix) == true)
    }

    @Test func theOriginalPhotoIsSentNeverACutOut() async throws {
        let editor = try finishing()
        let offered = try await offered(editor)
        let cutOut = try await offered.job.prepare(
            photo: 0, instruction: "Remove the books.", keeping: [1], modelName: nil)
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        #expect(consent.photo == offered.offer.photos[0])
        _ = try await offered.job.edit(consent)
        #expect(editor.submissions.map(\.photo) == [offered.offer.photos[0]])
        #expect(editor.submissions.first?.photo != cutOut.file)
    }

    // MARK: Consent

    @Test func anEmptyInstructionIsNoConsent() async throws {
        let offered = try await offered(try finishing())
        #expect(await offered.job.confirmEdit(photo: 0, instruction: " \n ") == nil)
        #expect(await offered.job.confirmEdit(photo: 99, instruction: "Remove the books.") == nil)
    }

    /// One consent pays for one edit, whether the first finished or its answer was lost.
    @Test(arguments: [true, false])
    func aConsentUsedAgainReservesAndSendsNothing(firstFinishes: Bool) async throws {
        let editor = firstFinishes ? try finishing() : StandInPhotoEditor(.losesItsAnswer)
        let offered = try await offered(editor)
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        _ = try? await offered.job.edit(consent)
        await #expect(throws: ListingFailure.photoEditRepeated) { _ = try await offered.job.edit(consent) }
        #expect(editor.submissions.count == 1)
        #expect(offered.spending.reservations == 1)
        #expect(try await offered.spending.monthToDate() == Self.dollars("0.05"))
    }

    /// A second use while the first edit is still running is refused at once.
    @Test func aConsentUsedTwiceAtOnceMakesOneEdit() async throws {
        let (begun, began) = AsyncStream.makeStream(of: Void.self)
        let offered = try await offered(ScriptedEditor(runsInWait: true, began: { began.finish() }))
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let first = Task { try await offered.job.edit(consent) }
        for await _ in begun {}
        await #expect(throws: ListingFailure.photoEditRepeated) { _ = try await offered.job.edit(consent) }
        #expect(offered.spending.reservations == 1)
        first.cancel()
        _ = await first.result
        #expect(offered.spending.released == 0)
    }

    @Test func withNoEditorThereIsNoPriceAndNoConsent() async throws {
        let offered = try await offered(nil)
        #expect(await offered.job.editEstimate() == nil)
        #expect(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books.") == nil)
    }

    // MARK: The edited photo

    @Test func theEditedPhotoRecordsItsServiceModelTaskAndCost() async throws {
        let offered = try await offered(try finishing(cost: Self.dollars("0.07")))
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let edited = try await offered.job.edit(consent)
        #expect(edited.source == offered.offer.photos[0])
        #expect(edited.notes == [PhotoInstructionText.editedLine])
        #expect(edited.subjects == nil)
        #expect(edited.kept.isEmpty)
        let input = edited.input
        #expect(input.method == .edit)
        #expect(input.edit?.service == "tripo")
        #expect(input.edit?.model == "made-up-edit")
        #expect(input.edit?.requestID == "made-up-edit-1")
        #expect(input.edit?.cost == Self.dollars("0.07"))
        #expect(input.sourceSHA256 == SHA256Digest.hex(of: try Data(contentsOf: offered.offer.photos[0])))
        #expect(input.preparedSHA256 == SHA256Digest.hex(of: try Data(contentsOf: edited.file)))
        #expect(input.sourceURL?.hasSuffix("a-1600.jpg") == true)
        #expect(input.ownPhoto == nil)
        #expect(input.instructionModel == nil)
        #expect(input.issues(at: "").isEmpty)
    }

    @Test func anEditOfTheOwnersPhotoSaysSo() async throws {
        let offered = try await offered(try finishing())
        let own = try #require(await offered.job.offer(adding: [try photoFile("mine.png", fill: 77)]))
        let index = try #require(own.preselected)
        let consent = try #require(await offered.job.confirmEdit(photo: index, instruction: "Remove the books."))
        let input = try await offered.job.edit(consent).input
        #expect(input.ownPhoto == true)
        #expect(input.sourceURL == nil)
    }

    @Test func editingAgainKeepsTheEarlierImage() async throws {
        let offered = try await offered(try finishing())
        let consent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let again = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let first = try await offered.job.edit(consent)
        let second = try await offered.job.edit(again)
        #expect(first.file != second.file)
        #expect(FileManager.default.fileExists(atPath: first.file.path))
    }

    @Test func generatingFromAnEditCatalogsIt() async throws {
        let offered = try await offered(try finishing())
        let editConsent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let edited = try await offered.job.edit(editConsent)
        let consent = try #require(await offered.job.confirm(photo: 0, prepared: edited))
        #expect(consent.photo == edited.file)
        let entry = try await offered.job.generate(consent)
        var expected = edited.input
        expected.preparedFile = GenerationInput.preparedFileName
        #expect(entry.generationInput == expected)
        let kept = folder.appending(path: "catalog/\(entry.id)/\(GenerationInput.preparedFileName)")
        #expect(try Data(contentsOf: kept) == Data(contentsOf: edited.file))
        // The edit and the generation are two charges.
        #expect(offered.spending.settled == [Self.dollars("0.05"), Self.dollars("0.30")])
        // The entry holds the edited photo, so neither record is left, nor the photos kept for them.
        #expect(records.isEmpty)
        let inputs = folder.appending(path: "catalog/pending/inputs")
        #expect(try FileManager.default.contentsOfDirectory(atPath: inputs.path).isEmpty)
    }

    /// An edit the service charged nothing for is generated from like any other.
    @Test func generatingFromAFreeEditCatalogsIt() async throws {
        let offered = try await offered(try finishing(cost: Self.dollars("0")))
        let editConsent = try #require(await offered.job.confirmEdit(photo: 0, instruction: "Remove the books."))
        let edited = try await offered.job.edit(editConsent)
        let consent = try #require(await offered.job.confirm(photo: 0, prepared: edited))
        let entry = try await offered.job.generate(consent)
        #expect(entry.generationInput?.edit?.cost == Self.dollars("0"))
    }

    // MARK: The words

    @Test func theEditsSentencesSayWhatWasCharged() {
        #expect(
            PhotoInstructionText.editSuffix
                == "Show only the product on a plain white background. Keep its shape, proportions, colors and "
                + "materials exactly as they are.")
        #expect(PhotoInstructionText.editedLine == "Edited by Tripo. Check that the product itself is unchanged.")
        let charged: [GenerationError] = [
            .canceled, .timedOut, .expired, .downloadFailed("made-up"), .checkFailed(code: 500, message: "made-up"),
            .outcomeUnknown("made-up"), .noKey(.missing(.tripo)),
        ]
        for error in charged {
            let words = ListingFailure.photoEdit(error, submitted: true).description
            #expect(words.contains("counted as charged"), "\(words)")
        }
        let free: [ListingFailure] = [
            .photoEdit(.ended(status: "failed"), submitted: true),
            .photoEdit(.rejected(code: 2010, message: "made-up"), submitted: false),
            .photoEdit(.timedOut, submitted: false), .photoEdit(.downloadFailed("made-up"), submitted: false),
        ]
        #expect(ListingFailure.editedPhotoUnreadable.description.contains("counted as charged"))
        #expect(
            ListingFailure.photoEdit(.downloadFailed("made-up reason"), submitted: false).description
                .contains("made-up reason"))
        for failure in free { #expect(failure.description.contains("Nothing was charged"), "\(failure)") }
    }
}
