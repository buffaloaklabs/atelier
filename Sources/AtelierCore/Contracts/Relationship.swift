import Foundation

/// How one item relates to another item or to part of the room in a design intent.
///
/// `item`, `items` and `rug` are item IDs from the intent; `target` is any `FocalPoint`. A `nil` range means the rule
/// defaults apply. Encodes as `{"type": "<case>", …fields}`.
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
    }

    enum Tag: String, Codable, CaseIterable {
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
        }
    }
}
