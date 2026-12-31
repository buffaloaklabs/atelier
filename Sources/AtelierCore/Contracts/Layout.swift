import Foundation

/// One design for a room: the items placed in it and the zones they serve.
public struct Layout: Codable, Sendable, Equatable {
    /// Version 2 adds `proposedSurfaces` (decision 762), version 3 a wall's image in them (decision 820), version 4 an
    /// item of a later kind (`FurnitureKind.laterKinds`, decisions 836 and 837), version 5 `proposedCoverings`
    /// (decision 882), version 6 a drapery over a proposed covering (decision 902), version 7 a proposed floor image or
    /// a tiled image (decisions 1183 and 1184), version 8, `ignoredFindingsSchemaVersion`, a finding the owner ignored
    /// (decision 1403) version 9, `designerFinishSchemaVersion`, a proposed finish of the designer's (decision
    /// 1263) and version 10, `seatHeightSchemaVersion`, an item's seat height (decision 1871) and version 11,
    /// `coveringMakeSchemaVersion`, a proposed covering's texture or construction (decision 2130) and version 12,
    /// `zebraSchemaVersion`, a proposed covering of a later type (decisions 2135 and 2138); a build refuses a layout
    /// newer than it reads. A layout is written at the lowest version that holds it (`lowestSchemaVersion`, which
    /// `init` and `validated(in:)` apply), so a layout without proposals, later kinds, ignores or seat heights stays
    /// version 1.
    public static let currentSchemaVersion = zebraSchemaVersion
    /// The version that first holds a proposed finish whose source is `designer` (decision 1263).
    public static let designerFinishSchemaVersion = 9
    /// The version that first holds an item's `seatHeight` (decision 1871).
    public static let seatHeightSchemaVersion = 10
    /// The version that first holds a proposed covering's texture or construction (decision 2130).
    public static let coveringMakeSchemaVersion = 11
    /// The version that first holds a proposed zebra shade or another later type (decisions 2135 and 2138).
    public static let zebraSchemaVersion = 12

    /// The lowest version that holds a layout with these proposals: 9 with a designer's finish among them, 7 with a
    /// floor image or a tiled image, 3 with another image, 2 with proposals, else 1.
    public static func schemaVersion(forProposedSurfaces proposed: RoomSurfaces?) -> Int {
        guard let proposed else { return 1 }
        if proposed.hasDesignerFinish { return designerFinishSchemaVersion }
        return proposed.hasFloorImageOrTile ? 7 : proposed.hasImage ? 3 : 2
    }

    /// The lowest version that holds a layout with these proposals and items: 12 with a proposed covering of a later type, 11 with a proposed covering's
    /// texture or construction, 10 with an item's seat height, 9
    /// with a designer's finish, 7 with a
    /// proposed floor image or a tiled image, 6 with a drapery over a proposed covering, 5 with proposed coverings, 4
    /// when an item is of a later kind, else `schemaVersion(forProposedSurfaces:)`.
    public static func schemaVersion(
        forProposedSurfaces proposed: RoomSurfaces?, items: [PlacedItem], proposedCoverings: [OpeningCovering]? = nil
    ) -> Int {
        if OpeningCovering.anyLaterType(proposedCoverings) { return zebraSchemaVersion }
        if OpeningCovering.anyMade(proposedCoverings) { return coveringMakeSchemaVersion }
        if items.contains(where: { $0.seatHeight != nil }) { return seatHeightSchemaVersion }
        if proposed?.hasDesignerFinish == true { return designerFinishSchemaVersion }
        if proposed?.hasFloorImageOrTile == true { return 7 }
        if OpeningCovering.anyLayered(proposedCoverings) { return 6 }
        if proposedCoverings != nil { return 5 }
        return items.contains { $0.kind.isLaterKind } ? 4 : schemaVersion(forProposedSurfaces: proposed)
    }

    /// The lowest version that holds this layout as it stands: `schemaVersion(forProposedSurfaces:items:
    /// proposedCoverings:)`, and with an ignored finding never below `ignoredFindingsSchemaVersion`.
    public var lowestSchemaVersion: Int {
        Layout.schemaVersion(
            forProposedSurfaces: proposedSurfaces, items: items, proposedCoverings: proposedCoverings,
            ignoredFindings: ignoredFindings)
    }

