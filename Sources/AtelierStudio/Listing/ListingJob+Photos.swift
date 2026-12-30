import AtelierCore
import Foundation

/// A model made from one of the owner's photos before, or paid for and not downloaded yet, which an offer of the photo
/// says before anything is paid (decision 2102).
public enum EarlierPhotoModel: Sendable, Equatable, Identifiable {
    /// In the catalog.
    case made(CatalogEntry)
    /// Paid for, or perhaps: its record waits.
    case paidFor(PendingGeneration)

    public var id: String {
        switch self {
        case .made(let entry): "made-\(entry.id)"
        case .paidFor(let pending): "paid-\(pending.taskID)"
        }
    }
}

/// A piece made from the owner's photos, with no product page (decision 2102): the photos are offered as a page's are,
/// and everything after the owner's consent is a page's path.
extension ListingJob {
    /// Whether the job has no page, only the owner's photos.
    public nonisolated var isFromPhotos: Bool { url == nil }

    /// Why no offer was made: none of the owner's files is a photo that can be used.
    public static let noOwnPhotoReason = "None of these files could be used as a photo. Drop or choose others."

    /// Why no offer was made after a launch: the earlier generation was given up, and its photo went with the old launch.
    public static let photoGoneReason = "The photo it was made from is no longer here. Drop or choose it again."

    /// The owner's `files` offered for a generation; what stopped it, when there is no offer. Nothing is looked up as a
    /// product, asked of a model or spent.
    public func offerPhotos(_ files: [URL]) async -> ModelSearch {
        photoSearch(await offer(droppedPhotos: files))
    }

    /// The photos offered again, as after a model of them is looked at: their earlier models and the month's spend read
    /// now, the photo chosen kept.
    public func offerPhotosAgain() async -> ModelSearch {
        photoSearch(await reoffered())
    }

    private func photoSearch(_ offer: GenerationOffer?) -> ModelSearch {
        if let offer { return ModelSearch(result: .offerGeneration(offer), notes: []) }
        guard services.generator != nil, services.spending != nil else {
            return ModelSearch(result: .none(reason: Self.noGeneratorReason), notes: [])
        }
        // Every photo copied was read, so with one the month's spend is what could not be.
        let reason =
            !ownPhotoFiles.isEmpty
            ? Self.noSpendReason : identifiers.isEmpty ? Self.noOwnPhotoReason : Self.photoGoneReason
        return ModelSearch(result: .none(reason: reason), notes: [])
    }

    /// The models made from the photo whose bytes hash to `sha256` before, newest first, and those paid for and still
    /// waiting: from an import of the photo alone, or of a product's page the owner added it to.
    func earlierModels(ofPhoto sha256: String) -> [EarlierPhotoModel] {
        let waiting = services.catalog.pendingGenerations(now: now()).filter {
            $0.isGeneration
                && ($0.input?.sourceSHA256 == sha256
                    || $0.identifiers.compactMap(ProductIdentifier.init(key:)).contains { $0.photoSHA256 == sha256 })
        }
        return waiting.map(EarlierPhotoModel.paidFor) + savedModels(ofPhoto: sha256).map(EarlierPhotoModel.made)
    }

    /// The catalog's models made from the photo, whose files are there, newest first.
    func savedModels(ofPhoto sha256: String) -> [CatalogEntry] {
        ((try? services.catalog.entries()) ?? []).filter { entry in
            (entry.generationInput?.sourceSHA256 == sha256
                || entry.productIdentifiers.contains { $0.photoSHA256 == sha256 })
                && services.catalog.modelURL(for: entry) != nil
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The last offer with each photo's earlier models read again, as when its sheet opens; `nil` with no offer, or for
    /// a page's job. What it says is what the owner is taken to know when Generate is pressed.
    public func refreshedEarlierModels() -> [[EarlierPhotoModel]]? {
        guard isFromPhotos, var offer = lastOffer else { return nil }
        noteEarlierModels(in: &offer)
        lastOffer = offer
        return offer.earlierModels
    }

    /// Reads each photo's digest and earlier models into `offer`, and takes those it shows as known.
    func noteEarlierModels(in offer: inout GenerationOffer) {
        offer.photoDigests = offer.photos.map { digest(of: $0) }
        offer.earlierModels = offer.photoDigests.map { $0.map(earlierModels(ofPhoto:)) ?? [] }
        photoModelsShown = Set(offer.earlierModels.joined().map(\.id))
    }

    /// Whether a model of the consented photo was made, or paid for, since the offer said what there was: the owner is
    /// shown it before another is paid for.
    func hasUnseenModel(of identity: [ProductIdentifier]) -> Bool {
        let digests = Set(identity.compactMap(\.photoSHA256))
        return digests.contains { digest in
            earlierModels(ofPhoto: digest).contains { !photoModelsShown.contains($0.id) }
        }
    }
}
