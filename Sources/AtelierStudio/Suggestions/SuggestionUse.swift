import AtelierCore
import Foundation

/// The item a suggestion was imported for (decision 873): a room, a layout and an item, kept on the import's row so
/// the saved piece can be put on it with Use for…; or a group of items (decision 1224), the first named by `itemID`.
public struct SuggestionTarget: Sendable, Hashable {
    public var roomSlug: String
    public var variant: String
    public var itemID: String
    /// The group's other items, in layout order; empty for a single item.
    public var otherItemIDs: [String]

    public init(roomSlug: String, variant: String, itemID: String, otherItemIDs: [String] = []) {
        self.roomSlug = roomSlug
        self.variant = variant
        self.itemID = itemID
        self.otherItemIDs = otherItemIDs
    }

    /// Every item the piece goes on, `itemID` first.
    public var itemIDs: [String] { [itemID] + otherItemIDs }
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

    /// `operations(item:piece:)` for each item, in order, as one step (decision 1224).
    public static func operations(items: [PlacedItem], piece: Piece) -> [EditOperation] {
        items.flatMap { operations(item: $0, piece: piece) }
    }

    /// The step's name in the Edit menu: "Choose Piece for sofa-1".
    public static func stepName(itemID: String) -> String { stepName(itemIDs: [itemID]) }

    /// The step's name for a group (decision 1224): "Choose Piece for sofa-1"; "Choose Piece for armchair-1 and
    /// reading-chair-1"; three or more, "Choose Piece for chair-1 and 4 more".
    public static func stepName(itemIDs: [String]) -> String {
        switch itemIDs.count {
        case 0: "Choose Piece"
        case 1: "Choose Piece for \(itemIDs[0])"
        case 2: "Choose Piece for \(itemIDs[0]) and \(itemIDs[1])"
        default: "Choose Piece for \(itemIDs[0]) and \(itemIDs.count - 1) more"
        }
    }
}