    private static func schemaVersion(
        forProposedSurfaces proposed: RoomSurfaces?, items: [PlacedItem], proposedCoverings: [OpeningCovering]?,
        ignoredFindings: [IgnoredFinding]?
    ) -> Int {
        let version = schemaVersion(forProposedSurfaces: proposed, items: items, proposedCoverings: proposedCoverings)
        return ignoredFindings?.isEmpty == false ? max(version, ignoredFindingsSchemaVersion) : version
    }

    public var schemaVersion: Int
    public var id: String
    public var roomID: String
    public var name: String
    public var items: [PlacedItem]
    public var zones: [Zone]
    public var style: StyleDirection?
    public var rationale: String?
    public var provenance: LayoutProvenance
    /// The floor and wall finishes this variant proposes instead of the room's (decision 762); `nil` means "as the
    /// room". No rule, solver or plan reads it; the USDZ export and the studio do, through
    /// `RoomSurfaces.effective(room:layout:)`, and a prompt only as `AppearanceNotes`, when asked (decision 1266).
    public var proposedSurfaces: RoomSurfaces?
    /// The window coverings this variant proposes instead of the room's (decision 882), in opening order; `nil` means
    /// "as the room". No rule, solver or plan reads it; the USDZ export and the studio do, through
    /// `OpeningCovering.effective(room:layout:)`, and a prompt only as `AppearanceNotes`, when asked (decision 1266).
    public var proposedCoverings: [OpeningCovering]?
    /// The findings the owner chose to ignore in this variant (decisions 1402 and 1403); `nil`, never empty, after
    /// validation, and absent from the encoding when `nil`, so a layout without ignores encodes as before. An ignore
    /// matching no finding is kept, inert.
    public var ignoredFindings: [IgnoredFinding]?

    public init(
        schemaVersion: Int? = nil,
        id: String,
        roomID: String,
        name: String,
        items: [PlacedItem],
        zones: [Zone],
        style: StyleDirection? = nil,
        rationale: String? = nil,
        provenance: LayoutProvenance,
        proposedSurfaces: RoomSurfaces? = nil,
        proposedCoverings: [OpeningCovering]? = nil,
        ignoredFindings: [IgnoredFinding]? = nil
    ) {
        self.schemaVersion =
            schemaVersion
            ?? Layout.schemaVersion(
                forProposedSurfaces: proposedSurfaces, items: items, proposedCoverings: proposedCoverings,
                ignoredFindings: ignoredFindings)
        self.id = id
        self.roomID = roomID
        self.name = name
        self.items = items
        self.zones = zones
        self.style = style
        self.rationale = rationale
        self.provenance = provenance
        self.proposedSurfaces = proposedSurfaces
        self.proposedCoverings = proposedCoverings
        self.ignoredFindings = ignoredFindings
    }

    /// This layout without proposed finishes, at the version that holds it (decision 765).
    public func withoutProposedSurfaces() -> Layout {
        var copy = self
        copy.proposedSurfaces = nil
        if copy.schemaVersion >= 1 && copy.schemaVersion <= Layout.currentSchemaVersion {
            copy.schemaVersion = copy.lowestSchemaVersion
        }
        return copy
    }

    /// This layout without proposed finishes or coverings, at the version that holds it: the placement the critic's and
    /// the judge's prompts show (decisions 765 and 885). The critic may hear of the proposals in words
    /// (`AppearanceNotes`); the judge never does (decision 1266).
    public func withoutProposals() -> Layout {
        var copy = withoutProposedSurfaces()
        copy.proposedCoverings = nil
        if copy.schemaVersion >= 1 && copy.schemaVersion <= Layout.currentSchemaVersion {
            copy.schemaVersion = copy.lowestSchemaVersion
        }
        return copy
    }

    /// This layout without any item's seat height, at the version that holds it: what a critic's prompt shows, which
    /// says nothing of seats, and what an older headset can read (decisions 1874 and 1876).
    public func withoutSeatHeights() -> Layout {
        guard items.contains(where: { $0.seatHeight != nil }) else { return self }
        var copy = self
        for index in copy.items.indices { copy.items[index].seatHeight = nil }
        if copy.schemaVersion >= 1 && copy.schemaVersion <= Layout.currentSchemaVersion {
            copy.schemaVersion = copy.lowestSchemaVersion
        }
        return copy
    }

