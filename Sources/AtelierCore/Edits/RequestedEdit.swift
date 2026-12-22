import Foundation

// What an owner's request asks, in Core's terms (decision 1203): IDs, directions and lengths Core has read, never a
// position, yaw or size. The resolver turns each into `EditOperation`s, which go through `EditApplier`. Every enum
// encodes as `{"type": "<case>", …fields}`.

/// Which way a requested move goes.
public enum MoveDirection: Sendable, Equatable, Codable {
    case towardWall(wallID: String)
    case towardItem(itemID: String)
    case awayFromItem(itemID: String)
    /// In the item's own frame: forward is local +z, right local +x.
    case left, right, forward, back

    private enum CodingKeys: String, CodingKey {
        case type
        case wallID
        case itemID
    }

    private enum Tag: String, Codable {
        case towardWall, towardItem, awayFromItem, left, right, forward, back
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .towardWall: self = .towardWall(wallID: try container.decode(String.self, forKey: .wallID))
        case .towardItem: self = .towardItem(itemID: try container.decode(String.self, forKey: .itemID))
        case .awayFromItem: self = .awayFromItem(itemID: try container.decode(String.self, forKey: .itemID))
        case .left: self = .left
        case .right: self = .right
        case .forward: self = .forward
        case .back: self = .back
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .towardWall(let wallID):
            try container.encode(Tag.towardWall, forKey: .type)
            try container.encode(wallID, forKey: .wallID)
        case .towardItem(let itemID):
            try container.encode(Tag.towardItem, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .awayFromItem(let itemID):
            try container.encode(Tag.awayFromItem, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .left: try container.encode(Tag.left, forKey: .type)
        case .right: try container.encode(Tag.right, forKey: .type)
        case .forward: try container.encode(Tag.forward, forKey: .type)
        case .back: try container.encode(Tag.back, forKey: .type)
        }
    }
}

/// What a requested turn faces, or how far it turns.
public enum TurnTarget: Sendable, Equatable, Codable {
    case faceItem(itemID: String)
    case faceOpening(openingID: String)
    case faceWall(wallID: String)
    /// Left is counterclockwise seen from above: +90°.
    case quarterLeft, quarterRight, half

    private enum CodingKeys: String, CodingKey {
        case type
        case itemID
        case openingID
        case wallID
    }

    private enum Tag: String, Codable {
        case faceItem, faceOpening, faceWall, quarterLeft, quarterRight, half
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .faceItem: self = .faceItem(itemID: try container.decode(String.self, forKey: .itemID))
        case .faceOpening: self = .faceOpening(openingID: try container.decode(String.self, forKey: .openingID))
        case .faceWall: self = .faceWall(wallID: try container.decode(String.self, forKey: .wallID))
        case .quarterLeft: self = .quarterLeft
        case .quarterRight: self = .quarterRight
        case .half: self = .half
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .faceItem(let itemID):
            try container.encode(Tag.faceItem, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .faceOpening(let openingID):
            try container.encode(Tag.faceOpening, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
        case .faceWall(let wallID):
            try container.encode(Tag.faceWall, forKey: .type)
            try container.encode(wallID, forKey: .wallID)
        case .quarterLeft: try container.encode(Tag.quarterLeft, forKey: .type)
        case .quarterRight: try container.encode(Tag.quarterRight, forKey: .type)
        case .half: try container.encode(Tag.half, forKey: .type)
        }
    }
}

/// What a requested resize asks.
public enum ResizeRequest: Sendable, Equatable, Codable {
    case smaller, larger
    /// Meters, parsed by Core; nil keeps that dimension.
    case size(width: Double?, depth: Double?, height: Double?)
    /// Meters added to each dimension, negative to take away, read by Core from "6 inches narrower"; nil keeps it.
    case by(width: Double?, depth: Double?, height: Double?)

    private enum CodingKeys: String, CodingKey {
        case type
        case width
        case depth
        case height
    }

