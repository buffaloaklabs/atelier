import AtelierCore
import Foundation

/// Where catalog entries are kept: the local catalog now, a hosted one beside it later (decision 430). Every lookup
/// matches any of an entry's identifiers.
public protocol ProductCatalogStoring: Sendable {
    /// The entry holding any of `identifiers`; `nil` when none does.
    func entry(matching identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry?
    /// An entry from the same page that is not known to be the same product, for the owner to use or pass.
    func entry(fromSamePageAs identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry?
    /// Every entry that reads, in ID order.
    func entries() throws(CatalogError) -> [CatalogEntry]
    /// A new entry with its models and photos copied in.
    func add(_ draft: CatalogEntryDraft, workingModel: URL, fullModel: URL?, photos: [URL]) throws(CatalogError)
        -> CatalogEntry
    /// Merges `identifiers` into entry `id` and appends `price` when it differs from the latest one seen.
    func record(identifiers: [ProductIdentifier], price: PriceSighting?, in id: String) throws(CatalogError)
        -> CatalogEntry
    /// The owner's confirmed turn and the outline traced in the turned frame.
    func setFront(turn: Double, outline: [Vec2]?, bounds: OutlineBounds?, of id: String) throws(CatalogError)
    func modelURL(for entry: CatalogEntry) -> URL?
    func fullModelURL(for entry: CatalogEntry) -> URL?
    /// The entry's photo files that are present, in order; the first is its main photo (decision 1062).
    func photoURLs(for entry: CatalogEntry) -> [URL]
    /// Records a paid generation submitted but not yet downloaded.
    func addPending(_ pending: PendingGeneration) throws(CatalogError)
    /// The pending generation for any of `identifiers` that has not expired by `now`; expired ones are removed.
    func pending(matching identifiers: [ProductIdentifier], now: Date) throws(CatalogError) -> PendingGeneration?
    func removePending(taskID: String) throws(CatalogError)
    /// The retextures of entry `entryID` paid for and not yet downloaded, not expired by `now` (decision 568).
    func pendingRetextures(of entryID: String, now: Date) throws(CatalogError) -> [PendingGeneration]
    /// Every pending generation, retexture and photo's edit that reads and has not expired by `now`. A launch resumes
    /// the generations (decision 613).
    func pendingGenerations(now: Date) -> [PendingGeneration]
    /// Keeps a prepared photo or an edit's original, `file`, whose bytes' SHA-256 is `sha256`, until the last
    /// pending record naming it is removed: `catalog/pending/inputs/<sha256>.png` (decision 1331). Refuses a
    /// digest that is not 64 lowercase hexadecimal characters, so the name cannot leave `inputs/`.
    func keepInput(_ file: URL, sha256: String) throws(CatalogError)
    /// The kept prepared photo whose SHA-256 is `sha256`; `nil` when none is kept.
    func input(sha256: String) -> URL?
}

extension ProductCatalogStoring {
    /// The pending record of task `taskID` as it is stored now, expired or not; `nil` when there is none.
    public func storedPending(taskID: String) -> PendingGeneration? {
        pendingGenerations(now: .distantPast).first { $0.taskID == taskID }
    }

    /// Removes `pending`'s record, and the one written before its task had an ID, if it is still there.
    public func forgetPending(_ pending: PendingGeneration) {
        try? removePending(taskID: pending.taskID)
        if let id = pending.ledgerReservationID {
            try? removePending(taskID: "unconfirmed-\(id.uuidString.lowercased())")
        }
    }
}

/// What a new catalog entry is made from; the store assigns the ID, the files and the dates.
public struct CatalogEntryDraft: Sendable, Equatable {
    public var identifiers: [ProductIdentifier]
    public var name: String
    public var maker: String?
    public var dimensions: ItemSize?
    public var price: PriceSighting?
    public var productURL: String
    public var photoURLs: [String]
    public var provenance: CatalogProvenance
    public var frontTurnDegrees: Double
    public var planOutline: [Vec2]?
    public var outlineBounds: OutlineBounds?
    /// The variant chosen on the page (decision 542).
    public var selection: ProductSelection?
    /// The hand the model shows, when the photo it was generated from named one (decision 543).
    public var modelHand: Handedness?
    /// How the photo the model was generated from was prepared, when it was; the store copies the kept image named by
    /// its `preparedSHA256` into the entry (decision 1331).
    public var generationInput: GenerationInput?

    public init(
        identifiers: [ProductIdentifier], name: String, maker: String? = nil, dimensions: ItemSize? = nil,
        price: PriceSighting? = nil, productURL: String, photoURLs: [String] = [], provenance: CatalogProvenance,
        frontTurnDegrees: Double = 0, planOutline: [Vec2]? = nil, outlineBounds: OutlineBounds? = nil,
        selection: ProductSelection? = nil, modelHand: Handedness? = nil, generationInput: GenerationInput? = nil
    ) {
        self.identifiers = identifiers
        self.name = name
        self.maker = maker
        self.dimensions = dimensions
        self.price = price
        self.productURL = productURL
        self.photoURLs = photoURLs
        self.provenance = provenance
        self.frontTurnDegrees = frontTurnDegrees
        self.planOutline = planOutline
        self.outlineBounds = outlineBounds
        self.selection = selection
        self.modelHand = modelHand
        self.generationInput = generationInput
    }
}

/// Why the catalog could not be read or written.
public enum CatalogError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case newerVersion(path: String)
    case invalid(String)
    case writeFailed(path: String, reason: String)
    case notAModel(path: String, reason: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "The catalog could not read \(path): \(reason)"
        case .newerVersion(let path): "\(path) was written by a newer Drawing Room."
        case .invalid(let reason): "The catalog entry is not valid: \(reason)"
        case .writeFailed(let path, let reason): "The catalog could not write \(path): \(reason)"
        case .notAModel(let path, let reason): "\(path) is not a model the catalog takes: \(reason)"
        }
    }
}
