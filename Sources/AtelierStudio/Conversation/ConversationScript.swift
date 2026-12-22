import AtelierCore
import Foundation

/// Made-up requests with what each reads as, for `ScriptedEditParser`, and made-up pieces a launch adds to the fixture
/// house, so a request finds one to propose (decision 1218).
public struct ConversationScript: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var words: String
        public var parsed: ParsedRequest

        public init(words: String, parsed: ParsedRequest) {
            self.words = words
            self.parsed = parsed
        }
    }

    /// A made-up piece of the house's.
    public struct HousePiece: Codable, Sendable, Equatable {
        public var name: String
        public var kind: FurnitureKind
        public var size: ItemSize

        public init(name: String, kind: FurnitureKind, size: ItemSize) {
            self.name = name
            self.kind = kind
            self.size = size
        }
    }

    public var entries: [Entry]
    public var pieces: [HousePiece]?

    public init(entries: [Entry], pieces: [HousePiece]? = nil) {
        self.entries = entries
        self.pieces = pieces
    }

    /// Adds the script's pieces to `catalog`, each under consideration, its ID made from its name.
    public func addPieces(to catalog: PieceCatalog) throws(PieceCatalogError) {
        for piece in pieces ?? [] {
            try catalog.add(
                PieceDraft(
                    name: piece.name, kind: piece.kind, size: piece.size,
                    notes: "A made-up fixture piece; no such product exists."))
        }
    }

    public static func load(from url: URL) throws -> ConversationScript {
        try ContractCoding.decoder.decode(ConversationScript.self, from: Data(contentsOf: url))
    }
}
