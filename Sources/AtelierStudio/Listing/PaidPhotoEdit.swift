import AtelierCore
import Foundation

/// One paid edit of a photo the owner has consented to, with its spending accounted for (decision 1337) and its record
/// kept (decision 1791): used by `ListingJob` and `atelier listing edit-photo` alike. `run` alone starts a task;
/// `fetch` only downloads one already paid for.
public enum PaidPhotoEdit {
    /// The photo to edit, and what its record says of it.
    public struct Request: Sendable, Equatable {
        public var photo: URL
        /// The photo's SHA-256.
        public var sha256: String
        /// The photo's address on the product's page; `nil` for the owner's own.
        public var sourceURL: String?
        /// The owner's words, cleaned.
        public var instruction: String
        public var product: RecordedSubmission.Product

        public init(
            photo: URL, sha256: String, sourceURL: String? = nil, instruction: String,
            product: RecordedSubmission.Product
        ) {
            self.photo = photo
            self.sha256 = sha256
            self.sourceURL = sourceURL
            self.instruction = instruction
            self.product = product
        }
    }

    /// Reserves `estimate` against the month's cap, records the edit as pending, sends the photo with the owner's words
    /// and `PhotoInstructionText.editSuffix`, then waits and settles as `fetch` does. Every way out after the
    /// reservation accounts for it, as `ListingJob.generate` does (decision 453): a refusal, or a cancel before the
    /// request was sent, releases it and removes the record; a lost answer keeps both, which the month counts at the
    /// estimate. An edit of the same photo from the same words that is paid for and not downloaded yet is refused
    /// before anything is reserved, whichever model either asks for. `submitted` is told the task once the service has
    /// accepted it.
    public static func run(
        _ request: Request, estimate: Money, editor: any PhotoEditing, spending: any GenerationSpending,
        catalog: any ProductCatalogStoring, into folder: URL, now: Date = Date(),
        submitted: @Sendable (PendingGeneration) -> Void = { _ in }
    ) async throws(ListingFailure) -> EditedPhoto {
        let unfinished = catalog.pendingGenerations(now: now).first {
            $0.isUnfinishedEdit && $0.photoSHA256 == request.sha256 && $0.prompt == request.instruction
        }
        if let unfinished { throw .photoEditPending(taskID: unfinished.taskID) }
        let pending: PendingGeneration
        do {
            pending = try await RecordedSubmission.submit(
                service: editor.service, imageName: request.photo.lastPathComponent, estimate: estimate,
                product: request.product,
                edit: RecordedSubmission.Edit(
                    instruction: request.instruction, model: editor.model, photoSHA256: request.sha256,
                    photoSourceURL: request.sourceURL),
                preparedPhoto: request.photo, spending: spending, catalog: catalog, now: now
            ) { () async throws(GenerationError) -> SubmittedGeneration in
                try await editor.submit(
                    photo: request.photo, instruction: "\(request.instruction) \(PhotoInstructionText.editSuffix)")
            }.pending
        } catch {
            switch error {
            case .capReached(let sentence): throw .capReached(sentence)
            case .spending(let reason): throw .catalog(reason)
            case .notRecorded(let reason): throw .catalog(PhotoInstructionText.editNotRecordedLine(reason))
            case .refused(.canceled): throw .canceled
            case .refused(let refusal): throw .photoEdit(refusal, submitted: false)
            case .outcomeUnknown(let unknown, _): throw .photoEdit(unknown, submitted: true)
            }
        }
        submitted(pending)
        return try await fetch(pending, editor: editor, spending: spending, catalog: catalog, into: folder)
    }

    /// Waits for the submitted edit `pending`, writes its picture into `folder` and settles its cost by the record's
    /// reservation, once: a record whose cost is settled, or that is gone, settles nothing. Never starts a task. An
    /// edit that ended without an image settles at zero, and one whose image expired at the estimate, and both records
    /// go; any other failure keeps the record and the reservation, so a later try costs nothing. The record of a
    /// finished edit stays, marked with its cost, until its picture is in the caller's hands for good: a generation
    /// from it is cataloged, the file is where the owner asked, or it is given up (as decision 1610 keeps a
    /// retexture's).
    public static func fetch(
        _ pending: PendingGeneration, editor: any PhotoEditing, spending: any GenerationSpending,
        catalog: any ProductCatalogStoring, into folder: URL
    ) async throws(ListingFailure) -> EditedPhoto {
        var edited: EditedPhoto
        do {
            edited = try await editor.waitForEdit(
                SubmittedGeneration(taskID: pending.taskID, submittedAt: pending.submittedAt), into: folder)
        } catch {
            switch error {
            case .ended:
                await settle(pending, cost: Money(amount: 0, currency: "USD"), spending: spending, catalog: catalog)
                catalog.forgetPending(pending)
            case .expired:
                await settle(pending, cost: pending.estimate, spending: spending, catalog: catalog)
                catalog.forgetPending(pending)
            default: break
            }
            throw .photoEdit(error, submitted: true)
        }
        // The price the owner agreed to, which another model's editor would not know.
        if edited.costSource == .estimate { edited.cost = pending.estimate }
        if let charged = catalog.storedPending(taskID: pending.taskID)?.chargedCost {
            edited.cost = charged
        } else {
            await settle(pending, cost: edited.cost, spending: spending, catalog: catalog)
        }
        return edited
    }

    /// Settles the reservation of `pending` and marks its record, unless the record is settled already or gone.
    private static func settle(
        _ pending: PendingGeneration, cost: Money, spending: any GenerationSpending,
        catalog: any ProductCatalogStoring
    ) async {
        guard let id = pending.ledgerReservationID else { return }
        // The one written before the request stands in for a task's record that could not be written.
        let placeholder = "unconfirmed-\(id.uuidString.lowercased())"
        guard
            var record = catalog.storedPending(taskID: pending.taskID)
                ?? (catalog.storedPending(taskID: placeholder) == nil ? nil : pending), !record.isCostSettled
        else { return }
        await spending.settle(
            SpendingReservation(id: id, service: record.service, estimate: record.estimate), cost: cost)
        record.chargedCost = cost
        if (try? catalog.addPending(record)) != nil { try? catalog.removePending(taskID: placeholder) }
    }
}
