import AtelierCore
import Foundation

/// The item a suggestion was imported for (decision 873): a room, a layout and an item, kept on the import's row so
/// the saved piece can be put on it with Use for….
public struct SuggestionTarget: Sendable, Hashable {
    public var roomSlug: String
    public var variant: String
    public var itemID: String

    public init(roomSlug: String, variant: String, itemID: String) {
        self.roomSlug = roomSlug
        self.variant = variant
        self.itemID = itemID
    }
}

/// Putting a saved piece on the item it was suggested for (decision 873).
public enum SuggestionUse {
    /// The edits that put `piece` on `item`, applied as one step: `setPiece`, and for a rug whose piece is the item's
    /// size the other way round (a page that gives a rug's width across), a quarter turn, so the rug covers the floor
    /// the item did.
    public static func operations(item: PlacedItem, piece: Piece) -> [EditOperation] {
        var operations: [EditOperation] = [.setPiece(itemID: item.id, piece: PieceAssignment(piece))]
        if item.kind == .rug, isTurned(item: item.size, piece: piece.size) {
            operations.append(.rotate(itemID: item.id, yawDegrees: Angle.normalized(item.yawDegrees + 90)))
        }
        return operations
    }

    /// Whether `piece` lies closer to `item` turned a quarter than as it is.
    static func isTurned(item: ItemSize, piece: ItemSize) -> Bool {
        let straight = abs(piece.width - item.width) + abs(piece.depth - item.depth)
        let turned = abs(piece.depth - item.width) + abs(piece.width - item.depth)
        return turned + 1e-9 < straight
    }

    /// The step's name in the Edit menu: "Choose Piece for sofa-1".
    public static func stepName(itemID: String) -> String { "Choose Piece for \(itemID)" }
}
