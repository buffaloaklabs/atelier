import Foundation

/// `ATELIER_DATA_DIR/catalog/<id>/entry.json`: one product in the local model catalog, its identifiers, what its page
/// said and where its model came from (decision 430). Shared across houses; a house's piece names it by
/// `Piece.catalogEntryID` and keeps its own copy of the model.
///
/// The models in the entry's folder keep the frame they came in (after conversion and simplification): `model.usdz`
/// is the working model, `model.full.usdz` the full-detail one when there is one. `frontTurnDegrees` is the turn about
/// +y that brings the model's front to +z, and `planOutline` is traced in that turned frame, centered on
/// `outlineBounds`. A house copy is written turned, centered, floored and scaled to the piece's size.
public struct CatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = 2
    /// The version of an entry with no product page, a model made from the owner's own photo (decision 2102); every other
    /// entry is still written at 1, so an older build reads it.
    public static let photoSchemaVersion = 2
    /// 1 to 80 characters of `[a-z0-9-]`; never changes once made.
    public static let idPattern = "^[a-z0-9-]{1,80}$"
    /// The only name the working model may have.
    public static let modelFileName = "model.usdz"
    /// The only name the full-detail model may have.
    public static let fullModelFileName = "model.full.usdz"
    /// The folder the product photos are kept in.
    public static let photosFolder = "photos"

    public var schemaVersion: Int
    public var id: String
    /// `ProductIdentifier` keys, strongest first.
    public var identifiers: [String]
    public var name: String
    public var maker: String?
    /// Meters, as the page gave them.
    public var dimensions: ItemSize?
    /// Every distinct price seen, oldest first.
    public var prices: [PriceSighting]
    /// The product's page; empty only for a model made from the owner's own photo (decision 2102).
    public var productURL: String
    public var photoURLs: [String]
    /// `photos/<n>.<ext>`, relative to the entry's folder.
    public var photoFiles: [String]
    public var provenance: CatalogProvenance
    public var modelFile: String?
    public var fullModelFile: String?
    /// Degrees in [0, 360): the turn about +y, counterclockwise as seen from above, that brings the model's front to +z.
    public var frontTurnDegrees: Double
    /// The model's silhouette from above, traced in the turned frame and centered on `outlineBounds`.
    public var planOutline: [Vec2]?
    public var outlineBounds: OutlineBounds?
    /// The variant chosen on the page the entry was made from, when the page said (decision 541).
    public var selection: ProductSelection?
    /// The hand the entry's model shows, when known: a generated model's is its photo's (decision 541).
    public var modelHand: Handedness?
    /// How the photo the model was generated from was prepared, when it was (decision 1331); absent for a model from
    /// an untouched photo, and for every other provenance.
    public var generationInput: GenerationInput?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        schemaVersion: Int? = nil,
        id: String,
        identifiers: [String],
        name: String,
        maker: String? = nil,
        dimensions: ItemSize? = nil,
        prices: [PriceSighting] = [],
        productURL: String,
        photoURLs: [String] = [],
        photoFiles: [String] = [],
        provenance: CatalogProvenance,
        modelFile: String? = nil,
        fullModelFile: String? = nil,
        frontTurnDegrees: Double = 0,
        planOutline: [Vec2]? = nil,
        outlineBounds: OutlineBounds? = nil,
        selection: ProductSelection? = nil,
        modelHand: Handedness? = nil,
        generationInput: GenerationInput? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.schemaVersion = schemaVersion ?? (productURL.isEmpty ? CatalogEntry.photoSchemaVersion : 1)
        self.id = id
        self.identifiers = identifiers
        self.name = name
        self.maker = maker
        self.dimensions = dimensions
        self.prices = prices
        self.productURL = productURL
        self.photoURLs = photoURLs
        self.photoFiles = photoFiles
        self.provenance = provenance
        self.modelFile = modelFile
        self.fullModelFile = fullModelFile
        self.frontTurnDegrees = frontTurnDegrees
        self.planOutline = planOutline
        self.outlineBounds = outlineBounds
        self.selection = selection
        self.modelHand = modelHand
        self.generationInput = generationInput
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The identifiers as values, strongest first; keys that do not read are left out.
    public var productIdentifiers: [ProductIdentifier] {
        identifiers.compactMap(ProductIdentifier.init(key:)).sorted()
    }

    /// The latest price seen, if any.
    public var latestPrice: PriceSighting? { prices.last }

    /// An entry's ID: `Slug` of "maker name" cut to 60 characters, then `-` and the first 10 hexadecimal characters of
    /// the SHA-256 of the first identifier's key, at most 71 characters in all.
    public static func makeID(name: String, maker: String?, firstIdentifier: ProductIdentifier) -> String {
        let words = [maker, name].compactMap { $0 }.joined(separator: " ")
        var stem = String(Slug.base(of: words, fallback: "product").prefix(60))
        while stem.hasSuffix("-") { stem.removeLast() }
        let hash = SHA256Digest.hex(of: Data(firstIdentifier.key.utf8)).prefix(10)
        return "\(stem)-\(hash)"
    }

    /// Whether `id` matches `idPattern`.
    public static func isValidID(_ id: String) -> Bool {
        HouseManifest.isValidSlug(id)
    }

    /// This entry checked: every problem reported with a JSON Pointer path.
    public func validated() throws(ValidationError) -> CatalogEntry {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: CatalogEntry.currentSchemaVersion)
        if !CatalogEntry.isValidID(id) {
            issues.add("/id", "is '\(id)', not 1 to 80 characters of a to z, 0 to 9 and '-'")
        }
        if identifiers.isEmpty {
            issues.add("/identifiers", "is empty; an entry needs at least one product identifier")
        }
        for (index, key) in identifiers.enumerated() where ProductIdentifier(key: key) == nil {
            issues.add("/identifiers/\(index)", "is '\(key)', not a product identifier's key")
        }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.add("/name", "is empty")
        }
        if let dimensions {
            issues.checkPositive(dimensions.width, at: "/dimensions/width")
            issues.checkPositive(dimensions.depth, at: "/dimensions/depth")
            issues.checkPositive(dimensions.height, at: "/dimensions/height")
        }
        if productURL.isEmpty {
            if !productIdentifiers.contains(where: { $0.photoSHA256 != nil }) {
                issues.add("/productURL", "is empty; only a model made from the owner's photo has no page")
            } else if schemaVersion < CatalogEntry.photoSchemaVersion {
                issues.add("/schemaVersion", "is \(schemaVersion); an entry with no page needs version 2")
            }
        } else if !Piece.isWebAddress(productURL) {
            issues.add("/productURL", "is '\(productURL)', not an http or https address with a host")
        }
        for (index, url) in photoURLs.enumerated() where !Piece.isWebAddress(url) {
            issues.add("/photoURLs/\(index)", "is '\(url)', not an http or https address with a host")
        }
        for (index, price) in prices.enumerated() {
            if !Money.isCurrencyCode(price.price.currency) {
                issues.add(
                    "/prices/\(index)/price/currency", "is '\(price.price.currency)', not three uppercase letters")
            }
            if price.price.amount <= 0 { issues.add("/prices/\(index)/price/amount", "is not above zero") }
        }
        for (index, file) in photoFiles.enumerated() {
            let parts = file.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count != 2 || parts[0] != Substring(CatalogEntry.photosFolder) || parts[1].isEmpty
                || parts[1] == ".." || parts[1] == "." || file.contains("\\")
            {
                issues.add("/photoFiles/\(index)", "is '\(file)', not a file directly under photos/")
            }
        }
        if let modelFile, modelFile != CatalogEntry.modelFileName {
            issues.add(
                "/modelFile", "is '\(modelFile)'; an entry's model must be named '\(CatalogEntry.modelFileName)'")
        }
        if let fullModelFile {
            if fullModelFile != CatalogEntry.fullModelFileName {
                issues.add(
                    "/fullModelFile",
                    "is '\(fullModelFile)'; an entry's full-detail model must be named "
                        + "'\(CatalogEntry.fullModelFileName)'")
            } else if modelFile == nil {
                issues.add("/fullModelFile", "is set, but the entry has no model")
            }
        }
        selection?.check(at: "/selection", into: &issues)
        for issue in generationInput?.issues(at: "/generationInput") ?? [] { issues.add(issue.path, issue.problem) }
        if !frontTurnDegrees.isFinite || frontTurnDegrees < 0 || frontTurnDegrees >= 360 {
            issues.add("/frontTurnDegrees", "is \(frontTurnDegrees), not in [0, 360)")
        }
        if let planOutline {
            if let outlineBounds {
                let size = ItemSize(
                    width: outlineBounds.max.x - outlineBounds.min.x, depth: outlineBounds.max.z - outlineBounds.min.z,
                    height: 1)
                for problem in Piece.outlineProblems(planOutline, size: size) {
                    issues.add("/planOutline", problem)
                }
            } else {
                issues.add("/outlineBounds", "is missing; an outline needs its bounds")
            }
        }
        if let outlineBounds,
            !(outlineBounds.min.isFinite && outlineBounds.max.isFinite && outlineBounds.max.x > outlineBounds.min.x
                && outlineBounds.max.z > outlineBounds.min.z)
        {
            issues.add("/outlineBounds", "is not a box with its maximum above its minimum")
        }
        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }
}

