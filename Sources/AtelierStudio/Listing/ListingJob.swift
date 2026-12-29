import AtelierCore
import Foundation
import Synchronization

/// A product page read: the listing, the piece form's proposal from it, and what was noticed on the way.
public struct ListingReview: Sendable, Equatable {
    public var listing: ProductListing
    public var proposal: PieceFormProposal
    public var notes: [String]
    /// Whether the product is wall art, which is drawn as its picture and gets no model search (decision 1197).
    public var isWallArt: Bool

    public init(listing: ProductListing, proposal: PieceFormProposal, notes: [String], isWallArt: Bool = false) {
        self.listing = listing
        self.proposal = proposal
        self.notes = notes
        self.isWallArt = isWallArt
    }
}

/// A paid generation offered to the owner: the photos to choose from, the one preselected, and the price against the
/// month's cap.
public struct GenerationOffer: Sendable, Equatable {
    /// Downloaded photos, at most `ListingJob.maximumPhotos`.
    public var photos: [URL]
    public var stats: [PhotoStats?]
    public var preselected: Int?
    public var estimate: Money
    public var monthToDate: Money
    public var cap: Money
    /// What each photo shows besides the product, parallel to `photos`; empty when nothing checked (decision 544).
    public var contents: [PhotoContent?]
    /// How each photo's words match the page's selection, parallel to `photos`; empty with no selection (decision 543).
    public var matches: [SelectionPhotoMatch?]
    /// The indices of the photos the owner added, which are captioned as theirs and never dimmed (decision 1280).
    public var ownPhotos: Set<Int>
    /// Each photo's SHA-256, and the models made from it before or paid for and waiting, parallel to `photos`; empty for
    /// a page's offer (decision 2102).
    public var photoDigests: [String?] = []
    public var earlierModels: [[EarlierPhotoModel]] = []

    public init(
        photos: [URL], stats: [PhotoStats?], preselected: Int?, estimate: Money, monthToDate: Money, cap: Money,
        contents: [PhotoContent?] = [], matches: [SelectionPhotoMatch?] = [], ownPhotos: Set<Int> = []
    ) {
        self.photos = photos
        self.stats = stats
        self.preselected = preselected
        self.estimate = estimate
        self.monthToDate = monthToDate
        self.cap = cap
        self.contents = contents
        self.matches = matches
        self.ownPhotos = ownPhotos
    }

    /// The caption under a photo the owner added (decision 1280).
    public static let ownPhotoLine = "Your photo"

    /// Whether the owner added photo `index` (decision 1280).
    public func isOwnPhoto(_ index: Int) -> Bool { ownPhotos.contains(index) }

    /// Whether the picker dims photo `index`: one that is not the product alone on white (decision 445), unless the
    /// owner added it, since the owner chose it (decision 1280).
    public func isDimmed(_ index: Int) -> Bool {
        if isOwnPhoto(index) { return false }
        guard stats.indices.contains(index), let stats = stats[index] else { return true }
        return !ProductPhotoRanking.isClean(stats)
    }

    /// The words under photo `index` in the picker: "Your photo" for the owner's (decision 1280), else a busy photo's
    /// reason, "ranked lower" (decision 544), else what its words match of the selection (decision 543); `nil` for a
    /// photo with nothing to say.
    public func line(at index: Int) -> String? {
        if isOwnPhoto(index) { return Self.ownPhotoLine }
        if contents.indices.contains(index), let reason = contents[index]?.busyReason {
            return "\(reason), ranked lower"
        }
        return match(at: index)?.reason
    }

    /// Photo `index`'s match, when there is one.
    public func match(at index: Int) -> SelectionPhotoMatch? {
        matches.indices.contains(index) ? matches[index] : nil
    }

    /// Whether a model generated from photo `index` is mirrored to the selection's hand.
    public func isMirroredAfter(_ index: Int) -> Bool { match(at: index)?.hand == .other }

