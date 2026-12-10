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

        public init(
            identifiers: [ProductIdentifier], name: String, maker: String?, productURL: String,
            photoHand: Handedness? = nil
        ) {
            self.identifiers = identifiers
            self.name = name
            self.maker = maker
            self.productURL = productURL
            self.photoHand = photoHand
        }
    }

    public static func submit(
        photo: URL, options: GenerationOptions, estimate: Money, product: Product, generator: any ModelGenerating,
        spending: any GenerationSpending, catalog: any ProductCatalogStoring, now: Date = Date()
    ) async throws(SubmissionFailure) -> (pending: PendingGeneration, reservation: SpendingReservation) {
        let reservation: SpendingReservation
        do {
            reservation = try await spending.reserve(estimate: estimate, service: generator.service)
        } catch {
            if case .capReached(let sentence) = error { throw .capReached(sentence) }
            throw .spending(error.description)
        }
        var placeholder = PendingGeneration.unconfirmed(
            reservation: reservation.id, service: generator.service, identifiers: product.identifiers,
            name: product.name, maker: product.maker, productURL: product.productURL,
            photoURL: photo.lastPathComponent, estimate: estimate, at: now)
        placeholder.photoHand = product.photoHand
        do {
            try catalog.addPending(placeholder)
        } catch {
            await spending.release(reservation)
            throw .notRecorded(error.description)
        }
        let submitted: SubmittedGeneration
        do {
            submitted = try await generator.submit(photo: photo, options: options)
        } catch {
            if case .outcomeUnknown = error { throw .outcomeUnknown(error, placeholder) }
            await spending.release(reservation)
            try? catalog.removePending(taskID: placeholder.taskID)
            throw .refused(error)
        }
        var pending = PendingGeneration(
            taskID: submitted.taskID, service: generator.service, identifiers: product.identifiers,
            name: product.name, maker: product.maker, productURL: product.productURL,
            photoURL: photo.lastPathComponent, estimate: estimate, ledgerReservationID: reservation.id,
            submittedAt: submitted.submittedAt)
        pending.photoHand = product.photoHand
        // The task's record replaces the placeholder; if it cannot be written, the placeholder stays, so the charge is
        // still recorded, though not the task's ID.
        if (try? catalog.addPending(pending)) != nil {
            try? catalog.removePending(taskID: placeholder.taskID)
        }
        return (pending, reservation)
    }
}
