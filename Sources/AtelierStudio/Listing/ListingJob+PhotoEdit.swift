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

    /// The month's spend read again, as after an edit, and kept with the last offer; `nil` when it cannot be read.
    public func refreshedMonthToDate() async -> Money? {
        guard let spending = services.spending, let spent = try? await spending.monthToDate() else { return nil }
        lastOffer?.monthToDate = spent
        return spent
    }

    /// The month's spend and its cap read again, as after a refusal at the cap, and kept with the last offer; `nil` when
    /// either cannot be read (decision 1820).
    public func refreshedMonth() async -> (spent: Money, cap: Money)? {
        guard let spending = services.spending, let cap = try? await spending.cap(),
            let spent = await refreshedMonthToDate()
        else { return nil }
        lastOffer?.cap = cap
        return (spent, cap)
    }

    /// Edits the photo the owner consented to and returns the result as a prepared photo: `PaidPhotoEdit` reserves the
    /// price, records the edit, sends the original with the owner's words, waits and accounts for every way out. Its
    /// record never stops a later offer; an edit not downloaded is fetched by `recoverEdit` (decision 1791). A consent
    /// is used once it reaches the reservation, whatever comes of it; using it again, even at the same time, reserves
    /// and sends nothing and throws `.photoEditRepeated`.
    public func edit(_ consent: PhotoEditConsent) async throws(ListingFailure) -> PreparedPhoto {
        guard let editor = services.editor, let spending = services.spending else {
            throw .photoEdit(.noKey(.missing(.tripo)), submitted: false)
        }
        // Read before any money is reserved, since the record of a paid edit needs it.
        guard let digest = digest(of: consent.photo) else {
            throw .photoEdit(.unsuitablePhoto(PhotoPreparationError.unreadable.description), submitted: false)
        }
        // Before the first suspension, so a second call with this consent finds it used however close behind it is.
        guard photoPreparation.usedEditConsents.insert(consent.id).inserted else { throw .photoEditRepeated }
        let address = downloadedSources[consent.photo]?.absoluteString
        let edited = try await PaidPhotoEdit.run(
            PaidPhotoEdit.Request(
                photo: consent.photo, sha256: digest, sourceURL: address, instruction: consent.instruction,
                product: RecordedSubmission.Product(
                    // The owner's photo alone is known by its digest, which the record keeps (decision 2102).
                    identifiers: isFromPhotos ? [] : identifiers, name: productName, maker: review?.listing.maker,
                    productURL: review?.listing.productURL ?? url?.absoluteString ?? "")),
            estimate: consent.estimate, editor: editor, spending: spending, catalog: services.catalog,
            into: nextEditFolder(), now: now())
        return try preparedPhoto(
            edited, source: consent.photo, sourceSHA256: digest, address: address, instruction: consent.instruction,
            service: editor.service, model: editor.model)
    }

    /// A folder of its own for each edit, so two at once never share one.
    private func nextEditFolder() -> URL {
        defer { photoPreparation.editedCount += 1 }
        return workFolder.appending(path: "edited-\(photoPreparation.editedCount)")
    }

    private func preparedPhoto(
        _ edited: EditedPhoto, source: URL, sourceSHA256: String, address: String?, instruction: String,
        service: String, model: String
    ) throws(ListingFailure) -> PreparedPhoto {
        guard
            let input = generationInput(
                sourceSHA256: sourceSHA256, address: address, prepared: edited.file, method: .edit,
                instruction: instruction,
                edit: GenerationInput.Edit(
                    service: service, model: model, requestID: edited.taskID, cost: edited.cost))
        else { throw .editedPhotoUnreadable }
        return PreparedPhoto(
            source: source, file: edited.file, instruction: instruction, notes: [PhotoInstructionText.editedLine],
            input: input)
    }

    // MARK: Edits paid for earlier (decision 1791)

    /// The edits on record for this product or for one of the last offer's photos, oldest first: those a quit, a
    /// dropped connection or a canceled import left, and those done and not generated from yet. An edit whose answer
    /// was lost is among them, though it cannot be fetched (`PendingGeneration.canRetry`). None with no editor or offer.
    public func pendingEdits() -> [PendingPhotoEdit] {
        guard let editor = services.editor, services.spending != nil, let offer = lastOffer else { return [] }
        let records = services.catalog.pendingGenerations(now: now()).filter {
            $0.isPhotoEdit && $0.service == editor.service
        }
        let identifiers = identifiers
        return records.compactMap { record in
            let theirs = record.identifiers.compactMap(ProductIdentifier.init(key:))
            let photo = photo(of: record, in: offer)
            guard
                photo != nil || ProductIdentifier.sameProduct(identifiers, theirs)
                    || ProductIdentifier.samePage(identifiers, theirs)
            else { return nil }
            return PendingPhotoEdit(record: record, photo: photo)
        }.sorted { $0.record.submittedAt < $1.record.submittedAt }
    }

    /// The offer's photo `record`'s edit was made from: the same bytes, else the same address on the page.
    private func photo(of record: PendingGeneration, in offer: GenerationOffer) -> URL? {
        if let same = offer.photos.first(where: { digest(of: $0) == record.photoSHA256 }) { return same }
        guard let address = record.photoSourceURL else { return nil }
        return offer.photos.first { downloadedSources[$0]?.absoluteString == address }
    }

    /// Downloads the picture of an edit paid for earlier; the task on record is waited for and none is ever started.
    /// Its cost is settled once, however often it is fetched. `placeEdit(_:of:)` then puts it in the offer.
    public func fetchEdit(_ record: PendingGeneration) async throws(ListingFailure) -> EditedPhoto {
        guard let editor = services.editor, let spending = services.spending else {
            throw .photoEdit(.noKey(.missing(.tripo)), submitted: true)
        }
        guard record.isPhotoEdit, record.canRetry else { throw .modelUnusable(Self.unfinishableReason(record)) }
        return try await PaidPhotoEdit.fetch(
            record, editor: editor, spending: spending, catalog: services.catalog, into: nextEditFolder())
    }

    /// A fetched edit as a prepared photo of the offer's photo it was made from. An original the offer lacks, such as
    /// the owner's own from an earlier import, is added after the offer's photos as theirs, from the copy kept with the
    /// record, and the photo preselected stays so. The offer returned is the latest.
    public func placeEdit(_ edited: EditedPhoto, of record: PendingGeneration) async throws(ListingFailure)
        -> (photo: PreparedPhoto, offer: GenerationOffer)
    {
        guard let sent = record.photoSHA256, let instruction = record.prompt, let offer = lastOffer else {
            throw .editedPhotoUnreadable
        }
        var source = photo(of: record, in: offer)
        if source == nil {
            // With no copy left, the picture itself stands in for the photo it was made from.
            let original = services.catalog.input(sha256: sent) ?? edited.file
            source = await self.offer(adding: [original], selectsFirst: false)?.photos.last
        }
        guard let source, let latest = lastOffer else { throw .editedPhotoUnreadable }
        let photo = try preparedPhoto(
            edited, source: source, sourceSHA256: sent, address: record.photoSourceURL, instruction: instruction,
            service: record.service, model: record.editModel ?? "unknown")
        return (photo, latest)
    }
}

/// An edit on record, and the offer's photo it was made from, when the offer has it (decision 1791).
public struct PendingPhotoEdit: Sendable, Equatable {
    public var record: PendingGeneration
    public var photo: URL?

    public init(record: PendingGeneration, photo: URL?) {
        self.record = record
        self.photo = photo
    }
}