/// The box, seen from above, that a catalog entry's outline was traced in: meters in the model's turned frame.
public struct OutlineBounds: Codable, Sendable, Equatable {
    public var min: Vec2
    public var max: Vec2

    public init(min: Vec2, max: Vec2) {
        self.min = min
        self.max = max
    }
}

/// Where a catalog entry's model came from (decision 430).
public enum CatalogProvenance: Sendable, Equatable {
    /// The product page's own AR or 3D model, at `url`.
    case pageModel(url: String)
    /// An object library's model of the same product, with its license.
    case libraryModel(library: String, itemID: String, license: String, url: String)
    /// Generated from a product photo by a paid service.
    case generated(service: String, model: String, requestID: String, cost: Money, at: Date)
    /// Reserved for the owner's own scans; nothing writes it, and none is shared without the owner's choice.
    case ownerScan

    /// One word for a list: `page`, `library`, `generated` or `scan`.
    public var word: String {
        switch self {
        case .pageModel: "page"
        case .libraryModel: "library"
        case .generated: "generated"
        case .ownerScan: "scan"
        }
    }
}

extension CatalogProvenance: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, url, library, itemID, license, service, model, requestID, cost, at
    }

    enum Tag: String, Codable, CaseIterable {
        case pageModel, libraryModel, generated, ownerScan
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .pageModel: self = .pageModel(url: try container.decode(String.self, forKey: .url))
        case .libraryModel:
            self = .libraryModel(
                library: try container.decode(String.self, forKey: .library),
                itemID: try container.decode(String.self, forKey: .itemID),
                license: try container.decode(String.self, forKey: .license),
                url: try container.decode(String.self, forKey: .url))
        case .generated:
            self = .generated(
                service: try container.decode(String.self, forKey: .service),
                model: try container.decode(String.self, forKey: .model),
                requestID: try container.decode(String.self, forKey: .requestID),
                cost: try container.decode(Money.self, forKey: .cost),
                at: try container.decode(Date.self, forKey: .at))
        case .ownerScan: self = .ownerScan
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pageModel(let url):
            try container.encode(Tag.pageModel, forKey: .type)
            try container.encode(url, forKey: .url)
        case .libraryModel(let library, let itemID, let license, let url):
            try container.encode(Tag.libraryModel, forKey: .type)
            try container.encode(library, forKey: .library)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(license, forKey: .license)
            try container.encode(url, forKey: .url)
        case .generated(let service, let model, let requestID, let cost, let at):
            try container.encode(Tag.generated, forKey: .type)
            try container.encode(service, forKey: .service)
            try container.encode(model, forKey: .model)
            try container.encode(requestID, forKey: .requestID)
            try container.encode(cost, forKey: .cost)
            try container.encode(at, forKey: .at)
        case .ownerScan:
            try container.encode(Tag.ownerScan, forKey: .type)
        }
    }
}