    public func item(_ id: String) -> PlacedItem? {
        items.first { $0.id == id }
    }

    public func zone(_ id: String) -> Zone? {
        zones.first { $0.id == id }
    }
}

/// An area of the room organized around one purpose.
public struct Zone: Codable, Sendable, Equatable {
    public var id: String
    public var purpose: ZonePurpose
    public var focalPoint: FocalPoint?

    public init(id: String, purpose: ZonePurpose, focalPoint: FocalPoint? = nil) {
        self.id = id
        self.purpose = purpose
        self.focalPoint = focalPoint
    }
}

public enum ZonePurpose: String, Codable, Sendable, CaseIterable {
    case conversation
    case media
    case sleeping
    case work
    case dining
    case reading
    case storage
    case entry
}

/// Something in the plan that a zone faces or a relationship refers to. Encodes as `{"type": "<case>", …fields}`.
public enum FocalPoint: Sendable, Equatable, Hashable {
    case item(id: String)
    case opening(id: String)
    case feature(id: String)
    /// A point `offset` meters along the wall from its `start`.
    case wallPoint(wallID: String, offset: Double)
}

extension FocalPoint: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case id
        case wallID
        case offset
    }

    enum Tag: String, Codable, CaseIterable {
        case item
        case opening
        case feature
        case wallPoint
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .item: self = .item(id: try container.decode(String.self, forKey: .id))
        case .opening: self = .opening(id: try container.decode(String.self, forKey: .id))
        case .feature: self = .feature(id: try container.decode(String.self, forKey: .id))
        case .wallPoint:
            self = .wallPoint(
                wallID: try container.decode(String.self, forKey: .wallID),
                offset: try container.decode(Double.self, forKey: .offset))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .item(let id):
            try container.encode(Tag.item, forKey: .type)
            try container.encode(id, forKey: .id)
        case .opening(let id):
            try container.encode(Tag.opening, forKey: .type)
            try container.encode(id, forKey: .id)
        case .feature(let id):
            try container.encode(Tag.feature, forKey: .type)
            try container.encode(id, forKey: .id)
        case .wallPoint(let wallID, let offset):
            try container.encode(Tag.wallPoint, forKey: .type)
            try container.encode(wallID, forKey: .wallID)
            try container.encode(offset, forKey: .offset)
        }
    }
}

/// How a layout was produced.
public struct LayoutProvenance: Codable, Sendable, Equatable {
    public enum Path: String, Codable, Sendable, CaseIterable {
        /// Written by hand, such as a fixture.
        case handAuthored
        /// A model returned the complete layout with coordinates.
        case direct
        /// A model returned a design intent and the solver placed the items.
        case intent
        /// Produced by applying edit operations to an earlier layout.
        case edited
    }

    public var path: Path
    /// The model that produced the layout, when one did.
    public var model: String?
    public var createdAt: Date
    /// The design profile the layout was made under, when there was one. Absent from the encoding when `nil`, so a
    /// layout made with no profile encodes as before.
    public var profileID: String?
    /// What the critique loop did to choose this layout among candidates, when it did. Absent from the encoding when
    /// `nil`, so a layout no critic chose encodes as before.
    public var critique: CritiqueNote?

    public init(
        path: Path, model: String? = nil, createdAt: Date, profileID: String? = nil, critique: CritiqueNote? = nil
    ) {
        self.path = path
        self.model = model
        self.createdAt = createdAt
        self.profileID = profileID
        self.critique = critique
    }
}

/// How a critic chose a layout among candidates: the critic model, how many review rounds the loop ran, the critic's
/// reason for its choice, and whether the chosen layout was revised by a kept revision.
public struct CritiqueNote: Codable, Sendable, Equatable {
    /// The critic's registry name, such as `claude-code:claude-opus-5-5`.
    public var model: String
    /// How many review rounds the loop ran, at least 1.
    public var rounds: Int
    /// The critic's reason for its choice.
    public var rationale: String
    /// Whether a revision the loop kept changed the chosen layout.
    public var revised: Bool

    public init(model: String, rounds: Int, rationale: String, revised: Bool) {
        self.model = model
        self.rounds = rounds
        self.rationale = rationale
        self.revised = revised
    }
}
