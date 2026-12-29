import AtelierCore
import Foundation

/// A value Core read from a page, with the text it read it from.
public struct ReadValue<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var value: Value
    public var quote: String

    public init(value: Value, quote: String) {
        self.value = value
        self.quote = quote
    }
}

/// A product's dimensions as Core read them from the page: meters, each with its quote.
public struct StructuredDimensions: Codable, Sendable, Equatable {
    public var width: ReadValue<Double>?
    public var depth: ReadValue<Double>?
    public var height: ReadValue<Double>?

    public init(width: ReadValue<Double>? = nil, depth: ReadValue<Double>? = nil, height: ReadValue<Double>? = nil) {
        self.width = width
        self.depth = depth
        self.height = height
    }

    /// All three, when the page gave all three.
    public var size: ItemSize? {
        guard let width, let depth, let height else { return nil }
        return ItemSize(width: width.value, depth: depth.value, height: height.value)
    }
}

/// A plan size a page lists without naming its axes (`24" x 36"`): its two lengths in meters, in the page's order, and
/// the line read (decision 1091). Which is the width is not known, so it fills no lettered dimension; a rug, matched
/// either way round, may take it as its size.
public struct ListedFootprint: Codable, Sendable, Equatable {
    public var first: Double
    public var second: Double
    public var quote: String
    /// A round rug's size, its diameter as both lengths (decision 2025).
    public var isRound: Bool?

    public init(first: Double, second: Double, quote: String, isRound: Bool? = nil) {
        self.isRound = isRound
        self.first = first
        self.second = second
        self.quote = quote
    }

    public var longer: Double { max(first, second) }
    public var shorter: Double { min(first, second) }

    /// Both lengths within a millimeter of `other`'s, in either order, and the same shape.
    public func isSameSize(as other: ListedFootprint) -> Bool {
        (isRound == true) == (other.isRound == true) && abs(longer - other.longer) < 0.001
            && abs(shorter - other.shorter) < 0.001
    }
}

/// One variant of a page's `ProductGroup` that gives a size (decision 1143): its own lettered width, depth and height,
/// or, without them, a plan size in its name, whose width is not known; with its name, price and page when given.
public struct ListedVariantSize: Codable, Sendable, Equatable {
    public var width: Double?
    public var depth: Double?
    public var height: Double?
    /// A plan size in the variant's name (`9'3" X 13'`, `7'10" Round`), read only when it gives no lettered size.
    public var plan: ListedFootprint?
    public var isRound: Bool?
    public var name: String?
    public var price: Money?
    public var url: String?

    public init(
        width: Double? = nil, depth: Double? = nil, height: Double? = nil, plan: ListedFootprint? = nil,
        isRound: Bool? = nil, name: String? = nil, price: Money? = nil, url: String? = nil
    ) {
        self.width = width
        self.depth = depth
        self.height = height
        self.plan = plan
        self.isRound = isRound
        self.name = name
        self.price = price
        self.url = url
    }
}

/// A 3D model a product page links to.
public struct PageModelLink: Codable, Sendable, Equatable, Hashable {
    public enum Format: String, Codable, Sendable {
        case usdz, glb
    }

    public enum Source: String, Codable, Sendable {
        /// `<a rel="ar" href="….usdz">`, AR Quick Look's link.
        case arLink
        /// A `<model-viewer>` element's `ios-src` (USDZ) or `src` (GLB).
        case modelViewer
        /// A JSON-LD `3DModel`'s `encoding`.
        case jsonLD3DModel
        /// IKEA's 3D viewer's model for the product, asked of IKEA's viewer service when the page lists none
        /// (`IKEAViewerModel`, decision 597).
        case ikeaViewer
        /// A model file the page downloaded itself, read from its network log: a viewer that fetches its model only
        /// when opened, often once the hidden view clicked its 3D button (decision 800).
        case loadedByPage
        /// The AR model of the page's Cylindo viewer, at the address Cylindo's own viewer asks for it
        /// (`CylindoViewerModel`, decision 857).
        case cylindoViewer
    }

    public var url: String
    public var format: Format
    public var source: Source

    public init(url: String, format: Format, source: Source) {
        self.url = url
        self.format = format
        self.source = source
    }
}

/// A product page read: what Core found in its record, its links and its text (decision 434).
public struct ProductListing: Codable, Sendable, Equatable {
    public var name: String?
    public var maker: String?
    /// Strongest first.
    public var identifiers: [ProductIdentifier]
    public var dimensions: StructuredDimensions
    public var price: ReadValue<Money>?
    public var pageModels: [PageModelLink]
    /// Product photos first, then the page's Open Graph images, then its large images; at most `maximumPhotos`.
    public var photos: [URL]
    /// The canonical URL, else the page's final URL.
    public var productURL: String
    public var visibleText: String
    /// What was skipped and why, as sentences.
    public var notes: [String]
    /// The variant the person chose on the page, when the page says (decision 542); `nil` in listings read before it.
    public var selection: ProductSelection?
    /// What the page says of each kept photo, keyed by its absolute URL: its alt text, its caption and its file name,
    /// joined by " | " (decision 542). `nil` in listings read before it.
    public var photoTexts: [String: String]?
    /// The page's swatch images of the selection's fabric: square, inside a control or not among the photos, their alt
    /// text or file name naming the fabric (decision 542). `nil` in listings read before it.
    public var swatches: [URL]?
    /// The swatch's width as the page states it ("Swatch size: 4\" x 4\""), in meters (decision 547); `nil` when it
    /// does not.
    public var swatchMeters: Double?

    /// Every distinct unlettered plan size the page lists, one to a line, as a rug's or mat's variants are (decision
    /// 1091); `nil` when it lists none, and in listings read before it.
    public var footprints: [ListedFootprint]?
    /// The listed plan size the page is read as: the one its selection names, else the only one; `nil` when several are
    /// listed and none is chosen.
    public var footprint: ListedFootprint?
    /// Each variant of the page's `ProductGroup` that gives a size, in the page's order (decision 1143); `nil` when none
    /// does, and in listings read before it.
    public var variantSizes: [ListedVariantSize]?
    /// The lines of the page's details sections, then one `name: value` line for each JSON-LD `additionalProperty` of
    /// its product record, each trimmed, as wall art's size is read from them (decision 1197); `nil` when the page has
    /// none, and in listings read before it.
    public var detailLines: [String]?

    /// The most photos kept: 24.
    public static let maximumPhotos = 24

    public init(
        name: String? = nil, maker: String? = nil, identifiers: [ProductIdentifier] = [],
        dimensions: StructuredDimensions = StructuredDimensions(), price: ReadValue<Money>? = nil,
        pageModels: [PageModelLink] = [], photos: [URL] = [], productURL: String, visibleText: String = "",
        notes: [String] = [], selection: ProductSelection? = nil, photoTexts: [String: String]? = nil,
        swatches: [URL]? = nil, swatchMeters: Double? = nil, footprints: [ListedFootprint]? = nil,
        footprint: ListedFootprint? = nil, variantSizes: [ListedVariantSize]? = nil, detailLines: [String]? = nil
    ) {
        self.detailLines = detailLines
        self.variantSizes = variantSizes
        self.footprints = footprints
        self.footprint = footprint
        self.swatchMeters = swatchMeters
        self.name = name
        self.maker = maker
        self.identifiers = identifiers
        self.dimensions = dimensions
        self.price = price
        self.pageModels = pageModels
        self.photos = photos
        self.productURL = productURL
        self.visibleText = visibleText
        self.notes = notes
        self.selection = selection
        self.photoTexts = photoTexts
        self.swatches = swatches
    }
}
