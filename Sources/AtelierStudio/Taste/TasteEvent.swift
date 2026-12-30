import AtelierCore
import Foundation

/// One choice of the owner's: a line of `ATELIER_DATA_DIR/taste/choices.jsonl` (decision 1243).
///
/// It holds no layout, room geometry or product name, and no text the owner wrote but a rating's note. The house is
/// named by a digest (`TasteHouseKey`) and the room by its slug.
public struct TasteEvent: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// A session of hand edits to a designer's or a critic's result.
    public struct HandEdit: Codable, Sendable, Equatable {
        /// The run that made the layout edited.
        public var run: String
        public var before: TendencyReadings
        public var after: TendencyReadings
        /// The names of the `EditOperation` cases used, sorted, each once.
        public var operations: [String]
        /// The kinds of the items edited, sorted by raw value, each once.
        public var itemKinds: [FurnitureKind]

        /// `operations` and `itemKinds` may come in any order and repeat.
        public init(
            run: String, before: TendencyReadings, after: TendencyReadings, operations: [String],
            itemKinds: [FurnitureKind]
        ) {
            self.run = run
            self.before = before
            self.after = after
            self.operations = Set(operations).sorted()
            self.itemKinds = Set(itemKinds).sorted { $0.rawValue < $1.rawValue }
        }
    }

    /// A layout's rating set, changed or cleared.
    public struct Rating: Codable, Sendable, Equatable {
        /// 1 to 5; `nil` clears the rating. A rating with any other number is not written and does not decode.
        public var stars: Int?
        /// The owner's own words, empty with none.
        public var note: String
        public var snapshot: TasteSnapshot
        /// The eval run's directory name, for an imported rating; `nil` for one set in the studio.
        public var evalRun: String?

        public init(stars: Int?, note: String, snapshot: TasteSnapshot, evalRun: String? = nil) {
            self.stars = stars
            self.note = note
            self.snapshot = snapshot
            self.evalRun = evalRun
        }

        private enum CodingKeys: String, CodingKey {
            case stars, note, snapshot, evalRun
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            stars = try container.decodeIfPresent(Int.self, forKey: .stars)
            note = try container.decode(String.self, forKey: .note)
            snapshot = try container.decode(TasteSnapshot.self, forKey: .snapshot)
            evalRun = try container.decodeIfPresent(String.self, forKey: .evalRun)
            if let refusal = stars.flatMap(TasteRatings.Entry.refusal(ofStars:)) {
                throw DecodingError.dataCorruptedError(forKey: .stars, in: container, debugDescription: refusal)
            }
        }
    }

    /// A suggested product used, dismissed or shown again, without its name.
    public struct Product: Codable, Sendable, Equatable {
        public var kind: FurnitureKind
        public var maker: String?
        /// The profiles its style was judged typical of.
        public var typicalOf: [String]

        public init(kind: FurnitureKind, maker: String?, typicalOf: [String]) {
            self.kind = kind
            self.maker = maker
            self.typicalOf = typicalOf
        }
    }

    /// A thumb given to a piece in the headset, or taken back, without the piece's name (decision 2121).
    public struct PieceThumb: Codable, Sendable, Equatable {
        public var kind: FurnitureKind
        public var maker: String?
        /// The profiles the piece's style reading calls it typical of.
        public var typicalOf: [String]
        /// Nil for a thumb taken back.
        public var isUp: Bool?

        public init(kind: FurnitureKind, maker: String?, typicalOf: [String], isUp: Bool?) {
            self.kind = kind
            self.maker = maker
            self.typicalOf = typicalOf
            self.isUp = isUp
        }
    }

    /// The style the owner chose for a piece, without the piece's name.
    public struct PieceStyleChoice: Codable, Sendable, Equatable {
        public var kind: FurnitureKind
        /// Profile IDs.
        public var typical: [String]
        public var compatible: [String]

        public init(kind: FurnitureKind, typical: [String], compatible: [String]) {
            self.kind = kind
            self.typical = typical
            self.compatible = compatible
        }
    }

    /// What the owner did, encoded as `{"type": "<case>", …fields}`.
    public enum Kind: Sendable, Equatable {
        /// A run's result the owner kept.
        case kept(TasteSnapshot, run: String)
        /// A run's result the owner deleted.
        case discarded(TasteSnapshot, run: String)
        case handEdited(HandEdit)
        case rated(Rating)
        case suggestionUsed(Product)
        case suggestionDismissed(Product)
        /// A dismissed product shown again, which takes its dismissal back (`TasteEvidence.dismissedProducts(from:)`,
        /// decision 2101).
        case suggestionShownAgain(Product)
        case pieceStyleChosen(PieceStyleChoice)
        case pieceThumb(PieceThumb)
    }

    public var schemaVersion: Int
    public var date: Date
    /// `TasteHouseKey.of(houseName:)`, or `TasteHouseKey.evalRuns`.
    public var house: String
    /// The room's slug; empty for a piece's style chosen with no room open.
    public var room: String
    public var roomType: RoomType
    /// The layout's variant name for `kept` and `discarded`, whose names the designer makes, and an outcome's key for a
    /// rating imported from an eval run. It is `nil` for a rating set in the studio and for a hand edit, since the owner
    /// may have named the variant and the log holds no text of theirs but the note.
    public var variant: String?
    public var kind: Kind

    public init(date: Date, house: String, room: String, roomType: RoomType, variant: String? = nil, kind: Kind) {
        self.schemaVersion = Self.currentSchemaVersion
        self.date = date
        self.house = house
        self.room = room
        self.roomType = roomType
        self.variant = variant
        self.kind = kind
    }
}

