import AtelierCore
import Foundation

/// The owner's consent to one paid edit of one photo at one price, given before its result exists. Only
/// `ListingJob.confirmEdit(photo:instruction:)` makes one, so nothing is edited without the owner's press of a priced
/// button, and each pays for at most one edit: `ListingJob.edit` refuses one already used (decision 1337).
public struct PhotoEditConsent: Sendable, Equatable {
    /// The photo chosen, never a cut-out of it.
    public let photo: URL
    /// The owner's words, cleaned, without `PhotoInstructionText.editSuffix`.
    public let instruction: String
    public let estimate: Money
    /// This press of the button, so two consents to the same edit are two and one is never paid for twice.
    let id = UUID()

    fileprivate init(photo: URL, instruction: String, estimate: Money) {
        self.photo = photo
        self.instruction = instruction
        self.estimate = estimate
    }
}

extension ListingJob {
    // MARK: Editing a generation's photo (decision 1337)

    /// What one paid edit costs; `nil` when no editor is available.
    public func editEstimate() -> Money? {
        services.editor?.estimate()
    }

    /// The owner's consent to edit photo `index` of the last offer from `instruction`, at the editor's price, for one
    /// edit; `nil` when there is no editor, no such photo or no words.
    public func confirmEdit(photo index: Int, instruction: String) -> PhotoEditConsent? {
        guard let estimate = editEstimate(), let offer = lastOffer, offer.photos.indices.contains(index) else {
            return nil
        }
        let words = PhotoInstructionText.cleaned(instruction)
        guard !words.isEmpty else { return nil }
        return PhotoEditConsent(photo: offer.photos[index], instruction: words, estimate: estimate)
    }

    /// Edits the photo the owner consented to and returns the result as a prepared photo: reserved against the month's
    /// cap, the original sent with the owner's words and `PhotoInstructionText.editSuffix`, waited for, and its cost
    /// settled. Every way out after the reservation accounts for it, as `generate` does (decision 453): a refusal, or a
    /// cancel before the request was sent, releases it; an edit that ended without an image settles at zero, and one
    /// whose image expired at the estimate; a lost answer, a cancel while waiting and any other failed wait leave it
    /// reserved, which the month counts at the estimate. Unlike a generation, an edit leaves no pending record, so it
    /// never stops a later offer and is never fetched again. A consent is used once it reaches the reservation,
    /// whatever comes of it; using it again, even at the same time, reserves and sends nothing and throws `.photoEditRepeated`.
    public func edit(_ consent: PhotoEditConsent) async throws(ListingFailure) -> PreparedPhoto {
        guard let editor = services.editor, let spending = services.spending else {
            throw .photoEdit(.noKey(.missing(.tripo)), submitted: false)
        }
        // Read before any money is reserved, since the record of a paid edit needs it.
        guard digest(of: consent.photo) != nil else {
            throw .photoEdit(.unsuitablePhoto(PhotoPreparationError.unreadable.description), submitted: false)
        }
        // Before the first suspension, so a second call with this consent finds it used however close behind it is.
        guard photoPreparation.usedEditConsents.insert(consent.id).inserted else { throw .photoEditRepeated }
        let reservation: SpendingReservation
        do {
            reservation = try await spending.reserve(estimate: consent.estimate, service: editor.service)
        } catch {
            if case .capReached(let sentence) = error { throw .capReached(sentence) }
            throw .catalog(error.description)
        }
        let task: SubmittedGeneration
        do {
            task = try await editor.submit(
                photo: consent.photo, instruction: "\(consent.instruction) \(PhotoInstructionText.editSuffix)")
        } catch {
            if case .outcomeUnknown = error { throw .photoEdit(error, submitted: true) }
            await spending.release(reservation)
            if error == .canceled { throw .canceled }
            throw .photoEdit(error, submitted: false)
        }
        let folder = workFolder.appending(path: "edited-\(photoPreparation.editedCount)")
        photoPreparation.editedCount += 1
        let edited: EditedPhoto
        do {
            edited = try await editor.waitForEdit(task, into: folder)
        } catch {
            switch error {
            case .ended: await spending.settle(reservation, cost: Money(amount: 0, currency: "USD"))
            case .expired: await spending.settle(reservation, cost: consent.estimate)
            default: break
            }
            throw .photoEdit(error, submitted: true)
        }
        await spending.settle(reservation, cost: edited.cost)
        guard
            let input = generationInput(
                from: consent.photo, prepared: edited.file, method: .edit, instruction: consent.instruction,
                edit: GenerationInput.Edit(
                    service: editor.service, model: editor.model, requestID: edited.taskID, cost: edited.cost))
        else { throw .editedPhotoUnreadable }
        return PreparedPhoto(
            source: consent.photo, file: edited.file, instruction: consent.instruction,
            notes: [PhotoInstructionText.editedLine], input: input)
    }
}
