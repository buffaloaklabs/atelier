import Foundation

/// What a floor or wall is made of (decision 760). Any kind may finish any surface.
public enum SurfaceKind: String, Codable, Sendable, CaseIterable {
    case paint
    case wood
    case tile
    case carpet
    case concrete
    case other

    /// The color a finish of this kind is drawn in when it records none (decision 760). Made-up, approximate
    /// starting values, changeable: paint and other are today's export colors (`AtelierUSD`'s `Palette.wall` and
    /// `Palette.floor`, linear (0.92, 0.91, 0.88) and (0.76, 0.71, 0.64), gamma-encoded and converted through
    /// `LabColor(red:green:blue:)`, rounded to one decimal), wood a mid oak, tile a light gray, carpet a warm beige
    /// and concrete a mid gray. The studio's chips and the exporter read this one table.
    public var defaultColor: LabColor {
        switch self {
        case .paint: LabColor(l: 96.4, a: -0.2, b: 1.9)
        case .wood: LabColor(l: 62, a: 8, b: 28)
        case .tile: LabColor(l: 82, a: 0, b: 2)
        case .carpet: LabColor(l: 72, a: 4, b: 14)
        case .concrete: LabColor(l: 60, a: 0, b: 2)
        case .other: LabColor(l: 87.8, a: 0.6, b: 5.7)
        }
    }

    /// How rough a surface of this kind is drawn (decisions 764 and 840): made-up starting values, changeable, one per
    /// kind, since the owner chooses no sheen. The export and the headset read this one table; a surface without a
    /// finish keeps roughness 1.
    public var roughness: Double {
        switch self {
        case .paint: 0.9
        case .wood: 0.6
        case .tile: 0.4
        case .carpet: 1.0
        case .concrete: 0.8
        case .other: 1.0
        }
    }
}

/// Where a surface finish's data came from, recorded so no guessed color is shown as real.
public enum FinishSource: Sendable, Equatable {
    /// L*a*b* typed by a person, from a color meter for example.
    case lab
    /// Six hex digits typed by a person, converted to L*a*b*.
    case hex
    /// Sampled from a photo: approximate, since a photo carries the room's light and the camera's white balance.
    case photo
    /// Read from an import, with the source's own word for it ("Hardwood").
    case imported(from: ImportSource, value: String)
    /// Entered as an image with no color yet (decision 820): the finish is drawn as its image, and its kind's
    /// default color where the image is not drawn.
    case image
    /// Proposed by the designer: a window covering's (decision 880), or a layout's proposed finish (decision 1263).
    /// Never a finish of a room's, which records what is there.
    case designer
}

/// An import a surface finish may come from.
public enum ImportSource: String, Codable, Sendable, CaseIterable {
    case magicPlan
    /// The house project's window board (decision 880): a window covering read from its choices. Never a surface
    /// finish's.
    case houseProject
}

extension FinishSource: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, from, value
    }

    enum Tag: String, Codable, CaseIterable {
        case lab, hex, photo, imported, image, designer
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .lab: self = .lab
        case .hex: self = .hex
        case .photo: self = .photo
        case .image: self = .image
        case .designer: self = .designer
        case .imported:
            self = .imported(
                from: try container.decode(ImportSource.self, forKey: .from),
                value: try container.decode(String.self, forKey: .value))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .lab: try container.encode(Tag.lab, forKey: .type)
        case .hex: try container.encode(Tag.hex, forKey: .type)
        case .photo: try container.encode(Tag.photo, forKey: .type)
        case .image: try container.encode(Tag.image, forKey: .type)
        case .designer: try container.encode(Tag.designer, forKey: .type)
        case .imported(let from, let value):
            try container.encode(Tag.imported, forKey: .type)
            try container.encode(from, forKey: .from)
            try container.encode(value, forKey: .value)
        }
    }
}

/// What a floor or a wall is finished in (decision 760): its kind, its color in CIELAB under D65 as given (absent
/// means the kind's default), an optional light reflectance value, a label, and where the color came from. No rule,
/// solver or plan reads one; the USDZ export and the studio do, and a prompt only as `AppearanceNotes`, when asked
/// (decision 1266).
public struct SurfaceFinish: Codable, Sendable, Equatable {
    public var kind: SurfaceKind
    /// The color of record, stored as given. Absent means `kind.defaultColor`.
    public var color: LabColor?
    /// Light reflectance value, 0 to 100, as the owner types it from a paint maker's page. Stored and shown only.
    public var lrv: Double?
    /// The owner's or the source's words, a paint code included. A label only.
    public var name: String?
    public var source: FinishSource
    /// An image over the whole surface (decision 820), stretched, or repeated at its tile's real size: on a wall,
    /// through the room's or a proposal's `walls` entry or a wall's own, or on the floor (decision 1183). It covers the
    /// color, which is kept for when the image is removed.
    public var image: SurfaceImage?

    /// The longest `name` or imported value, after trimming.
    public static let maximumTextLength = 100

    public init(
        kind: SurfaceKind, color: LabColor? = nil, lrv: Double? = nil, name: String? = nil, source: FinishSource,
        image: SurfaceImage? = nil
    ) {
        self.kind = kind
        self.color = color
        self.lrv = lrv
        self.name = name
        self.source = source
        self.image = image
    }

    /// The color the finish is drawn in: its own, else its kind's default.
    public var shownColor: LabColor { color ?? kind.defaultColor }

    /// Whether the finish says what it looks like: it carries a color or an image. A kind alone does not, since its
    /// color would be the kind's made-up default; the headset paints only a proposal that does (decision 844).
    public var isPainted: Bool { color != nil || image != nil }

    /// Problems with the finish, each with its JSON Pointer path under `path`. `allowsDesigner` is true only for a
    /// layout's proposed finish, which may be the designer's (decision 1263).
    func check(at path: String, allowsDesigner: Bool = false, into issues: inout IssueList) {
        color?.check(at: "\(path)/color", into: &issues)
        if let lrv, !(lrv.isFinite && (0...100).contains(lrv)) {
            issues.add("\(path)/lrv", "is \(lrv), not from 0 to 100")
        }
        if let name { Self.checkText(name, at: "\(path)/name", into: &issues) }
        if case .imported(_, let value) = source { Self.checkText(value, at: "\(path)/source/value", into: &issues) }
        image?.check(at: "\(path)/image", into: &issues)
        if source == .image && image == nil {
            issues.add("\(path)/source", "is image, but the finish has no image")
        }
        // The house project gives coverings, never surface finishes (decision 880), and the designer only proposes one.
        switch source {
        case .designer where !allowsDesigner:
            issues.add("\(path)/source", "is designer; the room records what is there")
        case .imported(.houseProject, _):
            issues.add("\(path)/source/from", "is houseProject; a surface finish is never imported from it")
        default: break
        }
    }

    private static func checkText(_ text: String, at path: String, into issues: inout IssueList) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            issues.add(path, "is empty")
        } else if trimmed.count > maximumTextLength {
            issues.add(path, "is \(trimmed.count) characters, more than \(maximumTextLength)")
        }
    }
}