    private enum Tag: String, Codable {
        case smaller, larger, size, by
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .smaller: self = .smaller
        case .larger: self = .larger
        case .size:
            self = .size(
                width: try container.decodeIfPresent(Double.self, forKey: .width),
                depth: try container.decodeIfPresent(Double.self, forKey: .depth),
                height: try container.decodeIfPresent(Double.self, forKey: .height))
        case .by:
            self = .by(
                width: try container.decodeIfPresent(Double.self, forKey: .width),
                depth: try container.decodeIfPresent(Double.self, forKey: .depth),
                height: try container.decodeIfPresent(Double.self, forKey: .height))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .smaller: try container.encode(Tag.smaller, forKey: .type)
        case .larger: try container.encode(Tag.larger, forKey: .type)
        case .size(let width, let depth, let height), .by(let width, let depth, let height):
            var tag = Tag.size
            if case .by = self { tag = .by }
            try container.encode(tag, forKey: .type)
            try container.encodeIfPresent(width, forKey: .width)
            try container.encodeIfPresent(depth, forKey: .depth)
            try container.encodeIfPresent(height, forKey: .height)
        }
    }
}

/// What a requested swap's replacement must be.
public struct SwapConstraint: Sendable, Equatable, Codable {
    public enum SizeWord: String, Sendable, Codable, CaseIterable {
        case narrower, shallower, lower, smaller, larger
    }

    public var sizeWords: [SizeWord]
    /// As the owner wrote it; the resolver parses it.
    public var priceCeiling: String?
    public var profileID: String?
    /// Leftover words, lowercased, for name matching.
    public var otherWords: [String]
    /// The owner's phrase, kept in `.swap`'s `constraint`.
    public var words: String

    public init(sizeWords: [SizeWord], priceCeiling: String?, profileID: String?, otherWords: [String], words: String) {
        self.sizeWords = sizeWords
        self.priceCeiling = priceCeiling
        self.profileID = profileID
        self.otherWords = otherWords
        self.words = words
    }
}

/// What a requested add asks for: a kind, and where it goes. No size: the resolver sizes it.
public struct AddRequest: Sendable, Equatable, Codable {
    public var kind: FurnitureKind
    public var zoneID: String?
    public var besideItemID: String?
    public var pieceID: String?

    public init(kind: FurnitureKind, zoneID: String?, besideItemID: String?, pieceID: String?) {
        self.kind = kind
        self.zoneID = zoneID
        self.besideItemID = besideItemID
        self.pieceID = pieceID
    }
}

/// One edit an owner's request asks for, in Core's terms.
public enum RequestedEdit: Sendable, Equatable, Codable {
    /// Meters; nil means the default step.
    case move(itemID: String, direction: MoveDirection, distance: Double?)
    case rotate(itemID: String, target: TurnTarget)
    case resize(itemID: String, request: ResizeRequest)
    case remove(itemID: String)
    case lock(itemID: String)
    case unlock(itemID: String)
    case swap(itemID: String, constraint: SwapConstraint)
    case add(AddRequest)
    case restyle(profileID: String, instruction: String)
    case changeZoneIntent(zoneID: String, purpose: ZonePurpose)
    case tryAlternative(scope: AlternativeScope)

