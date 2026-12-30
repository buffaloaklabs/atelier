import AtelierCore
import Foundation

/// Why a product or its model cannot be used, in the words after "Plain box: " or a whole sentence.
public struct ProductLookRefusal: Error, Sendable, Equatable {
    public var reason: String

    public init(reason: String) { self.reason = reason }
}

/// A catalog entry's model written at a product's size.
public struct PlacedProductModel: Sendable, Equatable {
    public var file: URL
    public var turn: Double

    public init(file: URL, turn: Double) {
        self.file = file
        self.turn = turn
    }
}

/// Writes a model at a size, the seam to the code that opens models, which the studio's logic may not import.
public protocol ProductModelPlacing: Sendable {
    /// `source` turned by `turn` (squared up to its walls with `nil`) plus the first of `steps` at which it can be
    /// `size` without being stretched out of shape, written into `folder` under a name of its own that holds `name`.
    func place(
        _ source: URL, turn: Double?, trying steps: [Double], size: ItemSize, name: String, in folder: URL
    ) async -> Result<PlacedProductModel, ProductLookRefusal>
}

/// Looks for how a product is drawn, free ways first: a model saved on this Mac, a picture for a rug or wall art, the
/// page's own model, and last a generation, only offered (decisions 1892, 1893 and 1903). It asks no model and pays for
/// nothing. See the Room with These and the changes asked for in the headset both use it (decision 2109).
public struct ProductLookFinder: Sendable {
    public enum Found: Sendable {
        case model(CatalogEntry, ProductPreview.Source, PlacedProductModel)
        case picture(PreparedSurfaceImage, quarterTurns: Int, file: URL)
        /// Nothing to draw it by, and why.
        case none(String)
        /// A model can be made, by `job`.
        case offered(ProductPreview.Offer, ProductPreview.Month, misfit: String?, job: ListingJob)
        /// One paid for earlier has not downloaded; `job` fetches it for nothing.
        case paidEarlier(PendingGeneration, job: ListingJob)
        /// Another job is making it; look again once these are free (decision 1900).
        case madeElsewhere([ProductIdentifier])
    }

    public var services: ListingServices
    public var placer: any ProductModelPlacing
    public var pictures: ArtImageReader
    /// The product's own page, when it may be loaded on the owner's click or request.
    public var page: @Sendable (SuggestionProduct) async -> Result<URL, ProductLookRefusal>

    public init(
        services: ListingServices, placer: any ProductModelPlacing, pictures: ArtImageReader,
        page: @escaping @Sendable (SuggestionProduct) async -> Result<URL, ProductLookRefusal>
    ) {
        self.services = services
        self.placer = placer
        self.pictures = pictures
        self.page = page
    }

    /// The product's page, unless its address is no web page's or its source's terms allow no automated access at all,
    /// as a store's read only through pages the owner sends.
    public static func page(
        of product: SuggestionProduct, terms: SuggestionSourceTerms?
    ) -> Result<URL, ProductLookRefusal> {
        guard let url = URL(string: product.pageURL), url.scheme == "https" || url.scheme == "http" else {
            return .failure(ProductLookRefusal(reason: ProductPreviewText.noPage))
        }
        if terms?.automatedAccess == CatalogTerms.AutomatedAccess.none {
            return .failure(ProductLookRefusal(reason: ProductPreviewText.pagesNotRead))
        }
        return .success(url)
    }

    /// Where `entry`'s model starts: `nil`, squared up, for a page's or a library's model never placed (no plan outline
    /// yet), which may be drawn at any angle; else the entry's saved turn, which the owner set, or for a generated model
    /// the generator's front (decision 441).
    public static func startingTurn(for entry: CatalogEntry) -> Double? {
        if case .generated = entry.provenance { return entry.frontTurnDegrees }
        return entry.planOutline == nil ? nil : entry.frontTurnDegrees
    }

