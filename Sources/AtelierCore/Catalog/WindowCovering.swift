import Foundation

/// What covers a window or a glazed door (decision 880). `none` records that it has, or should have, nothing.
public enum CoveringType: String, Codable, Sendable, CaseIterable {
    case honeycomb
    case roller
    case woodBlind
    case sheerBlind
    /// A roller of two layers with solid and sheer bands, also sold as day and night or dual shades (decision 2135).
    case zebra
    /// Vanes that hang from a rail and turn (decision 2138).
    case vertical
    /// Flat cloth panels that slide one behind another (decision 2138).
    case panel
    case roman
    case drapery
    case none

    /// Whether the type came after the first ones, so that a build older than it refuses what holds one (decisions 2135
    /// and 2138). A designer is not offered one, and a headset is sent a roller in its place.
    public var isLater: Bool {
        switch self {
        case .zebra, .vertical, .panel: true
        case .honeycomb, .roller, .woodBlind, .sheerBlind, .roman, .drapery, .none: false
        }
    }

    /// The color a covering of this type is drawn in when it records none (decision 880). Made-up, approximate
    /// starting values, changeable: a warm white for the fabric shades, a mid wood for a wood blind, a pale gray for a
    /// sheer blind, an off-white linen for a drapery. The studio's chips and the exporter read this one table.
    public var defaultColor: LabColor {
        switch self {
        case .honeycomb: LabColor(l: 93, a: 0, b: 4)
        case .roller: LabColor(l: 90, a: 0, b: 3)
        case .woodBlind: LabColor(l: 55, a: 10, b: 28)
        case .sheerBlind: LabColor(l: 88, a: 0, b: 2)
        case .zebra: LabColor(l: 90, a: 0, b: 3)
        case .vertical, .panel: LabColor(l: 90, a: 0, b: 3)
        case .roman: LabColor(l: 88, a: 1, b: 8)
        case .drapery: LabColor(l: 90, a: 1, b: 7)
        case .none: LabColor(l: 90, a: 0, b: 0)
        }
    }
}

/// How a covering is mounted: inside the window's frame, outside it on the wall, or on a door's glass.
public enum CoveringMount: String, Codable, Sendable, CaseIterable {
    case inside
    case outside
    case onDoor
}

/// How much light a covering lets through.
public enum CoveringOpacity: String, Codable, Sendable, CaseIterable {
    case sheer
    case lightFiltering
    case roomDarkening
    case blackout
}

/// How far a drapery falls.
public enum DraperyLength: String, Codable, Sendable, CaseIterable {
    /// To the window's sill.
    case sill
    /// Below the sill, to the bottom of the trim under it.
    case apron
    /// To the floor.
    case floor
}

/// A product from the owner's covering catalog taken onto a covering (decision 880): which catalog and entry, and the
/// entry's name as the catalog writes it. A label: nothing reads the catalog through it but the studio, to show the
/// entry.
public struct CoveringProduct: Codable, Sendable, Equatable {
    public var catalogID: String
    public var entryID: String
    public var name: String

    public init(catalogID: String, entryID: String, name: String) {
        self.catalogID = catalogID
        self.entryID = entryID
        self.name = name
    }
}

/// What covers a window or a glazed door (decision 880): its type, mount, opacity, material in plain words, color in
/// CIELAB under D65 (absent means the type's default), a plain description, a drapery's length, a product taken from
/// the owner's catalog, and where it came from. No rule, solver or plan reads one; the USDZ export and the studio do.
/// The designer's prompt does when asked to propose coverings (decision 892), and the designer's and critic's as
/// `AppearanceNotes`, when asked (decision 1266).
public struct WindowCovering: Codable, Sendable, Equatable {
    public var type: CoveringType
    public var mount: CoveringMount?
    public var opacity: CoveringOpacity?
    /// Plain words: "linen", "basswood", "screen". A label, at most `maximumMaterialLength` characters.
    public var material: String?
    /// The color of record, stored as given. Absent means `type.defaultColor`.
    public var color: LabColor?
    /// The plain-words description: "warm white linen drapery, floor length". At most `maximumDescriptionLength`.
    public var description: String?
    /// A drapery's length; refused on any other type.
    public var length: DraperyLength?
    public var product: CoveringProduct?
    /// The cloth or wood it is drawn in, in place of its flat color (decision 2130). Refused on `none`.
    public var texture: CoveringTexture?
    /// How it is made (decision 2130). Refused on `none`.
    public var construction: CoveringConstruction?
    /// Typed (`lab`, `hex`, `photo`), imported (`imported(from: .houseProject, value:)`) or `designer`.
    public var source: FinishSource

    /// The longest `material` or product name, after trimming.
    public static let maximumMaterialLength = 100
    /// The longest `description`, after trimming.
    public static let maximumDescriptionLength = 300

    public init(
        type: CoveringType, mount: CoveringMount? = nil, opacity: CoveringOpacity? = nil, material: String? = nil,
        color: LabColor? = nil, description: String? = nil, length: DraperyLength? = nil,
        product: CoveringProduct? = nil, texture: CoveringTexture? = nil, construction: CoveringConstruction? = nil,
        source: FinishSource
    ) {
        self.type = type
        self.mount = mount
        self.opacity = opacity
        self.material = material
        self.color = color
        self.description = description
        self.length = length
        self.product = product
        self.texture = texture
        self.construction = construction
        self.source = source
    }

    /// The color the covering is drawn in: its own, else its type's default.
    public var shownColor: LabColor { color ?? type.defaultColor }

    /// Problems with the covering, each with its JSON Pointer path under `path`: texts empty or too long, a length on
    /// a type other than drapery, a color `LabColor` refuses, and an image source, which a covering cannot have.
    func check(at path: String, into issues: inout IssueList) {
        if let material {
            Self.checkText(material, limit: Self.maximumMaterialLength, at: "\(path)/material", into: &issues)
        }
        color?.check(at: "\(path)/color", into: &issues)
        if let description {
            Self.checkText(
                description, limit: Self.maximumDescriptionLength, at: "\(path)/description", into: &issues)
        }
        if length != nil && type != .drapery {
            issues.add("\(path)/length", "is set on a \(type.rawValue); only a drapery has a length")
        }
        if let product {
            if product.catalogID.isEmpty { issues.add("\(path)/product/catalogID", "is empty") }
            if product.entryID.isEmpty { issues.add("\(path)/product/entryID", "is empty") }
            Self.checkText(
                product.name, limit: Self.maximumMaterialLength, at: "\(path)/product/name", into: &issues)
        }
        texture?.check(at: "\(path)/texture", into: &issues)
        construction?.check(at: "\(path)/construction", into: &issues)
        if type == .none {
            if texture != nil { issues.add("\(path)/texture", "is set on none, which draws nothing") }
            if construction != nil { issues.add("\(path)/construction", "is set on none, which draws nothing") }
        }
        switch source {
        case .image: issues.add("\(path)/source", "is image; a covering's image is its texture")
        case .imported(_, let value):
            Self.checkText(value, limit: Self.maximumMaterialLength, at: "\(path)/source/value", into: &issues)
        case .lab, .hex, .photo, .designer: break
        }
    }

    static func checkText(_ text: String, limit: Int, at path: String, into issues: inout IssueList) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            issues.add(path, "is empty")
        } else if trimmed.count > limit {
            issues.add(path, "is \(trimmed.count) characters, more than \(limit)")
        }
    }
}
