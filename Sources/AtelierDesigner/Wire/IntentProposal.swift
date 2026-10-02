import AtelierCore
import FoundationModels

// The model-facing shape of a design intent: zones, items with size ranges, and relations in the vocabulary of
// `Relationship`, with no coordinates. Flat, string IDs and string vocabularies, like `LayoutProposal`; nothing here is
// trusted until `IntentProposal.converted(for:brief:)` has checked it against the room.

/// A design intent proposed by a model: what the room should hold and how the pieces relate. The solver places it.
@Generable(description: "A design intent for one room: zones, items with size ranges, and relations, never coordinates")
public struct IntentProposal: Sendable, Equatable {
    @Guide(description: "The zones the design is organized into")
    public var zones: [ProposedZoneIntent]
    @Guide(description: "Every item the design should hold, with the sizes it may take")
    public var items: [ProposedItemIntent]
    @Guide(description: "How the items relate to each other and to the room")
    public var relations: [ProposedRelation]
    @Guide(description: "A short name for the style, such as \"warm minimal\"")
    public var styleName: String
    @Guide(description: "Two or three sentences on why the design works")
    public var rationale: String

    public init(
        zones: [ProposedZoneIntent],
        items: [ProposedItemIntent],
        relations: [ProposedRelation],
        styleName: String,
        rationale: String
    ) {
        self.zones = zones
        self.items = items
        self.relations = relations
        self.styleName = styleName
        self.rationale = rationale
    }
}

/// An area of the room organized around one purpose, with what it faces.
@Generable(description: "An area of the room organized around one purpose")
public struct ProposedZoneIntent: Sendable, Equatable {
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

    public init(id: String, purpose: String, focalKind: String, focalID: String, focalOffset: Double) {
        self.id = id
        self.purpose = purpose
        self.focalKind = focalKind
        self.focalID = focalID
        self.focalOffset = focalOffset
    }
}

/// One item the design should hold, with the range of sizes it may take.
@Generable(description: "One item the design should hold, with the sizes it may take")
public struct ProposedItemIntent: Sendable, Equatable {
    @Guide(description: "A unique ID such as \"sofa-1\"")
    public var id: String
    @Guide(description: "What the item is", .anyOf(ProposedItemIntent.kinds))
    public var kind: String
    @Guide(description: "The ID of the zone the item serves; every item belongs to one of the zones")
    public var zoneID: String
    @Guide(description: "The smallest width, in meters along the item's local x, its left to right")
    public var minimumWidth: Double
    @Guide(description: "The largest width, in meters")
    public var maximumWidth: Double
    @Guide(description: "The smallest depth, in meters along the item's local z, its back to front")
    public var minimumDepth: Double
    @Guide(description: "The largest depth, in meters")
    public var maximumDepth: Double
    @Guide(description: "The smallest height, in meters from the item's bottom to its top")
    public var minimumHeight: Double
    @Guide(description: "The largest height, in meters")
    public var maximumHeight: Double
    @Guide(description: "Whether the design fails without it; an optional item may be left out so the rest fit")
    public var required: Bool
    @Guide(
        description: "Whether the item anchors its zone and is placed first, such as a sofa, bed, desk or dining table")
    public var isAnchor: Bool
    @Guide(description: "What the item rests on", .anyOf(Mount.allCases.map(\.rawValue)))
    public var mount: String

    /// The kinds an intent's item may take: every `FurnitureKind` but `other`, which has no typical size for the
    /// furniture table to state or a range to be checked against.
    public static let kinds = FurnitureKind.allCases.filter { $0 != .other }.map(\.rawValue)

    public init(
        id: String,
        kind: String,
        zoneID: String,
        minimumWidth: Double,
        maximumWidth: Double,
        minimumDepth: Double,
        maximumDepth: Double,
        minimumHeight: Double,
        maximumHeight: Double,
        required: Bool,
        isAnchor: Bool,
        mount: String
    ) {
        self.id = id
        self.kind = kind
        self.zoneID = zoneID
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
        self.minimumDepth = minimumDepth
        self.maximumDepth = maximumDepth
        self.minimumHeight = minimumHeight
        self.maximumHeight = maximumHeight
        self.required = required
        self.isAnchor = isAnchor
        self.mount = mount
    }
}

/// One relation of the vocabulary `Relationship` defines. Each kind reads only the fields it needs and ignores the
/// rest.
@Generable(description: "One relation between items, or between an item and the room")
public struct ProposedRelation: Sendable, Equatable {
    @Guide(description: "The relation's name", .anyOf(Relationship.Tag.allCases.map(\.rawValue)))
    public var kind: String
    @Guide(description: "The item the relation places, for every kind except flanking, around and onRug; else empty")
    public var item: String
    @Guide(description: "The items the relation places, for flanking, around and onRug; else empty")
    public var items: [String]
    @Guide(
        description: """
            What the relation refers to: for faces, centeredOn, inFrontOf, beside, flanking, near, awayFrom and around \
            an item, opening, feature or wall point, as targetKind says; for seatedAt the desk's ID; for onRug the \
            rug's ID; else empty
            """)
    public var target: String
    @Guide(description: "What kind of thing target names", .anyOf(ProposedRelation.targetKinds))
    public var targetKind: String
    @Guide(description: "For a wallPoint target only: meters along the wall from its start; otherwise 0")
    public var targetOffset: Double
    @Guide(
        description: """
            Wall IDs: for againstWall one wall, or none for any wall; for inCorner the two walls of the corner, or \
            none for any corner; else empty
            """)
    public var walls: [String]
    @Guide(
        description: "For beside: which side of the target, as seen facing its front; else either",
        .anyOf(Relationship.Side.allCases.map(\.rawValue)))
    public var side: String
    @Guide(
        description: "For onRug: which legs rest on the rug; else all",
        .anyOf(Relationship.RugLegs.allCases.map(\.rawValue)))
    public var legs: String
    @Guide(description: "The smallest distance in meters, when the relation takes one; absent otherwise")
    public var minimum: Double?
    @Guide(description: "The largest distance in meters, when the relation takes one; absent otherwise")
    public var maximum: Double?

    /// The values `targetKind` may take: `ProposedZone.focalKinds`.
    public static let targetKinds = ProposedZone.focalKinds

    public init(
        kind: String,
        item: String = "",
        items: [String] = [],
        target: String = "",
        targetKind: String = "none",
        targetOffset: Double = 0,
        walls: [String] = [],
        side: String = "either",
        legs: String = "all",
        minimum: Double? = nil,
        maximum: Double? = nil
    ) {
        self.kind = kind
        self.item = item
        self.items = items
        self.target = target
        self.targetKind = targetKind
        self.targetOffset = targetOffset
        self.walls = walls
        self.side = side
        self.legs = legs
        self.minimum = minimum
        self.maximum = maximum
    }
}
