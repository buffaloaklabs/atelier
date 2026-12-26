import Foundation

/// One change a person (or the critic) asks for. Edits go through the validator, never straight into coordinates, and
/// locked items are hard constraints. Encodes as `{"type": "<case>", …fields}`.
public enum EditOperation: Sendable, Equatable {
    /// Move an item so its footprint center is at `position`.
    case move(itemID: String, position: Vec2)
    /// Turn an item to face `yawDegrees`.
    case rotate(itemID: String, yawDegrees: Double)
    /// Replace an item with a different product that serves the same function, such as "something smaller" or "a
    /// round one". Not the same as `tryAlternative`, which keeps the items and rearranges them.
    case swap(itemID: String, constraint: String)
    case add(item: ItemIntent)
    case remove(itemID: String)
    /// Change the style direction as the instruction describes.
    case restyle(instruction: String)
    case changeZoneIntent(zoneID: String, purpose: ZonePurpose)
    case lock(itemID: String)
    case unlock(itemID: String)
    /// Keep the items and ask for a different arrangement of `scope`.
    case tryAlternative(scope: AlternativeScope)
    /// Give an item a new size, keeping its footprint's center where it is.
    case resize(itemID: String, size: ItemSize)
    /// Put a hand-placed item into the layout. Not the same as `add`, which states an item for the designer to size
    /// and place.
    case place(item: PlacedItem)
    /// Give the layout the design profile whose ID is `profileID`, its style, or none with `nil`: the layout is then
    /// judged under that profile. Only the provenance changes (decision 285).
    case setProfile(profileID: String?)
    /// Put a catalog piece on an item: its `pieceID` and its size, keeping its position, yaw and mount, and what stands
    /// on it or hangs from it right (decision 306); `nil` clears `pieceID` and keeps the size.
    case setPiece(itemID: String, piece: PieceAssignment?)
    /// Set the floor and wall finishes the layout proposes instead of the room's, the whole `proposedSurfaces`, or
    /// clear them with `nil` (decision 763). Moves nothing; in a batch the last one wins.
    case setSurfaces(RoomSurfaces?)
    /// Set the window coverings the layout proposes instead of the room's, the whole `proposedCoverings`, or clear them
    /// with `nil` (decision 883). Moves nothing; in a batch the last one wins.
    case setCoverings([OpeningCovering]?)
    /// Ignore a rule finding of this layout: the whole record, as the caller read it from the layout's report, since
    /// `EditApplier` evaluates no rule (decision 1404). Replaces an ignore of the same identity. Moves nothing.
    case ignoreFinding(IgnoredFinding)
    /// Stop ignoring the finding with this identity (decision 1404). Moves nothing.
    case restoreFinding(FindingIdentity)
    /// Give the zone `zoneID` a new purpose. Moves nothing, as `setProfile` moves nothing; a `changeZoneIntent` the
    /// owner asks for is proposed as this followed by the alternative's moves (decision 1201).
    case setZonePurpose(zoneID: String, purpose: ZonePurpose)
    /// Stand an item on top of the item `on`, or back on the floor with `nil`: its `mount` and `elevation` change, and
    /// what rests on it goes with it (decision 1830). `position` also moves its center there, as a drag does; without it
    /// the item stays where it is. A center that is not over the support goes to the support's center. `on` may also name
    /// a fixed feature of the room or a closet, such as a base cabinet; an item with that ID comes first (decision 1843).
    case stand(itemID: String, on: String?, position: Vec2? = nil)
    /// Set how high the seat of a sofa or chair, or the mattress of a bed or crib, is above the item's bottom, or
    /// forget it with `nil`; what a person stood on it follows (decision 1872).
    case setSeatHeight(itemID: String, height: Double?)
}

/// What `setPiece` puts on an item: the piece's ID, and its kind and size as the catalog held them when it was chosen,
/// so the history records the size the item took and `EditApplier` needs no catalog (decision 306).
public struct PieceAssignment: Codable, Sendable, Equatable {
    public var pieceID: String
    public var kind: FurnitureKind
    public var size: ItemSize

