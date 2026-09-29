import AtelierCore
import FoundationModels

// The model-facing shape of a complete layout. Flat, string IDs and string vocabularies; nothing here is trusted
// until `LayoutProposal.converted(for:brief:provenance:)` has checked it against the room.

/// A complete room layout proposed by a model: zones, placed items and a style direction.
@Generable(description: "A complete furniture layout for one room")
public struct LayoutProposal: Sendable, Equatable {
    @Guide(description: "The zones the layout is organized into")
    public var zones: [ProposedZone]
    @Guide(description: "Every item placed in the room")
    public var items: [ProposedItem]
    @Guide(description: "A short name for the style, such as \"warm minimal\"")
    public var styleName: String
    @Guide(description: "Three colors: one dominant, one secondary and one accent", .count(3))
    public var palette: [ProposedColor]
    @Guide(description: "The main materials, one or two words each")
    public var materials: [String]
    @Guide(description: "Three lighting notes, in this order: ambient, task, accent", .count(3))
    public var lightingNotes: [String]
    @Guide(description: "Two or three sentences on why the layout works")
    public var rationale: String

    public init(
        zones: [ProposedZone],
        items: [ProposedItem],
        styleName: String,
        palette: [ProposedColor],
        materials: [String],
        lightingNotes: [String],
        rationale: String
    ) {
        self.zones = zones
        self.items = items
        self.styleName = styleName
        self.palette = palette
        self.materials = materials
        self.lightingNotes = lightingNotes
        self.rationale = rationale
    }
}

/// An area of the room organized around one purpose, with what it faces.
@Generable(description: "An area of the room organized around one purpose")
public struct ProposedZone: Sendable, Equatable {
    @Guide(description: "A unique ID such as \"conversation\"; use the ID a kept item names for its zone")
    public var id: String
    @Guide(description: "What the zone is for", .anyOf(ZonePurpose.allCases.map(\.rawValue)))
    public var purpose: String
    @Guide(
        description: "What the zone faces: an item, an opening, a fixed feature, a point on a wall, or none",
        .anyOf(ProposedZone.focalKinds))
    public var focalKind: String
    @Guide(description: "The ID of the item, opening, feature or wall the zone faces; empty when focalKind is none")
    public var focalID: String
    @Guide(description: "For wallPoint only: meters along the wall from its start; otherwise 0")
    public var focalOffset: Double

    /// The values `focalKind` may take.
    public static let focalKinds = ["item", "opening", "feature", "wallPoint", "none"]

    public init(id: String, purpose: String, focalKind: String, focalID: String, focalOffset: Double) {
        self.id = id
        self.purpose = purpose
        self.focalKind = focalKind
        self.focalID = focalID
        self.focalOffset = focalOffset
    }
}

/// One item placed in the room.
@Generable(description: "One item placed in the room")
public struct ProposedItem: Sendable, Equatable {
    @Guide(description: "A unique ID such as \"sofa-1\"")
    public var id: String
    @Guide(description: "What the item is", .anyOf(FurnitureKind.allCases.map(\.rawValue)))
    public var kind: String
    @Guide(description: "A short descriptive name")
    public var name: String
    @Guide(description: "Meters along the item's local x, its left to right")
    public var width: Double
    @Guide(description: "Meters along the item's local z, its back to front")
    public var depth: Double
    @Guide(description: "Meters from the item's bottom to its top")
    public var height: Double
    @Guide(description: "Footprint center x in meters; +x points right")
    public var x: Double
    @Guide(description: "Footprint center z in meters; +z points down the page")
    public var z: Double
    @Guide(description: "Degrees counterclockwise seen from above, in [0, 360); 0 faces +z")
    public var yawDegrees: Double
    @Guide(description: "Meters from the floor to the item's bottom; 0 for floor items")
    public var elevation: Double
    @Guide(description: "What the item rests on", .anyOf(Mount.allCases.map(\.rawValue)))
    public var mount: String
    @Guide(description: "The ID of the zone the item serves, or none")
    public var zoneID: String
    @Guide(description: "One sentence on why the item is here")
    public var rationale: String

    public init(
        id: String,
        kind: String,
        name: String,
        width: Double,
        depth: Double,
        height: Double,
        x: Double,
        z: Double,
        yawDegrees: Double,
        elevation: Double,
        mount: String,
        zoneID: String,
        rationale: String
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.width = width
        self.depth = depth
        self.height = height
        self.x = x
        self.z = z
        self.yawDegrees = yawDegrees
        self.elevation = elevation
        self.mount = mount
        self.zoneID = zoneID
        self.rationale = rationale
    }
}

/// One color of a 60/30/10 palette.
@Generable(description: "One color of a 60/30/10 palette")
public struct ProposedColor: Sendable, Equatable {
    @Guide(description: "The color's share of the room", .anyOf(ProposedColor.roles))
    public var role: String
    @Guide(description: "A plain color name such as \"oat\"")
    public var name: String
    @Guide(description: "The color as #RRGGBB")
    public var hex: String

    /// The values `role` may take.
    public static let roles = ["dominant", "secondary", "accent"]

    public init(role: String, name: String, hex: String) {
        self.role = role
        self.name = name
        self.hex = hex
    }
}
