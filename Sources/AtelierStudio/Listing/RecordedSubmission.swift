import AtelierCore
import Foundation

/// Why a paid submission did not leave a task to wait for (decision 453).
public enum SubmissionFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// The month's cap would be passed; nothing was reserved.
    case capReached(String)
    /// The reservation could not be made; nothing was submitted.
    case spending(String)
    /// The pending record could not be written, so nothing was submitted and the reservation was released.
    case notRecorded(String)
    /// The service refused, or the request was canceled before it was sent; the reservation was released.
    case refused(GenerationError)
    /// The create request's answer was lost: the reservation and the unconfirmed pending record stay.
    case outcomeUnknown(GenerationError, PendingGeneration)

    public var description: String {
        switch self {
        case .capReached(let sentence): sentence
        case .spending(let reason): reason
        case .notRecorded(let reason):
            "Nothing was generated: the pending generation could not be recorded first (\(reason))."
        case .refused(let error): error.description
        case .outcomeUnknown(let error, _): error.description
        }
    }
}

/// A paid generation submitted with its record kept from before the request to after it (decision 453): the price is
/// reserved, a pending record naming the reservation is written, and only then is the task created; its ID then
/// replaces the record. A definite refusal releases the reservation and removes the record; a lost answer keeps both,
/// counted as charged, since the service may have accepted the task. Used by `ListingJob` and `atelier listing
/// generate` alike.
public enum RecordedSubmission {
    /// What the pending record says of the product, besides the task.
    public struct Product: Sendable, Equatable {
        public var identifiers: [ProductIdentifier]
        public var name: String
        public var maker: String?
        public var productURL: String
        /// The hand the photo's words name (decision 543).
        public var photoHand: Handedness?
        /// How the photo sent was prepared, when it was (decision 1334): the photo sent is the prepared image, which
        /// is kept in the catalog before the pending record is written.
        public var input: GenerationInput?

        public init(
            identifiers: [ProductIdentifier], name: String, maker: String?, productURL: String,
            photoHand: Handedness? = nil, input: GenerationInput? = nil
        ) {
            self.identifiers = identifiers
            self.name = name
            self.maker = maker
            self.productURL = productURL
            self.photoHand = photoHand
            self.input = input
        }
    }

    /// What a retexture's pending record says besides the product (decision 568).
    public struct Retexture: Sendable, Equatable {
        public var entryID: String
        public var prompt: String

        public init(entryID: String, prompt: String) {
            self.entryID = entryID
            self.prompt = prompt
        }
    }

    /// What a photo edit's pending record says besides the product (decision 1791).
    public struct Edit: Sendable, Equatable {
        /// The owner's words, cleaned, without the sentence sent after them.
        public var instruction: String
        /// The service's model asked for.
        public var model: String
        /// The SHA-256 of the photo sent, which is kept in the catalog before the pending record is written.
        public var photoSHA256: String
        /// The photo's address on the product's page; `nil` for the owner's own.
        public var photoSourceURL: String?

        public init(instruction: String, model: String, photoSHA256: String, photoSourceURL: String?) {
            self.instruction = instruction
            self.model = model
            self.photoSHA256 = photoSHA256
            self.photoSourceURL = photoSourceURL
        }
    }

    public static func submit(
        photo: URL, options: GenerationOptions, estimate: Money, product: Product, generator: any ModelGenerating,
        spending: any GenerationSpending, catalog: any ProductCatalogStoring, now: Date = Date()
    ) async throws(SubmissionFailure) -> (pending: PendingGeneration, reservation: SpendingReservation) {
        try await submit(
            service: generator.service, imageName: photo.lastPathComponent, estimate: estimate, product: product,
            preparedPhoto: product.input == nil ? nil : photo, spending: spending, catalog: catalog, now: now
        ) { () async throws(GenerationError) -> SubmittedGeneration in
            try await generator.submit(photo: photo, options: options)
        }
    }

    /// The same for any paid task `create` starts, a generation's, a retexture's (decision 568) or a photo edit's
    /// (decision 1791). With `product.input` or `edit`, `preparedPhoto` is the image sent, kept in the catalog under its
    /// digest immediately before the pending record naming it is written, so no removal of another record can slip
    /// between them (decision 1334); when it cannot be kept, nothing is recorded or submitted and the reservation is
    /// released.
    public static func submit(
        service: String, imageName: String, estimate: Money, product: Product, retexture: Retexture? = nil,
        edit: Edit? = nil, preparedPhoto: URL? = nil, spending: any GenerationSpending,
        catalog: any ProductCatalogStoring, now: Date = Date(),
        create: () async throws(GenerationError) -> SubmittedGeneration
    ) async throws(SubmissionFailure) -> (pending: PendingGeneration, reservation: SpendingReservation) {
        let reservation: SpendingReservation
        do {
            reservation = try await spending.reserve(estimate: estimate, service: service)
        } catch {
            if case .capReached(let sentence) = error { throw .capReached(sentence) }
            throw .spending(error.description)
        }
        func marked(_ record: PendingGeneration) -> PendingGeneration {
            var record = record
            record.photoHand = product.photoHand
            record.input = product.input
            if let retexture {
                record.purpose = .retexture
                record.entryID = retexture.entryID
                record.prompt = retexture.prompt
            }
            if let edit {
                record.purpose = .photoEdit
                record.prompt = edit.instruction
                record.editModel = edit.model
                record.photoSHA256 = edit.photoSHA256
                record.photoSourceURL = edit.photoSourceURL
            }
            return record
        }
        let placeholder = marked(
            PendingGeneration.unconfirmed(
                reservation: reservation.id, service: service, identifiers: product.identifiers, name: product.name,
                maker: product.maker, productURL: product.productURL, photoURL: imageName, estimate: estimate, at: now))
        do throws(CatalogError) {
            if let digest = product.input?.preparedSHA256 ?? edit?.photoSHA256 {
                guard let preparedPhoto else {
                    throw CatalogError.invalid("the prepared photo to keep was not given")
                }
                try catalog.keepInput(preparedPhoto, sha256: digest)
            }
            try catalog.addPending(placeholder)
        } catch {
            await spending.release(reservation)
            throw .notRecorded(error.description)
        }
        let submitted: SubmittedGeneration
        do {
            submitted = try await create()
        } catch {
            if case .outcomeUnknown = error { throw .outcomeUnknown(error, placeholder) }
            await spending.release(reservation)
            try? catalog.removePending(taskID: placeholder.taskID)
            throw .refused(error)
        }
        let pending = marked(
            PendingGeneration(
                taskID: submitted.taskID, service: service, identifiers: product.identifiers, name: product.name,
                maker: product.maker, productURL: product.productURL, photoURL: imageName, estimate: estimate,
                ledgerReservationID: reservation.id, submittedAt: submitted.submittedAt))
        // The task's record replaces the placeholder; if it cannot be written, the placeholder stays, so the charge is
        // still recorded, though not the task's ID.
        if (try? catalog.addPending(pending)) != nil {
            try? catalog.removePending(taskID: placeholder.taskID)
        }
        return (pending, reservation)
    }
}