extension TasteEvent.Kind: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case snapshot
        case run
    }

    private enum Tag: String, Codable {
        case kept
        case discarded
        case handEdited
        case rated
        case suggestionUsed
        case suggestionDismissed
        case suggestionShownAgain
        case pieceStyleChosen
        case pieceThumb
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .kept:
            self = .kept(
                try container.decode(TasteSnapshot.self, forKey: .snapshot),
                run: try container.decode(String.self, forKey: .run))
        case .discarded:
            self = .discarded(
                try container.decode(TasteSnapshot.self, forKey: .snapshot),
                run: try container.decode(String.self, forKey: .run))
        case .handEdited: self = .handEdited(try TasteEvent.HandEdit(from: decoder))
        case .rated: self = .rated(try TasteEvent.Rating(from: decoder))
        case .suggestionUsed: self = .suggestionUsed(try TasteEvent.Product(from: decoder))
        case .suggestionDismissed: self = .suggestionDismissed(try TasteEvent.Product(from: decoder))
        case .suggestionShownAgain: self = .suggestionShownAgain(try TasteEvent.Product(from: decoder))
        case .pieceStyleChosen: self = .pieceStyleChosen(try TasteEvent.PieceStyleChoice(from: decoder))
        case .pieceThumb: self = .pieceThumb(try TasteEvent.PieceThumb(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        func encode(_ tag: Tag, _ snapshot: TasteSnapshot, run: String) throws {
            try container.encode(tag, forKey: .type)
            try container.encode(snapshot, forKey: .snapshot)
            try container.encode(run, forKey: .run)
        }
        // The fields of the others are written beside the type, by the value itself.
        func encode(_ tag: Tag, _ fields: some Encodable) throws {
            try container.encode(tag, forKey: .type)
            try fields.encode(to: encoder)
        }
        switch self {
        case .kept(let snapshot, let run): try encode(.kept, snapshot, run: run)
        case .discarded(let snapshot, let run): try encode(.discarded, snapshot, run: run)
        case .handEdited(let edit): try encode(.handEdited, edit)
        case .rated(let rating): try encode(.rated, rating)
        case .suggestionUsed(let product): try encode(.suggestionUsed, product)
        case .suggestionDismissed(let product): try encode(.suggestionDismissed, product)
        case .suggestionShownAgain(let product): try encode(.suggestionShownAgain, product)
        case .pieceStyleChosen(let choice): try encode(.pieceStyleChosen, choice)
        case .pieceThumb(let thumb): try encode(.pieceThumb, thumb)
        }
    }
}