    /// Photo `index` for VoiceOver, with what the picker shows on and under it: "Photo 2, Right-hand chaise, walnut
    /// legs, mirrored after" (decision 1708).
    public func spokenLabel(at index: Int) -> String {
        let caption = isOwnPhoto(index) ? nil : line(at: index)
        return [
            "\(isOwnPhoto(index) ? "Your photo" : "Photo") \(index + 1)", caption,
            isMirroredAfter(index) ? "mirrored after" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// The owner's consent to one paid generation from one photo at one price. Only `ListingJob.confirm(photo:)` makes
/// one, so nothing generates without the owner's choice (decision 446).
public struct GenerationConsent: Sendable, Equatable {
    public let photo: URL
    public let estimate: Money
    public let options: GenerationOptions
    /// The hand the photo's words name, which the generated model will show (decision 543).
    public let photoHand: Handedness?
    /// How `photo` was prepared, when it is a prepared image rather than the photo chosen (decision 1334).
    public let input: GenerationInput?
    /// What the model is known by when no page names a product: the photo sent (decision 2102).
    let photoIdentity: [ProductIdentifier]

    fileprivate init(
        photo: URL, estimate: Money, options: GenerationOptions, photoHand: Handedness? = nil,
        input: GenerationInput? = nil, photoIdentity: [ProductIdentifier] = []
    ) {
        self.photoIdentity = photoIdentity
        self.photo = photo
        self.estimate = estimate
        self.options = options
        self.photoHand = photoHand
        self.input = input
    }
}

/// Where a product's model came from, or why none was found, with a sentence for each step passed over.
public struct ModelSearch: Sendable, Equatable {
    public enum Result: Sendable, Equatable {
        case inCatalog(CatalogEntry)
        /// An entry from the same page, perhaps another variant: the owner uses it or looks further (decision 453).
        case samePageEntry(CatalogEntry)
        case generatedEarlier(CatalogEntry)
        /// Generated just now, after the owner confirmed the offer.
        case generated(CatalogEntry)
        case fromPage(CatalogEntry)
        case libraryMatch(LibraryOffer)
        case offerGeneration(GenerationOffer)
        /// Wall art's photos, downloaded in the page's order, for the owner to choose and crop the picture: no model is
        /// looked for (decision 1197).
        case wallArt(photos: [URL])
        /// A generation paid for earlier that could not be finished: the search stops here, so the product is never
        /// offered a second paid generation while one may still be charged (decision 453). The owner retries the
        /// download, when `pending.canRetry`, or discards it.
        case pendingGeneration(PendingGeneration, reason: String)
        case none(reason: String)
    }

    public var result: Result
    public var notes: [String]
    /// Whether the page has a model of its own whose download failed in a way that may pass (decision 1867).
    public var pageModelMayPass: Bool

    public init(result: Result, notes: [String], pageModelMayPass: Bool = false) {
        self.result = result
        self.notes = notes
        self.pageModelMayPass = pageModelMayPass
    }

    /// The entry found, when one was.
    public var entry: CatalogEntry? {
        switch result {
        case .inCatalog(let entry), .generatedEarlier(let entry), .generated(let entry), .fromPage(let entry): entry
        default: nil
        }
    }
}

/// Why a listing job stopped, in the words the sheet shows.
public enum ListingFailure: Error, Sendable, Equatable, CustomStringConvertible {
    case pageUnreadable(String)
    /// The page showed no product, or refused to show itself: the owner can paste the description and drop photos.
    case noProduct(String)
    case capReached(String)
    case generation(GenerationError)
    /// Canceled after the service accepted the task, which it will charge for.
    case canceledAfterCharge
    case canceled
    case catalog(String)
    case modelUnusable(String)
    /// A generation of this product is pending already, so none is submitted (decision 612): the search waits for it.
    case alreadyGenerating
    /// A paid edit of the photo gave no image (decision 1337). `submitted` says the service has, or may have, the task;
    /// a cancel before that is `canceled`.
    case photoEdit(GenerationError, submitted: Bool)
    /// A consent to a paid edit was used already, so nothing more is reserved or sent (decision 1337).
    case photoEditRepeated
    /// An edit of the same photo from the same words is paid for and not downloaded yet, so nothing more is reserved or
    /// sent (decision 1791).
    case photoEditPending(taskID: String)
    /// A paid edit's image arrived and could not be read; its cost is settled (decision 1337).
    case editedPhotoUnreadable

    /// What a page with no product to read leaves the owner, which `noProduct` says after its reason.
    public static let fallback =
        "Paste the product's description into the piece sheet, and drop its photos here to generate a model."

    public var description: String {
        switch self {
        case .pageUnreadable(let reason): reason
        case .noProduct(let reason): "\(reason) \(Self.fallback)"
        case .capReached(let sentence): sentence
        case .generation(let error): error.description
        case .canceledAfterCharge:
            "Tripo finishes this model and charges for it; Drawing Room downloads it when it next opens, or when you "
                + "add this piece again, within 7 days."
        case .canceled: "Canceled."
        case .catalog(let reason): reason
        case .modelUnusable(let reason): reason
        case .alreadyGenerating:
            "A model of this product is being generated already; Drawing Room uses it rather than pay again."
        case .photoEdit(let error, let submitted): PhotoInstructionText.editFailure(error, submitted: submitted)
        case .photoEditRepeated: PhotoInstructionText.editRepeatedLine
        case .photoEditPending: PhotoInstructionText.editPendingLine
        case .editedPhotoUnreadable: PhotoInstructionText.editUnreadableLine
        }
    }
}

/// Adding a piece from a product page, one step at a time (decision 446): read the page, find or make its model in
/// order (the catalog, a generation paid for earlier, the page's own model, a library, then a generation the owner
/// confirms), and catalog what was found. Each step returns what the sheet shows.
public actor ListingJob {
    /// The most photos downloaded for the picker: 12, each at most 20 MB.
    public static let maximumPhotos = 12
    public static let maximumPhotoBytes: Int64 = 20 * 1024 * 1024

    /// The product's page; `nil` for a job of the owner's photos alone (decision 2102).
    public let url: URL?
    /// What such a job's model is called until its piece is named.
    private let photosName: String?
    /// What the model consented to last is known by, in such a job.
    private var photoIdentity: [ProductIdentifier] = []
    /// The owner's photos copied so far, for an offer that could not be made yet.
    var ownPhotoFiles: [URL] = []
    /// The models of the owner's photos the last offer said there were, by `EarlierPhotoModel.id`.
    var photoModelsShown: Set<String> = []
    let services: ListingServices
    /// The job's work folder, which the placing step's end may move (decision 644).
    private let folder: Mutex<URL>
    var workFolder: URL { folder.withLock { $0 } }
    let now: @Sendable () -> Date
    var review: ListingReview?
    /// What the extraction read of the page, for `wallArtReview(of:)`.
    private var extracted: PieceFormProposal?
    /// The page's own models the last search tried, for `fetchPageModel` (decision 1867).
    private var pageModelLinks: [PageModelLink] = []
    private var droppedIdentifiers: [ProductIdentifier]?
    /// The last generation offered, which `confirm(photo:)` reads.
    var lastOffer: GenerationOffer?
    /// Each downloaded photo's address on the page, so its words reach the match (decision 543).
    var downloadedSources: [URL: URL] = [:]
    /// The owner's photos copied so far, which numbers each copy so none overwrites another (decision 1280).
    private var ownPhotoCopies = 0
    /// The tasks this job submitted, which are this product's whatever identifiers its page gives (decision 1614).
    private var submittedTasks: Set<String> = []
    /// The product's models in the catalog when its last search began, or at its first offer without one, and those this
    /// job added since. Any other was saved by another job, and is used rather than another paid for (decision 1900). An
    /// older model of the page that the owner looked past is among them.
    private var entriesKnown: Set<String>?
    /// Whether the last `generate` had its task accepted, so a later failure of it may have been charged.
    private var lastWasSubmitted = false
    /// The last addition of the owner's photos, which the next awaits (decision 1280).
    private var ownPhotoAddition: Task<GenerationOffer?, Never>?
    /// Each photo's objects, marked photo and readings, by the photo's file, and the preparations made
    /// (`ListingJob+PhotoPreparation`; decision 1334).
    var photoPreparation = PhotoPreparationState()

    public init(url: URL, services: ListingServices, workFolder: URL, now: @escaping @Sendable () -> Date = { Date() })
    {
        self.url = url
        photosName = nil
        self.services = services
        self.folder = Mutex(workFolder)
        self.now = now
    }

    /// A job of the owner's photos, with no page (decision 2102); `identity` for one whose model is paid for already and
    /// waiting to be downloaded.
    public init(
        photosNamed name: String, identity: [ProductIdentifier] = [], services: ListingServices, workFolder: URL,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        url = nil
        photosName = name
        photoIdentity = identity
        self.services = services
        folder = Mutex(workFolder)
        self.now = now
    }

    /// The page's address; empty with no page.
    private var pageAddress: String { url?.absoluteString ?? "" }

    // MARK: Reading

    /// What to do about a refusal (decision 1397): a page the hidden view could not load is opened in Safari and sent;
    /// a captured page that was itself a block page is opened in Safari, the site's check passed, and sent again.
    static let refusedHint = "Open the page in Safari and use Send to Drawing Room instead."
    static let refusedCapturedHint = "Open the page in Safari, pass the site's check, then send it again."

    private func refusalText(_ refusal: PageLoadError) -> String {
        "\(refusal.description) \(services.pageLoader.isCapturedPage ? Self.refusedCapturedHint : Self.refusedHint)"
    }

    /// Loads and reads the page, and with a model and an extractor makes the one counted extraction call.
    public func read(extractionModel: String?) async throws(ListingFailure) -> ListingReview {
        guard let url else { throw .pageUnreadable("There is no page to read.") }
        let page: ProductPage
        do {
            page = try await services.pageLoader.load(url) { _ in }
        } catch {
            switch error {
            case .canceled: throw .canceled
            case .blocked: throw .noProduct(refusalText(error))
            default: throw .pageUnreadable(error.description)
            }
        }
        if let refusal = page.refusal { throw .noProduct(refusalText(refusal)) }
        let listing = ListingParser.parse(page)
        guard listing.name != nil || !listing.identifiers.isEmpty else {
            throw .noProduct("The page shows no product Drawing Room can read.")
        }
        await services.datasets?.lookUp(listing, at: Date())
        var notes = listing.notes
        var extracted: PieceFormProposal?
        if let extractionModel, let extractor = services.extractor {
            do {
                extracted = try await extractor.propose(
                    from: ListingProposal.description(for: listing), modelName: extractionModel)
            } catch {
                notes.append(ListingNotes.readingSkipped(error))
            }
        }
        var proposal = ListingProposal.merged(listing: listing, extracted: extracted)
        let kind = proposal.kind ?? SuggestionKindKeywords.kind(name: listing.name ?? "", category: nil)
        let isWallArt = kind == .wallArt
        if isWallArt {
            proposal = Self.wallArtProposal(proposal, listing: listing, extracted: extracted)
            notes.append(ArtText.reviewLine)
        }
        let review = ListingReview(listing: listing, proposal: proposal, notes: notes, isWallArt: isWallArt)
        self.review = review
        self.extracted = extracted
        return review
    }

    /// `review` taken as wall art's, as `read` reviews a page it knows is art, from what the page and the extraction
    /// said: nothing is loaded, asked or spent (decision 1493). The job keeps its own review, so an offer taken as art
    /// can be taken up again.
    public func wallArtReview(of review: ListingReview) -> ListingReview {
        guard !review.isWallArt else { return review }
        return ListingReview(
            listing: review.listing,
            proposal: Self.wallArtProposal(review.proposal, listing: review.listing, extracted: extracted),
            notes: review.notes + [ArtText.reviewLine], isWallArt: true)
    }

    /// The quote a typical wall art depth is proposed with.
    public static let typicalDepthQuote = "Typical depth for wall art"

    /// A wall art proposal (decisions 1197 and 1199): its kind, the page's art size in place of its width, height
    /// and, when read, depth, and a missing depth proposed at `ArtSizeReader.typicalDepth`. A width or height the
    /// reader replaces loses the merge's sentence about it, and the extraction's value, when it differs, is set against
    /// the art size instead. When the reader finds no size, a width or height the page's record did not give is the
    /// extraction's guess: it is cleared, with a sentence, so it is never proposed as read.
    static func wallArtProposal(_ merged: PieceFormProposal, listing: ProductListing, extracted: PieceFormProposal?)
        -> PieceFormProposal
    {
        var proposal = merged
        proposal.kind = .wallArt
        let axes: [(String, WritableKeyPath<PieceFormProposal, PieceFormProposal.Dimension?>, ReadValue<Double>?)] = [
            ("width", \.width, listing.dimensions.width),
            ("height", \.height, listing.dimensions.height),
        ]
        if let size = ArtSizeReader.read(listing) {
            for (word, path, _) in axes {
                let read = word == "width" ? size.width : size.height
                proposal.dropped.removeAll { $0.hasPrefix("The \(word) it gave,") }
                proposal[keyPath: path] = PieceFormProposal.Dimension(meters: read.value, quote: read.quote)
                if let other = extracted?[keyPath: path], abs(other.meters - read.value) > read.value * 0.005 {
                    proposal.dropped.append(
                        "The \(word) it gave, \(other.quote), differs from the page's \(read.quote); the page's is "
                            + "kept.")
                }
            }
            if let depth = size.depth {
                proposal.dropped.removeAll { $0.hasPrefix("The depth it gave,") }
                proposal.depth = PieceFormProposal.Dimension(meters: depth.value, quote: depth.quote)
                if let other = extracted?.depth, abs(other.meters - depth.value) > depth.value * 0.005 {
                    proposal.dropped.append(
                        "The depth it gave, \(other.quote), differs from the page's \(depth.quote); the page's is "
                            + "kept.")
                }
            }
        } else {
            for (word, path, structured) in axes where structured == nil {
                guard let guessed = proposal[keyPath: path] else { continue }
                proposal[keyPath: path] = nil
                proposal.dropped.append(
                    "The \(word) it gave, \(guessed.quote), is not a size the page states; type the artwork's size.")
            }
        }
        if proposal.depth == nil {
            proposal.depth = PieceFormProposal.Dimension(meters: ArtSizeReader.typicalDepth, quote: typicalDepthQuote)
        }
        return proposal
    }

    /// The product's identifiers: the page's, else the pasted address's canonical form.
    /// For the owner's photos, the photo the last generation was consented to.
    public var identifiers: [ProductIdentifier] {
        if isFromPhotos { return photoIdentity }
        if let found = review?.listing.identifiers, !found.isEmpty { return found }
        if let droppedIdentifiers { return droppedIdentifiers }
        return ProductIdentifier.canonicalURL(pageAddress).map { [$0] } ?? []
    }

    var productName: String {
        review?.proposal.name ?? review?.listing.name ?? url?.host() ?? photosName ?? "Product"
    }

    // MARK: Finding a model

    /// Finds the product's model in order; `progress` says what it is doing, and `generationProgress` how the download
    /// of a generation paid for earlier goes (decision 613). With `pastSamePage`, an entry from the same page the owner
    /// passed over is not offered again. `passing` names entries tried and found wanting, such as a model of another
    /// shape than the size asked for: none is found again, nor a page's model an entry of them came from, so the search
    /// goes on to the next model or the offer (decision 1903). A search for a product whose model another job is making
    /// waits for it (decision 1900).
    public func findModel(
        pastSamePage: Bool = false, passing: Set<String> = [],
        progress: @escaping @Sendable (String) -> Void = { _ in },
        generationProgress: @escaping @Sendable (GenerationProgress) -> Void = { _ in }
    ) async -> ModelSearch {
        var notes: [String] = []
        let identifiers = identifiers
        if services.generations.isUnderWay(identifiers) {
            progress("Waiting for this product's model, which is being made already…")
            await services.generations.waitUntilFree(identifiers)
            if Task.isCancelled {
                return ModelSearch(result: .none(reason: ListingFailure.canceled.description), notes: notes)
            }
        }
        entriesKnown = productEntries().union(passing)
        // 1. The catalog.
        if !passing.isEmpty {
            let found = services.catalog.savedEntries(matching: identifiers).first { !passing.contains($0.id) }
            if let found { return ModelSearch(result: .inCatalog(found), notes: notes) }
            let near = services.catalog.savedEntries(matching: identifiers, samePage: true)
                .first { !passing.contains($0.id) }
            if let near { return ModelSearch(result: .samePageEntry(near), notes: notes) }
        } else if !identifiers.isEmpty {
            do {
                if let entry = try services.catalog.entry(matching: identifiers) {
                    let updated =
                        (try? services.catalog.record(identifiers: identifiers, price: priceSighting, in: entry.id))
                    return ModelSearch(result: .inCatalog(updated ?? entry), notes: notes)
                }
                if !pastSamePage, let entry = try services.catalog.entry(fromSamePageAs: identifiers) {
                    return ModelSearch(result: .samePageEntry(entry), notes: notes)
                }
            } catch {
                notes.append(error.description)
            }
        }
        // 2. A generation paid for earlier and not yet downloaded. One that cannot be finished stops the search
        // (decision 453); one that ended without a model or whose files expired is gone, and the search goes on.
        if !identifiers.isEmpty, let pending = try? services.catalog.pending(matching: identifiers, now: now()) {
            guard pending.canRetry, let generator = services.generator else {
                return ModelSearch(
                    result: .pendingGeneration(
                        pending, reason: pendingReason(pending, Self.unfinishableReason(pending))),
                    notes: notes)
            }
            // Another job took it since this search began: wait for that one and look again.
            guard let claim = services.generations.claim(identifiers) else {
                return await findModel(
                    pastSamePage: pastSamePage, passing: passing, progress: progress,
                    generationProgress: generationProgress)
            }
            defer { services.generations.release(claim) }
            progress("Downloading the model generated earlier…")
            do {
                let entry = try await finish(pending: pending, generator: generator, progress: generationProgress)
                if !isThisProducts(pending) { notes.append(Self.perhapsAnotherVariant) }
                return ModelSearch(result: .generatedEarlier(entry), notes: notes)
            } catch {
                switch error {
                case .generation(.ended), .generation(.expired):
                    notes.append("The model generated earlier is gone: \(error.description)")
                default:
                    let still = (try? services.catalog.pending(matching: identifiers, now: now())) ?? pending
                    return ModelSearch(
                        result: .pendingGeneration(
                            still, reason: pendingReason(still, "It could not be finished: \(error.description)")),
                        notes: notes)
                }
            }
        }
        // A photo has no page, viewer or library to look in: it is offered again.
        if isFromPhotos {
            var search = await offerPhotosAgain()
            search.notes = notes + search.notes
            return search
        }
        // 3. The page's own model, or on an IKEA page that lists none, IKEA's 3D viewer's (decision 597).
        var links = review?.listing.pageModels ?? []
        var askedViewer = false
        var mayPass = false
        if let listing = review?.listing, links.isEmpty,
            let product = IKEAViewerModel.product(pageURL: listing.productURL, identifiers: listing.identifiers)
                ?? IKEAViewerModel.product(pageURL: pageAddress, identifiers: listing.identifiers)
        {
            askedViewer = true
            progress("Asking IKEA's 3D viewer for a model…")
            switch await IKEAViewerModel.find(product, transport: services.transport) {
            case .model(let link): links = [link]
            case .none(let reason): notes.append(reason)
            }
        }
        let tried = passing.isEmpty ? [] : ((try? services.catalog.entries()) ?? []).filter { passing.contains($0.id) }
        let passedModels = Set(
            tried.compactMap { entry -> String? in
                if case .pageModel(let url) = entry.provenance { return url }
                return nil
            })
        if links.contains(where: { passedModels.contains($0.url) }) {
            // Tried already: fetching it again would only catalog it again.
            pageModelLinks = links
        } else if !links.isEmpty {
            pageModelLinks = links
            switch await fetchPageModel(progress: progress) {
            case .found(let entry, let found):
                return ModelSearch(result: .fromPage(entry), notes: notes + found)
            case .failed(let sentences, let failedForNow):
                notes += sentences
                mayPass = failedForNow
            }
        } else if review != nil && !askedViewer {
            notes.append(ListingNotes.noPageModel)
        }
        // 4. A library's exact match.
        if let library = services.library {
            progress("Searching the model library…")
            if let offer = await library.search(
                identifiers: identifiers, name: productName, maker: review?.listing.maker)
            {
                return ModelSearch(result: .libraryMatch(offer), notes: notes, pageModelMayPass: mayPass)
            }
            notes.append(
                "No library match for \([review?.listing.maker, productName].compactMap { $0 }.joined(separator: " "))."
            )
        }
        // 5. A generation the owner confirms.
        guard services.generator != nil, services.spending != nil else {
            return ModelSearch(
                result: .none(reason: Self.noGeneratorReason), notes: notes, pageModelMayPass: mayPass)
        }
        let photos = review?.listing.photos ?? []
        guard !photos.isEmpty else {
            return ModelSearch(
                result: .none(
                    reason: "The page has no photos to generate a model from. Drop the product's photos here."),
                notes: notes, pageModelMayPass: mayPass)
        }
        progress("Downloading the photos…")
        let downloaded = await download(photos: photos)
        guard !downloaded.isEmpty else {
            return ModelSearch(result: .none(reason: Self.noPhotoReason), notes: notes, pageModelMayPass: mayPass)
        }
        guard let offer = await makeOffer(downloaded) else {
            return ModelSearch(result: .none(reason: Self.noSpendReason), notes: notes, pageModelMayPass: mayPass)
        }
        return ModelSearch(result: .offerGeneration(offer), notes: notes, pageModelMayPass: mayPass)
    }

    /// What fetching the page's own model came to.
    public enum PageModelFetch: Sendable, Equatable {
        case found(CatalogEntry, notes: [String])
        /// A sentence for each model tried; `mayPass` when trying again may work.
        case failed([String], mayPass: Bool)
    }

    /// The models of the page the last search tried, downloaded and prepared, and the entry they make. It asks only for
    /// those files, so an offer's Try Again pays for nothing and leaves the offer as it is (decision 1867).
    public func fetchPageModel(
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> PageModelFetch {
        progress("Fetching the page's model…")
        let folder = workFolder.appending(path: "page-model")
        do {
            let prepared = try await services.preparer.prepare(pageModelLinks, workFolder: folder, progress: progress)
            let entry = try catalog(
                provenance: .pageModel(url: prepared.source.url), working: prepared.working, full: prepared.full,
                frontTurn: 0)
            return .found(entry, notes: prepared.notes)
        } catch let error as ModelPreparationError {
            switch error {
            case .noUsableModel(let sentences): return .failed(sentences, mayPass: false)
            case .notDownloaded(let sentences): return .failed(sentences, mayPass: true)
            case .canceled: return .failed([error.description], mayPass: false)
            }
        } catch let error as ListingFailure {
            return .failed([error.description], mayPass: false)
        } catch {
            return .failed([String(describing: error)], mayPass: false)
        }
    }

    /// Wall art's photos (decision 1197): the page's photos downloaded, at most `maximumPhotos`, each at most
    /// `maximumPhotoBytes`, and nothing else asked: no catalog, pending generation, page model, library or offer.
    public func findArtPhotos(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> ModelSearch {
        let photos = review?.listing.photos ?? []
        guard !photos.isEmpty else { return ModelSearch(result: .none(reason: Self.noArtPhotoListedReason), notes: []) }
        progress("Downloading the photos…")
        let downloaded = await download(photos: photos)
        if !downloaded.isEmpty { return ModelSearch(result: .wallArt(photos: downloaded), notes: []) }
        return ModelSearch(result: .none(reason: Self.noArtPhotoReason), notes: [])
    }

    /// Why a search made no offer: this build has no service to generate with.
    static let noGeneratorReason = "Generating a model is not available."
    /// Why a search made no offer: none of the page's photos could be downloaded.
    static let noPhotoReason = "None of the page's photos could be downloaded."
    /// Why a search made no offer: the ledger could not be read, so nothing may be spent.
    static let noSpendReason = "This month's spend could not be read."

    /// Whether looking again may find what the search did not, once what stopped it is fixed: the photos or the month's
    /// spend could not be reached, where a page with no photos stays one (decision 1823), or the page's own model could
    /// not be downloaded (decision 1867).
    public static func mayFindMore(_ search: ModelSearch) -> Bool {
        guard case .none(let reason) = search.result else { return false }
        return search.pageModelMayPass || [noPhotoReason, noSpendReason, noArtPhotoReason].contains(reason)
    }

    /// Why a wall art search found no photo: none of the page's could be downloaded.
    public static let noArtPhotoReason = "None of the page's photos could be downloaded. " + ArtText.dropThePhoto
    /// Why a wall art search found no photo: the page lists none.
    public static let noArtPhotoListedReason = "The page lists no photos. " + ArtText.dropThePhoto
    /// Why a wall art import found no photo: those downloaded could not be read as images.
    public static let noArtPhotoReadReason = "None of the page's photos could be read. " + ArtText.dropThePhoto

    /// The owner's own photos, dropped on the sheet when the page gave none or could not be read: copied into the work
    /// folder and offered for generation, the product keyed by the pasted address when the page gave no identifier.
    public func offer(droppedPhotos: [URL]) async -> GenerationOffer? {
        let copies = await copyOwnPhotos(droppedPhotos)
        guard !copies.isEmpty else { return nil }
        return await offerOwnPhotosAlone(copies)
    }

    private func offerOwnPhotosAlone(_ copies: [URL]) async -> GenerationOffer? {
        if !isFromPhotos, review?.listing.identifiers.isEmpty ?? true {
            droppedIdentifiers = ProductIdentifier.canonicalURL(pageAddress).map { [$0] } ?? []
        }
        return await makeOffer(copies, own: Set(copies))
    }

    /// The owner's own photos added to the offer (decision 1280): copied as `offer(droppedPhotos:)` copies them, after
    /// the offer's photos, which stay, within `maximumPhotos`, and the first added preselected. To keep within it the
    /// page's photos give way from their end before the owner's earlier ones do. With no offer yet the owner's photos
    /// are offered alone, as `offer(droppedPhotos:)` offers them. `nil` when no file could be used. Additions are taken
    /// one after another, each starting from the offer the one before it made, so none is lost.
    /// With `selectsFirst` false the photo preselected before stays so.
    public func offer(adding ownPhotos: [URL], selectsFirst: Bool = true) async -> GenerationOffer? {
        let previous = ownPhotoAddition
        let addition = Task { () -> GenerationOffer? in
            _ = await previous?.value
            return await self.addOwnPhotos(ownPhotos, selectsFirst: selectsFirst)
        }
        ownPhotoAddition = addition
        return await addition.value
    }

    private func addOwnPhotos(_ ownPhotos: [URL], selectsFirst: Bool) async -> GenerationOffer? {
        let copies = await copyOwnPhotos(ownPhotos)
        guard !copies.isEmpty else { return nil }
        // Read after the copies are sampled, so the offer is the latest.
        guard let existing = lastOffer else { return await offerOwnPhotosAlone(copies) }
        let own = Set(
            existing.ownPhotos.compactMap { existing.photos.indices.contains($0) ? existing.photos[$0] : nil })
        var kept = existing.photos
        while kept.count > Self.maximumPhotos - copies.count {
            if let page = kept.lastIndex(where: { !own.contains($0) }) {
                kept.remove(at: page)
            } else {
                kept.removeLast()
            }
        }
        let before = existing.preselected.flatMap {
            existing.photos.indices.contains($0) ? existing.photos[$0] : nil
        }
        return await makeOffer(
            kept + copies, own: own.union(copies), selecting: selectsFirst ? copies[0] : before)
    }

    /// The owner's files copied into the work folder's `dropped-photos/`, at most `maximumPhotos`, each a file of at
    /// most `maximumPhotoBytes` that samples as an image; a copy that does not is deleted, and a file that cannot be
    /// read or copied is left out.
    private func copyOwnPhotos(_ photos: [URL]) async -> [URL] {
        let folder = workFolder.appending(path: "dropped-photos")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var copies: [URL] = []
        for photo in photos {
            guard copies.count < Self.maximumPhotos else { break }
            let size = (try? photo.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0, Int64(size) <= Self.maximumPhotoBytes else { continue }
            let copy = folder.appending(path: "\(ownPhotoCopies)-\(photo.lastPathComponent)")
            ownPhotoCopies += 1
            try? FileManager.default.removeItem(at: copy)
            guard (try? FileManager.default.copyItem(at: photo, to: copy)) != nil else { continue }
            guard await services.photos.stats(of: copy) != nil else {
                try? FileManager.default.removeItem(at: copy)
                continue
            }
            copies.append(copy)
        }
        ownPhotoFiles += copies
        return copies
    }

    /// The owner's photos offered again, those whose files are still there, the photo chosen last kept.
    func reoffered() async -> GenerationOffer? {
        let photos = (lastOffer?.photos ?? ownPhotoFiles).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !photos.isEmpty else { return nil }
        let chosen = lastOffer.flatMap { offer in offer.preselected.map { offer.photos[$0] } }
        return await makeOffer(photos, own: Set(photos), selecting: chosen)
    }

    /// An offer of `photos`, those in `own` the owner's; `selecting` is preselected in place of the ranking's choice.
    private func makeOffer(_ photos: [URL], own: Set<URL> = [], selecting: URL? = nil) async -> GenerationOffer? {
        guard let generator = services.generator, let spending = services.spending else { return nil }
        var stats: [PhotoStats?] = []
        for photo in photos { stats.append(await services.photos.stats(of: photo)) }
        var contents: [PhotoContent?] = []
        if let checker = services.photoContent {
            for photo in photos { contents.append(await checker.content(of: photo)) }
        }
        var matches: [SelectionPhotoMatch?] = []
        let texts = review?.listing.photoTexts ?? [:]
        let name = review?.listing.name
        if let selection = review?.listing.selection {
            matches = photos.map { file in
                let text = downloadedSources[file].flatMap { texts[$0.absoluteString] } ?? file.lastPathComponent
                return SelectionPhotoMatch.match(text: text, selection: selection, productName: name)
            }
        } else if !texts.isEmpty {
            // With no selection, a photo naming another product still ranks last (decision 565), and a photo of a
            // feature or detail below the rest (decision 567).
            let found = photos.map { file -> SelectionPhotoMatch? in
                guard let text = downloadedSources[file].flatMap({ texts[$0.absoluteString] }) else { return nil }
                if PhotoText.namesOtherProduct(PhotoText.described(text), productName: name) {
                    return SelectionPhotoMatch(hand: .unknown, namesOtherProduct: true)
                }
                return PhotoText.showsDetail(text, productName: name)
                    ? SelectionPhotoMatch(hand: .unknown, showsDetail: true) : nil
            }
            if found.contains(where: { $0 != nil }) { matches = found }
        }
        let known = stats.enumerated().compactMap { index, value in value.map { (index, $0) } }
        let ranked = ProductPhotoRanking.preselected(
            known.map(\.1), matches: matches.isEmpty ? [] : known.map { matches[$0.0] },
            contents: contents.isEmpty ? [] : known.map { contents[$0.0] }
        ).map { known[$0].0 }
        let preselected = selecting.flatMap { photos.firstIndex(of: $0) } ?? ranked
        guard let spent = try? await spending.monthToDate(), let cap = try? await spending.cap() else { return nil }
        var offer = GenerationOffer(
            photos: photos, stats: stats, preselected: preselected, estimate: generator.estimate(GenerationOptions()),
            monthToDate: spent, cap: cap, contents: contents, matches: matches,
            ownPhotos: Set(photos.indices.filter { own.contains(photos[$0]) }))
        if isFromPhotos { noteEarlierModels(in: &offer) }
        lastOffer = offer
        if entriesKnown == nil { entriesKnown = productEntries() }
        return offer
    }

    private func download(photos: [URL]) async -> [URL] {
        let folder = workFolder.appending(path: "photos")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for (index, photo) in photos.prefix(Self.maximumPhotos).enumerated() {
            guard photo.scheme == "https" || photo.scheme == "http" else { continue }
            let name = photo.lastPathComponent.isEmpty ? "photo" : photo.lastPathComponent
            let file = folder.appending(path: "\(index)-\(name)")
            do {
                try await services.transport.download(photo, to: file, maximumBytes: Self.maximumPhotoBytes) { _ in }
                files.append(file)
                downloadedSources[file] = photo
            } catch {
                continue
            }
        }
        return files
    }

    // MARK: Generating

    /// The owner's consent to generate from photo `index` of the last offer at its price; `nil` when there is no such
    /// photo. With `prepared`, a preparation of that photo, the prepared image is sent and recorded, the hand still
    /// read from the photo's words; a preparation of another photo is refused (decision 1334).
    public func confirm(
        photo index: Int, prepared: PreparedPhoto? = nil, options: GenerationOptions = GenerationOptions()
    ) -> GenerationConsent? {
        guard let offer = lastOffer, offer.photos.indices.contains(index), let generator = services.generator else {
            return nil
        }
        if let prepared, prepared.source != offer.photos[index] { return nil }
        var identity: [ProductIdentifier] = []
        if isFromPhotos {
            // What tells this model from another: nothing is paid for a photo that cannot be known again.
            guard let digest = prepared?.input.sourceSHA256 ?? digest(of: offer.photos[index]) else { return nil }
            identity = [.photo(sha256: digest, prepared: prepared?.input.preparedSHA256)]
            photoIdentity = identity
            lastOffer?.preselected = index
        }
        return GenerationConsent(
            photo: prepared?.file ?? offer.photos[index], estimate: generator.estimate(options), options: options,
            photoHand: offer.match(at: index)?.photoHand, input: prepared?.input,
            photoIdentity: identity)
    }

    /// Generates the model the owner consented to: reserved against the cap, recorded as pending before the task is
    /// created, submitted, waited for, prepared, cataloged as generated, its cost settled and the pending record
    /// removed (`RecordedSubmission`; decision 453). A definite refusal releases the reservation; a lost answer keeps it
    /// and the record, counted as charged. Canceled after submission, the pending record and the reservation stay
    /// (P8) and `.canceledAfterCharge` is thrown.
    public func generate(
        _ consent: GenerationConsent, progress: @escaping @Sendable (GenerationProgress) -> Void = { _ in }
    ) async throws(ListingFailure) -> CatalogEntry {
        guard let generator = services.generator, let spending = services.spending else {
            throw .generation(.noKey(.missing(.tripo)))
        }
        lastWasSubmitted = false
        if isFromPhotos { photoIdentity = consent.photoIdentity }
        // Claimed before the record is looked for, since another job of the product writes its own only once its price is
        // reserved (decision 1900).
        guard let claim = services.generations.claim(identifiers) else { throw .alreadyGenerating }
        defer { services.generations.release(claim) }
        // Another import of the product may have paid since this one's offer: never a second generation while one may
        // still be charged (decisions 453 and 612).
        if !identifiers.isEmpty, (try? services.catalog.pending(matching: identifiers, now: now())) != nil {
            throw .alreadyGenerating
        }
        // Or a model of the owner's photo, sent this way or another, which the offer did not say (decision 2102).
        if isFromPhotos, identifiers.isEmpty || hasUnseenModel(of: identifiers) { throw .alreadyGenerating }
        // Or it may have been made, downloaded and cataloged since.
        guard isFromPhotos || productEntries().isSubset(of: entriesKnown ?? []) else { throw .alreadyGenerating }
        let pending: PendingGeneration
        do {
            pending = try await RecordedSubmission.submit(
                photo: consent.photo, options: consent.options, estimate: consent.estimate,
                product: RecordedSubmission.Product(
                    identifiers: identifiers, name: productName, maker: review?.listing.maker,
                    productURL: review?.listing.productURL ?? pageAddress, photoHand: consent.photoHand,
                    input: consent.input),
                generator: generator, spending: spending, catalog: services.catalog, now: now()
            ).pending
        } catch {
            switch error {
            case .capReached(let sentence): throw .capReached(sentence)
            case .spending(let reason): throw .catalog(reason)
            case .notRecorded: throw .catalog(error.description)
            case .refused(.canceled): throw .canceled
            case .refused(let refusal): throw .generation(refusal)
            case .outcomeUnknown(let unknown, _): throw .generation(unknown)
            }
        }
        submittedTasks.insert(pending.taskID)
        lastWasSubmitted = true
        return try await finish(pending: pending, generator: generator, progress: progress)
    }

    /// The catalog's models of the product, or of its page without conflicting identifiers, by entry.
    private func productEntries() -> Set<String> {
        let identifiers = identifiers
        let saved =
            services.catalog.savedEntries(matching: identifiers)
            + services.catalog.savedEntries(matching: identifiers, samePage: true)
        return Set(saved.map(\.id))
    }

    /// What `generate`'s failure leaves the owner (decision 1822).
    public enum FailedGeneration: Sendable, Equatable {
        /// Paid for, or perhaps: its record is in the catalog, and the search stops at it, to be downloaded again or
        /// discarded, never paid for again unasked (decision 453).
        case pending(ModelSearch)
        /// Nothing was charged, so the offer can be confirmed again.
        case nothingCharged
        /// Neither can be said.
        case unknown
    }

    /// What is left after `generate` threw `failure`, which a cancel, a refusal or the month's cap is not.
    public func afterFailedGeneration(_ failure: ListingFailure) -> FailedGeneration {
        switch failure {
        case .generation(.ended), .generation(.unsuitablePhoto): return .nothingCharged
        default: break
        }
        if !identifiers.isEmpty, let pending = try? services.catalog.pending(matching: identifiers, now: now()) {
            let detail = "It could not be finished: \(failure.description)"
            return .pending(
                ModelSearch(
                    result: .pendingGeneration(pending, reason: pendingReason(pending, detail)), notes: []))
        }
        // The spend could not be read, or the record written, before anything was asked of the service.
        if case .catalog = failure, !lastWasSubmitted { return .nothingCharged }
        return .unknown
    }

    /// Downloads a pending generation the search stopped at (`ModelSearch.Result.pendingGeneration`) again.
    public func retryPending(
        _ pending: PendingGeneration, progress: @escaping @Sendable (GenerationProgress) -> Void = { _ in }
    ) async throws(ListingFailure) -> CatalogEntry {
        guard pending.canRetry, let generator = services.generator else {
            throw .modelUnusable(Self.unfinishableReason(pending))
        }
        // Another job may be downloading it: its model is this one's (decision 1900).
        let theirs = pending.identifiers.compactMap(ProductIdentifier.init(key:))
        var claim = services.generations.claim(theirs)
        while claim == nil {
            await services.generations.waitUntilFree(theirs)
            if Task.isCancelled { throw .canceledAfterCharge }
            claim = services.generations.claim(theirs)
        }
        defer { if let claim { services.generations.release(claim) } }
        if services.catalog.storedPending(taskID: pending.taskID) == nil, let made = entry(madeBy: pending.taskID) {
            return made
        }
        return try await finish(pending: pending, generator: generator, progress: progress)
    }

    /// The catalog's entry whose model task `taskID` made.
    private func entry(madeBy taskID: String) -> CatalogEntry? {
        ((try? services.catalog.entries()) ?? []).first {
            if case .generated(_, _, let request, _, _) = $0.provenance { return request == taskID }
            return false
        }
    }

    /// Points the job at `folder`, after the sheets that held its folder removed it (decision 644).
    /// The folder the job works in now.
    public nonisolated var currentWorkFolder: URL { folder.withLock { $0 } }

    public nonisolated func moveWork(to newFolder: URL) {
        folder.withLock { $0 = newFolder }
    }

    /// Gives up a pending generation the owner discards: its reservation, unless already settled with the task's cost,
    /// is settled at the estimate, since the service may have charged it, and its record is removed. A record no
    /// longer in the catalog was settled when it was removed, and is refused: `false` (decision 640).
    @discardableResult
    public func discardPending(_ pending: PendingGeneration) async -> Bool {
        // As stored, since a try after the caller read it may have settled its cost (decision 1613).
        guard let stored = services.catalog.storedPending(taskID: pending.taskID) else { return false }
        if !stored.isCostSettled, let id = stored.ledgerReservationID, let spending = services.spending {
            await spending.settle(
                SpendingReservation(id: id, service: stored.service, estimate: stored.estimate),
                cost: stored.estimate)
        }
        try? services.catalog.removePending(taskID: stored.taskID)
        return true
    }

    /// `detail`, after a sentence saying the pending generation may be another variant's when it shares only this
    /// page's address with the product, no strong identifier (the re-review's R5; decision 455).
    public func pendingReason(_ pending: PendingGeneration, _ detail: String) -> String {
        let theirs = pending.identifiers.compactMap(ProductIdentifier.init(key:))
        guard !ProductIdentifier.sameProduct(identifiers, theirs) else { return detail }
        return Self.perhapsAnotherVariant + " " + detail
    }

    /// What is said of a generation that shares only this page's address with the product.
    public static let perhapsAnotherVariant =
        "It may be another size or color's, since it shares only this page's address."

    /// Whether `pending` is known to be this product's: this job submitted it, it shares a strong identifier, or no page
    /// was read, as for a generation resumed at launch, so there is no other variant to take it for (decision 1614).
    public func isThisProducts(_ pending: PendingGeneration) -> Bool {
        review == nil || submittedTasks.contains(pending.taskID)
            || ProductIdentifier.sameProduct(
                identifiers, pending.identifiers.compactMap(ProductIdentifier.init(key:)))
    }

    /// Why a pending generation cannot be downloaded again.
    public static func unfinishableReason(_ pending: PendingGeneration) -> String {
        if !pending.isConfirmed {
            return "Tripo's answer to the request was lost, so the task cannot be found; it is counted as charged."
        }
        if pending.settled == true { return "Its model was downloaded but could not be used." }
        return "Generating needs the Tripo key, entered in Settings."
    }

    /// Waits for a submitted generation and catalogs its model, settling its cost by the pending record's reservation,
    /// once (decision 1610). The record goes only when the model is in the catalog.
    private func finish(
        pending given: PendingGeneration, generator: any ModelGenerating,
        progress: @escaping @Sendable (GenerationProgress) -> Void = { _ in }
    ) async throws(ListingFailure) -> CatalogEntry {
        var pending = services.catalog.storedPending(taskID: given.taskID) ?? given
        let reservation = pending.ledgerReservationID.map {
            SpendingReservation(id: $0, service: pending.service, estimate: pending.estimate)
        }
        let generated: GeneratedModel
        do {
            generated = try await generator.wait(
                for: SubmittedGeneration(taskID: pending.taskID, submittedAt: pending.submittedAt),
                into: workFolder.appending(path: "generated-\(pending.taskID)"), progress: progress)
        } catch {
            switch error {
            case .canceled: throw .canceledAfterCharge
            case .ended:
                if !pending.isCostSettled, let reservation, let spending = services.spending {
                    await spending.settle(reservation, cost: Money(amount: 0, currency: "USD"))
                }
                try? services.catalog.removePending(taskID: pending.taskID)
            case .expired:
                if !pending.isCostSettled, let reservation, let spending = services.spending {
                    await spending.settle(reservation, cost: pending.estimate)
                }
                try? services.catalog.removePending(taskID: pending.taskID)
            default: break
            }
            throw .generation(error)
        }
        if !pending.isCostSettled {
            if let reservation, let spending = services.spending {
                await spending.settle(reservation, cost: generated.cost)
            }
            pending.chargedCost = generated.cost
            try? services.catalog.addPending(pending)
        }
        let prepared: PreparedModelFile
        do {
            prepared = try await services.preparer.prepare(
                file: generated.file, workFolder: workFolder.appending(path: "generated-levels-\(pending.taskID)"))
        } catch {
            // Canceled, the failure says nothing about the model, which the next import downloads again.
            if Task.isCancelled { throw .canceledAfterCharge }
            // Paid and downloaded but unusable: the record stays, marked settled, so the search stops at it rather
            // than offering to pay again, and discarding it charges nothing more.
            pending.settled = true
            try? services.catalog.addPending(pending)
            throw .modelUnusable(error.description)
        }
        let entry = try catalog(
            provenance: .generated(
                service: generator.service, model: "v3.1-20260211", requestID: pending.taskID,
                cost: pending.chargedCost ?? generated.cost, at: now()),
            working: prepared.working, full: prepared.full, frontTurn: generated.frontTurnDegrees,
            identifiers: pending.identifiers.compactMap(ProductIdentifier.init(key:)), name: pending.name,
            maker: pending.maker, productURL: pending.productURL, modelHand: pending.photoHand,
            generationInput: pending.input, withPageDetails: isThisProducts(pending))
        services.catalog.forgetPending(pending)
        // The entry holds the edited photo it was made from, so the edit's own record has done its work.
        if let edit = pending.input?.edit?.requestID,
            services.catalog.storedPending(taskID: edit)?.isPhotoEdit == true
        {
            try? services.catalog.removePending(taskID: edit)
        }
        return entry
    }

    /// Downloads a library's model the owner accepted and catalogs it.
    public func acceptLibrary(_ offer: LibraryOffer, progress: @escaping @Sendable (String) -> Void = { _ in })
        async throws(ListingFailure) -> CatalogEntry
    {
        guard let library = services.library else { throw .modelUnusable("No model library is available.") }
        progress("Downloading the library's model…")
        let file: URL
        do {
            file = try await library.download(offer, into: workFolder.appending(path: "library"))
        } catch {
            throw .modelUnusable(error.description)
        }
        let prepared: PreparedModelFile
        do {
            prepared = try await services.preparer.prepare(
                file: file, workFolder: workFolder.appending(path: "library-levels"))
        } catch {
            throw .modelUnusable(error.description)
        }
        return try catalog(
            provenance: .libraryModel(
                library: offer.library, itemID: offer.itemID, license: offer.license, url: offer.url),
            working: prepared.working, full: prepared.full, frontTurn: 0)
    }

    // MARK: Cataloging

    private var priceSighting: PriceSighting? {
        guard let price = review?.proposal.price?.money ?? review?.listing.price?.value else { return nil }
        return PriceSighting(price: price, seenAt: now(), pageURL: review?.listing.productURL ?? pageAddress)
    }

    /// Adds a model to the catalog. Without `withPageDetails` the entry takes no size, price, photos or selection from
    /// the page read, which may show another variant than the model's (decision 1614).
    private func catalog(
        provenance: CatalogProvenance, working: URL, full: URL?, frontTurn: Double,
        identifiers givenIdentifiers: [ProductIdentifier]? = nil, name givenName: String? = nil,
        maker givenMaker: String? = nil, productURL givenURL: String? = nil, modelHand: Handedness? = nil,
        generationInput: GenerationInput? = nil, withPageDetails: Bool = true
    ) throws(ListingFailure) -> CatalogEntry {
        let proposal = review?.proposal
        let details = withPageDetails ? review?.listing : nil
        var dimensions: ItemSize?
        if withPageDetails, let width = proposal?.width?.meters, let depth = proposal?.depth?.meters,
            let height = proposal?.height?.meters
        {
            dimensions = ItemSize(width: width, depth: depth, height: height)
        }
        let draft = CatalogEntryDraft(
            identifiers: givenIdentifiers ?? identifiers, name: givenName ?? productName,
            maker: givenMaker ?? proposal?.maker ?? review?.listing.maker, dimensions: dimensions,
            price: withPageDetails ? priceSighting : nil,
            productURL: givenURL ?? review?.listing.productURL ?? pageAddress,
            photoURLs: (details?.photos ?? []).map(\.absoluteString), provenance: provenance,
            frontTurnDegrees: frontTurn, selection: details?.selection, modelHand: modelHand,
            generationInput: generationInput)
        do {
            let entry = try services.catalog.add(draft, workingModel: working, fullModel: full, photos: [])
            entriesKnown?.insert(entry.id)
            return entry
        } catch {
            throw .catalog(error.description)
        }
    }
}
