import Foundation

/// One Amazon Berkeley Objects listing as the suggestions bake-off reads it (decision 780): the fields a style judge
/// and the owner look at, Core's reading of its size, and where its main image is. Read only by the bake-off, from
/// `ATELIER_DATA_DIR/datasets/abo/`; never written to git, the studio or a suggestion index. It has no field for
/// ABO's `3dmodel_id`.
public struct BakeoffListing: Codable, Sendable, Equatable {
    /// ABO's `item_id`, an ASIN.
    public var itemID: String
    public var name: String?
    public var brand: String?
    /// ABO's `product_type` values, such as `SOFA`.
    public var productTypes: [String]
    /// ABO's `style` values as written, in English.
    public var styles: [String]
    public var materials: [String]
    public var colors: [String]
    public var keywords: [String]
    public var bulletPoints: [String]
    /// Core's reading of `item_dimensions`, or nil when it has none.
    public var size: BakeoffSize?
    public var mainImageID: String?
    /// The main image's path relative to the images' `small/` folder, set only when the file is there.
    public var photoPath: String?

    public init(
        itemID: String, name: String? = nil, brand: String? = nil, productTypes: [String] = [], styles: [String] = [],
        materials: [String] = [], colors: [String] = [], keywords: [String] = [], bulletPoints: [String] = [],
        size: BakeoffSize? = nil, mainImageID: String? = nil, photoPath: String? = nil
    ) {
        self.itemID = itemID
        self.name = name
        self.brand = brand
        self.productTypes = productTypes
        self.styles = styles
        self.materials = materials
        self.colors = colors
        self.keywords = keywords
        self.bulletPoints = bulletPoints
        self.size = size
        self.mainImageID = mainImageID
        self.photoPath = photoPath
    }

    /// Whether the bake-off can sample it: a photo and a parseable size. The kind is the sample's to check.
    public var hasPhotoAndSize: Bool {
        photoPath != nil && size?.isParseable == true
    }
}

/// A listing's size in meters, each axis read by Core from ABO's `item_dimensions` (`width`, `length` as depth,
/// `height`), nil where the unit is unknown or the value is outside (0, 6] m.
public struct BakeoffSize: Codable, Sendable, Equatable {
    public var width: Double?
    public var depth: Double?
    public var height: Double?

    public init(width: Double?, depth: Double?, height: Double?) {
        self.width = width
        self.depth = depth
        self.height = height
    }

    /// Width and depth both known: what a plan's footprint needs.
    public var isParseable: Bool { width != nil && depth != nil }
}
