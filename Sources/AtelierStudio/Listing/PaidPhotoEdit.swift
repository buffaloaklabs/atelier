import AtelierCore
import Foundation

/// One paid edit of a photo the owner has consented to, with its spending accounted for (decision 1337): used by
/// `ListingJob.edit` and `atelier listing edit-photo` alike.
public enum PaidPhotoEdit {
    /// Reserves `estimate` against the month's cap, sends the photo with the owner's words and
    /// `PhotoInstructionText.editSuffix`, waits, and settles the edit's cost. Every way out after the reservation
    /// accounts for it, as `ListingJob.generate` does (decision 453): a refusal, or a cancel before the request was
    /// sent, releases it; an edit that ended without an image settles at zero, and one whose image expired at the
    /// estimate; a lost answer, a cancel while waiting and any other failed wait leave it reserved, which the month
    /// counts at the estimate. `submitted` is told the task once the service has accepted it.
    public static func run(
        photo: URL, instruction: String, estimate: Money, editor: any PhotoEditing, spending: any GenerationSpending,
        into folder: URL, submitted: @Sendable (SubmittedGeneration) -> Void = { _ in }
    ) async throws(ListingFailure) -> EditedPhoto {
        let reservation: SpendingReservation
        do {
            reservation = try await spending.reserve(estimate: estimate, service: editor.service)
        } catch {
            if case .capReached(let sentence) = error { throw .capReached(sentence) }
            throw .catalog(error.description)
        }
        let task: SubmittedGeneration
        do {
            task = try await editor.submit(
                photo: photo, instruction: "\(instruction) \(PhotoInstructionText.editSuffix)")
        } catch {
            if case .outcomeUnknown = error { throw .photoEdit(error, submitted: true) }
            await spending.release(reservation)
            if error == .canceled { throw .canceled }
            throw .photoEdit(error, submitted: false)
        }
        submitted(task)
        let edited: EditedPhoto
        do {
            edited = try await editor.waitForEdit(task, into: folder)
        } catch {
            switch error {
            case .ended: await spending.settle(reservation, cost: Money(amount: 0, currency: "USD"))
            case .expired: await spending.settle(reservation, cost: estimate)
            default: break
            }
            throw .photoEdit(error, submitted: true)
        }
        await spending.settle(reservation, cost: edited.cost)
        return edited
    }
}
