import AtelierCore
import Foundation

/// What a change asked for in the headset says on the piece's card (decision 2110).
public enum ChangeText {
    public static let gone = "This piece is no longer in the layout."
    public static let notRead = "I could not make sense of that. Try saying it another way."
    public static let onlyThisPiece = "I can change this piece. Use your Mac for the rest of the room."
    public static let noCatalogs = "Your Mac has no catalogs to look in. Add one in its Settings, under Catalogs."
    public static let noWallArt = "Wall art can't be changed from here yet. Use your Mac for it."

    private static func kinds(_ kind: FurnitureKind) -> String {
        SuggestionText.plural(ItemFactory.words(kind).lowercased())
    }

    /// "Looking for sofas…"
    public static func line(_ step: PieceChangeStep) -> String {
        switch step {
        case .reading: "Reading what you said…"
        case .looking(let kind): "Looking for \(kinds(kind))…"
        case .fetchingModel: "Getting its model…"
        case .makingModel: "Making its model, a minute or two…"
        }
    }

    /// "Harbor Sofa, sofa, 7′ 3″ × 3′ 1″ × 2′ 9″"
    static func current(_ name: String, item: PlacedItem) -> String {
        "\(name), \(ItemFactory.words(item.kind).lowercased()), \(SuggestionText.size(item.size))"
    }

    static func noneFound(_ kind: FurnitureKind, another: Bool) -> String {
        another
            ? "I found no other \(kinds(kind)) like that in your catalogs."
            : "I found no \(kinds(kind)) like that in your catalogs."
    }

    static func noneUsable(_ kind: FurnitureKind) -> String {
        "I found \(kinds(kind)) like that, but could not get a model of any."
    }

    static func notMade(_ name: String, _ reason: String) -> String {
        "\(name) could not be shown: \(reason)"
    }
}
