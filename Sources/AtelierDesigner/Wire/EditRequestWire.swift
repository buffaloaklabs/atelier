import AtelierCore
import FoundationModels

// The model-facing shape of an owner's request (decision 1203): text only, so a model never measures. A length stays
// the owner's words, read by `LengthWords`; a turn is a word, never degrees. Nothing here is trusted until
// `EditRequestConversion.convert` has checked it against the layout and the room.

/// What a request asks: the edits it names, or one question back to the owner when it is unclear.
@Generable(description: "The edits an owner's request asks for, or one question when it is unclear")
public struct EditRequestWire: Sendable, Equatable {
    @Guide(description: "The edits the request asks for, in order; empty when asking a question instead")
    public var edits: [EditWire]
    @Guide(description: "One short question in American English when the request is unclear; otherwise omit")
    public var question: String?

    public init(edits: [EditWire], question: String? = nil) {
        self.edits = edits
        self.question = question
    }
}

/// One edit a request asks for. Every field is text; omit each field the edit's type does not use.
@Generable(description: "One edit the request asks for; omit every field its type does not use")
public struct EditWire: Sendable, Equatable {
    @Guide(description: "What the edit does", .anyOf(EditWire.types))
    public var type: String
    @Guide(description: "The ID of the item the edit changes, as the layout names it")
    public var itemID: String?
    @Guide(description: "For move: which way it goes", .anyOf(EditWire.directions))
    public var direction: String?
    @Guide(description: "For move or rotate: the ID of the wall, item or opening the direction or turn names")
    public var targetID: String?
    @Guide(
        description:
            "For move: how far, in the owner's own words, such as 'six inches'; omit when the owner gave no length. Never compute a length"
    )
    public var distance: String?
    @Guide(description: "For rotate: what the item turns to face, or how far it turns", .anyOf(EditWire.turns))
    public var turn: String?
    @Guide(description: "For resize: what the owner asks", .anyOf(EditWire.resizes))
    public var resize: String?
    @Guide(description: "For resize to a size: the width in the owner's own words; never compute a length")
    public var width: String?
    @Guide(description: "For resize to a size: the depth in the owner's own words; never compute a length")
    public var depth: String?
    @Guide(description: "For resize to a size: the height in the owner's own words; never compute a length")
    public var height: String?
    @Guide(description: "For swap: the size words the owner used, such as narrower, shallower, lower, smaller, larger")
    public var sizeWords: [String]?
    @Guide(description: "For swap: the price limit in the owner's own words, such as 'under $400'")
    public var priceCeiling: String?
    @Guide(description: "For swap: the owner's other words about the replacement, such as a material or a shape")
    public var otherWords: [String]?
    @Guide(description: "For add: the kind of furniture", .anyOf(FurnitureKind.allCases.map(\.rawValue)))
    public var kind: String?
    @Guide(description: "For add or changeZoneIntent: the ID of the zone")
    public var zoneID: String?
    @Guide(description: "For add: the ID of a piece from the owner's catalog, when the owner names one")
    public var pieceID: String?
    @Guide(description: "For restyle or swap: the ID of the style the owner names")
    public var profileID: String?
    @Guide(description: "For changeZoneIntent: the zone's new purpose", .anyOf(ZonePurpose.allCases.map(\.rawValue)))
    public var purpose: String?
    @Guide(description: "For tryAlternative: what to rearrange", .anyOf(EditWire.scopes))
    public var scope: String?
    @Guide(description: "For tryAlternative of an item or a zone: its ID")
    public var scopeID: String?

    /// The values `type` may take.
    public static let types = [
        "move", "rotate", "resize", "remove", "lock", "unlock", "swap", "add", "restyle", "changeZoneIntent",
        "tryAlternative",
    ]
    /// The values `direction` may take.
    public static let directions = ["towardWall", "towardItem", "awayFromItem", "left", "right", "forward", "back"]
    /// The values `turn` may take.
    public static let turns = ["faceItem", "faceOpening", "faceWall", "quarterLeft", "quarterRight", "half"]
    /// The values `resize` may take.
    public static let resizes = ["smaller", "larger", "size"]
    /// The values `scope` may take.
    public static let scopes = ["item", "zone", "room"]

    public init(
        type: String,
        itemID: String? = nil,
        direction: String? = nil,
        targetID: String? = nil,
        distance: String? = nil,
        turn: String? = nil,
        resize: String? = nil,
        width: String? = nil,
        depth: String? = nil,
        height: String? = nil,
        sizeWords: [String]? = nil,
        priceCeiling: String? = nil,
        otherWords: [String]? = nil,
        kind: String? = nil,
        zoneID: String? = nil,
        pieceID: String? = nil,
        profileID: String? = nil,
        purpose: String? = nil,
        scope: String? = nil,
        scopeID: String? = nil
    ) {
        self.type = type
        self.itemID = itemID
        self.direction = direction
        self.targetID = targetID
        self.distance = distance
        self.turn = turn
        self.resize = resize
        self.width = width
        self.depth = depth
        self.height = height
        self.sizeWords = sizeWords
        self.priceCeiling = priceCeiling
        self.otherWords = otherWords
        self.kind = kind
        self.zoneID = zoneID
        self.pieceID = pieceID
        self.profileID = profileID
        self.purpose = purpose
        self.scope = scope
        self.scopeID = scopeID
    }
}