    /// How `candidate`'s product, as `piece`, is drawn; files go in `folder` under names that hold `name`.
    /// `willReadPage` is called just before its page is loaded. `nil` when the task was canceled.
    public func find(
        _ candidate: SuggestionCandidate, as piece: Piece, name: String, in folder: URL,
        willReadPage: @Sendable () async -> Void = {}
    ) async -> Found? {
        let product = candidate.product
        var identifiers = product.identifiers
        identifiers += ProductIdentifier.canonicalURL(product.pageURL).map { [$0] } ?? []
        if services.generations.isUnderWay(identifiers) { return .madeElsewhere(identifiers) }
        let catalog = services.catalog
        let saved = await Task.detached { [identifiers] in catalog.savedEntries(matching: identifiers) }.value
        var passing: Set<String> = []
        for entry in saved {
            if let placed = await place(entry, size: piece.size, name: name, in: folder) {
                return Task.isCancelled ? nil : .model(entry, .saved, placed)
            }
            if Task.isCancelled { return nil }
            passing.insert(entry.id)
        }
        // A model paid for is never paid for again unasked, whatever its shape (decision 1903).
        if saved.contains(where: \.isPaidFor) {
            return .none(ProductPreviewText.box(ProductPreviewText.paidAnotherShape))
        }
        var misfit = saved.isEmpty ? nil : ProductPreviewText.misfit(.saved)

        let url: URL
        switch await page(product) {
        case .success(let page): url = page
        case .failure(let refusal): return .none(refusal.reason)
        }
        if Task.isCancelled { return nil }
        await willReadPage()
        let work = folder.appending(path: "page-\(name)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let job = ListingJob(url: url, services: services, workFolder: work)
        do throws(ListingFailure) {
            _ = try await job.read(extractionModel: nil)
        } catch {
            return Task.isCancelled ? nil : .none(ProductPreviewText.box(error.description))
        }
        if Task.isCancelled { return nil }
        if Piece.imageKinds.contains(piece.kind) { return await picture(of: piece, job: job, in: folder) }
        // The page may name the product better than its listing does.
        let named = await job.identifiers
        if services.generations.isUnderWay(named) { return .madeElsewhere(named) }
        while true {
            let search = await job.findModel(passing: passing)
            if Task.isCancelled { return nil }
            let found: (entry: CatalogEntry, source: ProductPreview.Source)
            switch search.result {
            case .inCatalog(let entry), .generatedEarlier(let entry), .generated(let entry): found = (entry, .saved)
            case .samePageEntry(let entry): found = (entry, .samePage)
            case .fromPage(let entry): found = (entry, .page)
            case .offerGeneration(let offer):
                guard !offer.photos.isEmpty else { return .none(ProductPreviewText.noPhotos) }
                return .offered(
                    ProductPreview.Offer(
                        photos: offer.photos, photo: offer.preselected ?? 0, price: offer.estimate,
                        isSure: offer.preselected != nil),
                    ProductPreview.Month(spent: offer.monthToDate, cap: offer.cap), misfit: misfit, job: job)
            case .libraryMatch: return .none(ProductPreviewText.inLibrary)
            case .pendingGeneration(let pending, let reason):
                guard pending.canRetry else {
                    return .none(ProductPreviewText.box("\(reason) \(ProductPreviewText.discardByImporting)"))
                }
                return .paidEarlier(pending, job: job)
            case .wallArt: return .none(ProductPreviewText.noFlatPicture)
            case .none(let reason):
                return .none(ProductPreviewText.box(misfit == nil ? reason : ProductPreviewText.anotherShape))
            }
            if let placed = await place(found.entry, size: piece.size, name: name, in: folder) {
                return Task.isCancelled ? nil : .model(found.entry, found.source, placed)
            }
            if Task.isCancelled { return nil }
            if found.entry.isPaidFor {
                return .none(ProductPreviewText.box(ProductPreviewText.paidAnotherShape))
            }
            // The same entry again would be found for good.
            guard passing.insert(found.entry.id).inserted else {
                return .none(ProductPreviewText.box(ProductPreviewText.anotherShape))
            }
            if misfit == nil || found.source == .page { misfit = ProductPreviewText.misfit(found.source) }
        }
    }

    /// `entry`'s model written at `size`, a quarter turn round when its shape cannot be that size at its turn, since a
    /// store's model may lie either way; `nil` when it cannot be drawn at that size.
    public func place(
        _ entry: CatalogEntry, size: ItemSize, name: String, in folder: URL
    ) async -> PlacedProductModel? {
        guard let model = services.catalog.modelURL(for: entry) else { return nil }
        let placed = await placer.place(
            model, turn: Self.startingTurn(for: entry), trying: [0, 90], size: size, name: name, in: folder)
        return try? placed.get()
    }

    /// A rug's or wall art's picture from its page's photos (decision 1893).
    private func picture(of piece: Piece, job: ListingJob, in folder: URL) async -> Found? {
        guard case .wallArt(let photos) = await job.findArtPhotos().result else {
            return Task.isCancelled ? nil : .none(ProductPreviewText.noPhotos)
        }
        let size = piece.size
        let height = piece.kind == .rug ? size.depth : size.height
        let kind = piece.kind
        let reader = pictures
        let found = await Task.detached(priority: .userInitiated) { () -> Found? in
            let candidates = await reader.candidates(files: photos, width: size.width, height: height)
            guard
                let chosen = ProductPreviewPicture.choose(candidates, kind: kind, width: size.width, height: height),
                case .success(let picture) = reader.cropped(chosen.candidate, to: chosen.candidate.finding.crop)
            else { return nil }
            let name = "\(SHA256Digest.hex(of: picture.bytes)).\(picture.fileExtension.rawValue)"
            let file = folder.appending(path: name)
            guard (try? picture.bytes.write(to: file, options: .atomic)) != nil else { return nil }
            return .picture(picture, quarterTurns: chosen.quarterTurns, file: file)
        }.value
        if Task.isCancelled { return nil }
        return found ?? .none(ProductPreviewText.noFlatPicture)
    }
}