    /// True for the edits a search resolves: swap, add, restyle, changeZoneIntent and tryAlternative.
    public var isResolvedBySearch: Bool {
        switch self {
        case .swap, .add, .restyle, .changeZoneIntent, .tryAlternative: true
        case .move, .rotate, .resize, .remove, .lock, .unlock: false
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case itemID
        case direction
        case distance
        case target
        case request
        case constraint
        case profileID
        case instruction
        case zoneID
        case purpose
        case scope
    }

    private enum Tag: String, Codable {
        case move, rotate, resize, remove, lock, unlock, swap, add, restyle, changeZoneIntent, tryAlternative
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func itemID() throws -> String { try container.decode(String.self, forKey: .itemID) }
        switch try container.decode(Tag.self, forKey: .type) {
        case .move:
            self = .move(
                itemID: try itemID(), direction: try container.decode(MoveDirection.self, forKey: .direction),
                distance: try container.decodeIfPresent(Double.self, forKey: .distance))
        case .rotate:
            self = .rotate(itemID: try itemID(), target: try container.decode(TurnTarget.self, forKey: .target))
        case .resize:
            self = .resize(itemID: try itemID(), request: try container.decode(ResizeRequest.self, forKey: .request))
        case .remove: self = .remove(itemID: try itemID())
        case .lock: self = .lock(itemID: try itemID())
        case .unlock: self = .unlock(itemID: try itemID())
        case .swap:
            self = .swap(
                itemID: try itemID(), constraint: try container.decode(SwapConstraint.self, forKey: .constraint))
        case .add: self = .add(try container.decode(AddRequest.self, forKey: .request))
        case .restyle:
            self = .restyle(
                profileID: try container.decode(String.self, forKey: .profileID),
                instruction: try container.decode(String.self, forKey: .instruction))
        case .changeZoneIntent:
            self = .changeZoneIntent(
                zoneID: try container.decode(String.self, forKey: .zoneID),
                purpose: try container.decode(ZonePurpose.self, forKey: .purpose))
        case .tryAlternative:
            self = .tryAlternative(scope: try container.decode(AlternativeScope.self, forKey: .scope))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .move(let itemID, let direction, let distance):
            try container.encode(Tag.move, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(direction, forKey: .direction)
            try container.encodeIfPresent(distance, forKey: .distance)
        case .rotate(let itemID, let target):
            try container.encode(Tag.rotate, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(target, forKey: .target)
        case .resize(let itemID, let request):
            try container.encode(Tag.resize, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(request, forKey: .request)
        case .remove(let itemID):
            try container.encode(Tag.remove, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .lock(let itemID):
            try container.encode(Tag.lock, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .unlock(let itemID):
            try container.encode(Tag.unlock, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
        case .swap(let itemID, let constraint):
            try container.encode(Tag.swap, forKey: .type)
            try container.encode(itemID, forKey: .itemID)
            try container.encode(constraint, forKey: .constraint)
        case .add(let request):
            try container.encode(Tag.add, forKey: .type)
            try container.encode(request, forKey: .request)
        case .restyle(let profileID, let instruction):
            try container.encode(Tag.restyle, forKey: .type)
            try container.encode(profileID, forKey: .profileID)
            try container.encode(instruction, forKey: .instruction)
        case .changeZoneIntent(let zoneID, let purpose):
            try container.encode(Tag.changeZoneIntent, forKey: .type)
            try container.encode(zoneID, forKey: .zoneID)
            try container.encode(purpose, forKey: .purpose)
        case .tryAlternative(let scope):
            try container.encode(Tag.tryAlternative, forKey: .type)
            try container.encode(scope, forKey: .scope)
        }
    }
}

/// What a request comes to: the edits Core could read, with an issue for each edit or field it dropped, or one
/// question back to the owner.
public enum ParsedRequest: Sendable, Equatable, Codable {
    case edits([RequestedEdit], dropped: [ValidationIssue])
    case question(String)

    private enum CodingKeys: String, CodingKey {
        case type
        case edits
        case dropped
        case question
    }

    private enum Tag: String, Codable {
        case edits, question
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .edits:
            self = .edits(
                try container.decode([RequestedEdit].self, forKey: .edits),
                dropped: try container.decodeIfPresent([ValidationIssue].self, forKey: .dropped) ?? [])
        case .question:
            self = .question(try container.decode(String.self, forKey: .question))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .edits(let edits, let dropped):
            try container.encode(Tag.edits, forKey: .type)
            try container.encode(edits, forKey: .edits)
            try container.encode(dropped, forKey: .dropped)
        case .question(let question):
            try container.encode(Tag.question, forKey: .type)
            try container.encode(question, forKey: .question)
        }
    }
}