    public init(pieceID: String, kind: FurnitureKind, size: ItemSize) {
        self.pieceID = pieceID
        self.kind = kind
        self.size = size
    }

    public init(_ piece: Piece) {
        self.init(pieceID: piece.id, kind: piece.kind, size: piece.size)
    }
}

/// What `tryAlternative` rearranges. Encodes as `{"type": "<case>", …fields}`.
public enum AlternativeScope: Sendable, Hashable {
    case item(id: String)
    case zone(id: String)
    case room
}

extension EditOperation: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case itemID
        case position
        case yawDegrees
        case constraint
        case item
        case instruction
        case zoneID
        case purpose
        case scope
        case size
        case profileID
        case piece
        case surfaces
        case coverings
        case ignore
        case finding
        case supportID
        case seatHeight
    }

    enum Tag: String, Codable, CaseIterable {
        case move
        case rotate
        case swap
        case add
        case remove
        case restyle
        case changeZoneIntent
        case lock
        case unlock
        case tryAlternative
        case resize
        case place
        case setProfile
        case setPiece
        case setSurfaces
        case setCoverings
        case ignoreFinding
        case restoreFinding
        case setZonePurpose
        case stand
        case setSeatHeight
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func itemID() throws -> String { try container.decode(String.self, forKey: .itemID) }

        switch try container.decode(Tag.self, forKey: .type) {
        case .move: self = .move(itemID: try itemID(), position: try container.decode(Vec2.self, forKey: .position))
        case .rotate:
            self = .rotate(itemID: try itemID(), yawDegrees: try container.decode(Double.self, forKey: .yawDegrees))
        case .swap:
            self = .swap(itemID: try itemID(), constraint: try container.decode(String.self, forKey: .constraint))
        case .add: self = .add(item: try container.decode(ItemIntent.self, forKey: .item))
        case .remove: self = .remove(itemID: try itemID())
        case .restyle: self = .restyle(instruction: try container.decode(String.self, forKey: .instruction))
        case .changeZoneIntent:
            self = .changeZoneIntent(
                zoneID: try container.decode(String.self, forKey: .zoneID),
                purpose: try container.decode(ZonePurpose.self, forKey: .purpose))
        case .lock: self = .lock(itemID: try itemID())
        case .unlock: self = .unlock(itemID: try itemID())
        case .tryAlternative:
            self = .tryAlternative(scope: try container.decode(AlternativeScope.self, forKey: .scope))
        case .resize: self = .resize(itemID: try itemID(), size: try container.decode(ItemSize.self, forKey: .size))
        case .place: self = .place(item: try container.decode(PlacedItem.self, forKey: .item))
        case .setProfile:
            self = .setProfile(profileID: try container.decodeIfPresent(String.self, forKey: .profileID))
        case .setPiece:
            self = .setPiece(
                itemID: try itemID(), piece: try container.decodeIfPresent(PieceAssignment.self, forKey: .piece))
        case .setSurfaces:
            self = .setSurfaces(try container.decodeIfPresent(RoomSurfaces.self, forKey: .surfaces))
        case .setCoverings:
            self = .setCoverings(try container.decodeIfPresent([OpeningCovering].self, forKey: .coverings))
        case .ignoreFinding:
            self = .ignoreFinding(try container.decode(IgnoredFinding.self, forKey: .ignore))
        case .restoreFinding:
            self = .restoreFinding(try container.decode(FindingIdentity.self, forKey: .finding))
        case .setZonePurpose:
            self = .setZonePurpose(
                zoneID: try container.decode(String.self, forKey: .zoneID),
                purpose: try container.decode(ZonePurpose.self, forKey: .purpose))
        case .stand:
            self = .stand(
                itemID: try itemID(), on: try container.decodeIfPresent(String.self, forKey: .supportID),
                position: try container.decodeIfPresent(Vec2.self, forKey: .position))
        case .setSeatHeight:
            self = .setSeatHeight(
                itemID: try itemID(), height: try container.decodeIfPresent(Double.self, forKey: .seatHeight))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .move(let itemID, let position):
            try container.encode(Tag.move, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(position, forKey: .position)
        case .rotate(let itemID, let yawDegrees):
            try container.encode(Tag.rotate, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(yawDegrees, forKey: .yawDegrees)
        case .swap(let itemID, let constraint):
            try container.encode(Tag.swap, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(constraint, forKey: .constraint)
        case .add(let item):
            try container.encode(Tag.add, forKey: .type)
            try container.encode(item, forKey: .item)
        case .remove(let itemID):
            try container.encode(Tag.remove, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .restyle(let instruction):
            try container.encode(Tag.restyle, forKey: .type)
            try container.encode(instruction, forKey: .instruction)
        case .changeZoneIntent(let zoneID, let purpose):
            try container.encode(Tag.changeZoneIntent, forKey: .type)
            try container.encode(zoneID, forKey: .zoneID)
            try container.encode(purpose, forKey: .purpose)
        case .lock(let itemID):
            try container.encode(Tag.lock, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .unlock(let itemID):
            try container.encode(Tag.unlock, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .tryAlternative(let scope):
            try container.encode(Tag.tryAlternative, forKey: .type)
            try container.encode(scope, forKey: .scope)
        case .resize(let itemID, let size):
            try container.encode(Tag.resize, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(size, forKey: .size)
        case .place(let item):
            try container.encode(Tag.place, forKey: .type)
            try container.encode(item, forKey: .item)
        case .setProfile(let profileID):
            try container.encode(Tag.setProfile, forKey: .type)
            try container.encodeIfPresent(profileID, forKey: .profileID)
        case .setPiece(let itemID, let piece):
            try container.encode(Tag.setPiece, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encodeIfPresent(piece, forKey: .piece)
        case .setSurfaces(let surfaces):
            try container.encode(Tag.setSurfaces, forKey: .type)
            try container.encodeIfPresent(surfaces, forKey: .surfaces)
        case .setCoverings(let coverings):
            try container.encode(Tag.setCoverings, forKey: .type)
            try container.encodeIfPresent(coverings, forKey: .coverings)
        case .ignoreFinding(let ignore):
            try container.encode(Tag.ignoreFinding, forKey: .type)
            try container.encode(ignore, forKey: .ignore)
        case .restoreFinding(let identity):
            try container.encode(Tag.restoreFinding, forKey: .type)
            try container.encode(identity, forKey: .finding)
        case .setZonePurpose(let zoneID, let purpose):
            try container.encode(Tag.setZonePurpose, forKey: .type)
            try container.encode(zoneID, forKey: .zoneID)
            try container.encode(purpose, forKey: .purpose)
        case .stand(let itemID, let supportID, let position):
            try container.encode(Tag.stand, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encodeIfPresent(supportID, forKey: .supportID)
            try container.encodeIfPresent(position, forKey: .position)
        case .setSeatHeight(let itemID, let height):
            try container.encode(Tag.setSeatHeight, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encodeIfPresent(height, forKey: .seatHeight)
        }
    }
}

extension AlternativeScope: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case id
    }

    enum Tag: String, Codable, CaseIterable {
        case item
        case zone
        case room
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .item: self = .item(id: try container.decode(String.self, forKey: .id))
        case .zone: self = .zone(id: try container.decode(String.self, forKey: .id))
        case .room: self = .room
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .item(let id):
            try container.encode(Tag.item, forKey: .type)
            try container.encode(id, forKey: .id)
        case .zone(let id):
            try container.encode(Tag.zone, forKey: .type)
            try container.encode(id, forKey: .id)
        case .room:
            try container.encode(Tag.room, forKey: .type)
        }
    }
}
