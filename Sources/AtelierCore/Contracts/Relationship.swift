import Foundation

/// How one item relates to another item or to part of the room in a design intent.
///
/// `item`, `items`, `rug` and `desk` are item IDs from the intent or its kept items; `target` is any `FocalPoint`. A
/// `nil` range means the rule defaults apply. Encodes as `{"type": "<case>", …fields}`.
///
/// Each relation has a sense, which the solver never breaks, and, where it carries numbers, preferences, which rank
/// layouts whose soft scores tie. `RelationGeometry.check` measures both; `ARCHITECTURE.md` ("Relations") tabulates
/// them. "Left of" and "right of" are `beside` with `side` `left` or `right`; "far" is `awayFrom`.
public enum Relationship: Sendable, Equatable {
    /// Which side of the target, as seen by someone standing in front of it looking at its front.
    public enum Side: String, Codable, Sendable, CaseIterable {
        case left
        case right
        case either
    }

    /// Which of the items' legs rest on the rug.
    public enum RugLegs: String, Codable, Sendable, CaseIterable {
        case all
        case front
        /// The items sit next to the rug, not on it.
        case off
    }

    case faces(item: String, target: FocalPoint, distanceRange: LengthRange?)
    /// Back against a wall: the named one, or any when `wallID` is `nil`.
    case againstWall(item: String, wallID: String?)
    case centeredOn(item: String, target: FocalPoint)
    case inFrontOf(item: String, target: FocalPoint, gapRange: LengthRange?)
    case beside(item: String, target: FocalPoint, side: Side, gapRange: LengthRange?)
    case flanking(items: [String], target: FocalPoint)
    case onRug(items: [String], rug: String, legs: RugLegs)
    case near(item: String, target: FocalPoint, maxDistance: Double)
    case awayFrom(item: String, target: FocalPoint, minDistance: Double)
    /// Chairs around a table.
    case around(items: [String], target: FocalPoint)
    /// Out in the room: every point of the footprint at least `minimumPassageWidth` from every wall and floor-blocking
    /// fixed feature.
    case inRoom(item: String)
    /// In a corner: two adjacent walls meeting at an interior angle under 180°, or any such corner when `wallIDs` is
    /// `nil`.
    case inCorner(item: String, wallIDs: [String]?)
    /// Facing the focal point of the item's zone, as `seatingFacesFocal` judges it.
    case facesFocalPoint(item: String, distanceRange: LengthRange?)
    /// A desk chair pulled up to its desk, as `deskChairAtDesk` judges it.
    case seatedAt(item: String, desk: String)
}

extension Relationship {
    /// The items this relation places: `item`, or each of `items`, and for `onRug` the rug too.
    public var subjects: [String] {
        switch self {
        case .faces(let item, _, _), .againstWall(let item, _), .centeredOn(let item, _), .inFrontOf(let item, _, _),
            .beside(let item, _, _, _), .near(let item, _, _), .awayFrom(let item, _, _), .inRoom(let item),
            .inCorner(let item, _), .facesFocalPoint(let item, _), .seatedAt(let item, _):
            [item]
        case .flanking(let items, _), .around(let items, _):
            items
        case .onRug(let items, let rug, _):
            items + [rug]
        }
    }

    /// Every item ID the relation names: its subjects, the desk, and an item it targets.
    public var itemIDs: [String] {
        var ids = subjects
        switch self {
        case .seatedAt(_, let desk): ids.append(desk)
        default: break
        }
        if case .item(let id) = target { ids.append(id) }
        return ids
    }

    /// The part of the plan the relation refers to, when it names one.
    public var target: FocalPoint? {
        switch self {
        case .faces(_, let target, _), .centeredOn(_, let target), .inFrontOf(_, let target, _),
            .beside(_, let target, _, _), .flanking(_, let target), .near(_, let target, _),
            .awayFrom(_, let target, _), .around(_, let target):
            target
        case .againstWall, .onRug, .inRoom, .inCorner, .facesFocalPoint, .seatedAt:
            nil
        }
    }
}

extension Relationship: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case item
        case items
        case target
        case distanceRange
        case wallID
        case gapRange
        case side
        case rug
        case legs
        case maxDistance
        case minDistance
        case wallIDs
        case desk
    }

    /// The name of each relation, as `type` encodes it and as a model writes it.
    public enum Tag: String, Codable, Sendable, CaseIterable {
        case faces
        case againstWall
        case centeredOn
        case inFrontOf
        case beside
        case flanking
        case onRug
        case near
        case awayFrom
        case around
        case inRoom
        case inCorner
        case facesFocalPoint
        case seatedAt
    }

    /// The case's name, as `type` encodes it.
    public var tag: Tag {
        switch self {
        case .faces: .faces
        case .againstWall: .againstWall
        case .centeredOn: .centeredOn
        case .inFrontOf: .inFrontOf
        case .beside: .beside
        case .flanking: .flanking
        case .onRug: .onRug
        case .near: .near
        case .awayFrom: .awayFrom
        case .around: .around
        case .inRoom: .inRoom
        case .inCorner: .inCorner
        case .facesFocalPoint: .facesFocalPoint
        case .seatedAt: .seatedAt
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func item() throws -> String { try container.decode(String.self, forKey: .item) }
        func items() throws -> [String] { try container.decode([String].self, forKey: .items) }
        func target() throws -> FocalPoint { try container.decode(FocalPoint.self, forKey: .target) }
        func range(_ key: CodingKeys) throws -> LengthRange? {
            try container.decodeIfPresent(LengthRange.self, forKey: key)
        }

        switch try container.decode(Tag.self, forKey: .type) {
        case .faces:
            self = .faces(item: try item(), target: try target(), distanceRange: try range(.distanceRange))
        case .againstWall:
            self = .againstWall(item: try item(), wallID: try container.decodeIfPresent(String.self, forKey: .wallID))
        case .centeredOn:
            self = .centeredOn(item: try item(), target: try target())
        case .inFrontOf:
            self = .inFrontOf(item: try item(), target: try target(), gapRange: try range(.gapRange))
        case .beside:
            self = .beside(
                item: try item(), target: try target(), side: try container.decode(Side.self, forKey: .side),
                gapRange: try range(.gapRange))
        case .flanking:
            self = .flanking(items: try items(), target: try target())
        case .onRug:
            self = .onRug(
                items: try items(), rug: try container.decode(String.self, forKey: .rug),
                legs: try container.decode(RugLegs.self, forKey: .legs))
        case .near:
            self = .near(
                item: try item(), target: try target(),
                maxDistance: try container.decode(Double.self, forKey: .maxDistance))
        case .awayFrom:
            self = .awayFrom(
                item: try item(), target: try target(),
                minDistance: try container.decode(Double.self, forKey: .minDistance))
        case .around:
            self = .around(items: try items(), target: try target())
        case .inRoom:
            self = .inRoom(item: try item())
        case .inCorner:
            self = .inCorner(item: try item(), wallIDs: try container.decodeIfPresent([String].self, forKey: .wallIDs))
        case .facesFocalPoint:
            self = .facesFocalPoint(item: try item(), distanceRange: try range(.distanceRange))
        case .seatedAt:
            self = .seatedAt(item: try item(), desk: try container.decode(String.self, forKey: .desk))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .faces(let item, let target, let distanceRange):
            try container.encode(Tag.faces, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
            try container.encodeIfPresent(distanceRange, forKey: .distanceRange)
        case .againstWall(let item, let wallID):
            try container.encode(Tag.againstWall, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encodeIfPresent(wallID, forKey: .wallID)
        case .centeredOn(let item, let target):
            try container.encode(Tag.centeredOn, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
        case .inFrontOf(let item, let target, let gapRange):
            try container.encode(Tag.inFrontOf, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
            try container.encodeIfPresent(gapRange, forKey: .gapRange)
        case .beside(let item, let target, let side, let gapRange):
            try container.encode(Tag.beside, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
            try container.encode(side, forKey: .side)
            try container.encodeIfPresent(gapRange, forKey: .gapRange)
        case .flanking(let items, let target):
            try container.encode(Tag.flanking, forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encode(target, forKey: .target)
        case .onRug(let items, let rug, let legs):
            try container.encode(Tag.onRug, forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encode(rug, forKey: .rug)
            try container.encode(legs, forKey: .legs)
        case .near(let item, let target, let maxDistance):
            try container.encode(Tag.near, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
            try container.encode(maxDistance, forKey: .maxDistance)
        case .awayFrom(let item, let target, let minDistance):
            try container.encode(Tag.awayFrom, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(target, forKey: .target)
            try container.encode(minDistance, forKey: .minDistance)
        case .around(let items, let target):
            try container.encode(Tag.around, forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encode(target, forKey: .target)
        case .inRoom(let item):
            try container.encode(Tag.inRoom, forKey: .type)
            try container.encode(item, forKey: .item)
        case .inCorner(let item, let wallIDs):
            try container.encode(Tag.inCorner, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encodeIfPresent(wallIDs, forKey: .wallIDs)
        case .facesFocalPoint(let item, let distanceRange):
            try container.encode(Tag.facesFocalPoint, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encodeIfPresent(distanceRange, forKey: .distanceRange)
        case .seatedAt(let item, let desk):
            try container.encode(Tag.seatedAt, forKey: .type)
            try container.encode(item, forKey: .item)
            try container.encode(desk, forKey: .desk)
        }
    }
}
