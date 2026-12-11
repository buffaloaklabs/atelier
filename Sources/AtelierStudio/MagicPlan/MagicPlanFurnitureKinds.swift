import AtelierCore
import Foundation

/// MagicPlan's furniture types and what each becomes (decision 573): a `FurnitureKind` with the words a piece's name
/// starts with, or not a piece at all (a fixture such as a bathtub or a staircase). A type the table does not name is
/// unmapped: listed for the owner with its count, never guessed.
///
/// Matching is exact on the symbol, lowercased: no prefixes, no keywords, nothing read from the size. The symbols follow
/// MagicPlan's naming for wall items (`doorhinged`, `windowhung`: lowercase words run together). Which of them the
/// owner's plan uses is not known yet; the owner check (`OwnersPlanFurnitureTests`) lists the plan's types, and the
/// table grows from that list.
public enum MagicPlanFurnitureKinds {
    public enum Entry: Sendable, Equatable {
        /// A piece of this kind, its name starting with `words` ("Double bed").
        case kind(FurnitureKind, words: String)
        /// A fixture of the house, not furniture the owner moves: listed apart and never added.
        case notAPiece(words: String)
    }

    /// Lowercased MagicPlan symbol to entry.
    public static let table: [String: Entry] = {
        var table: [String: Entry] = [:]
        let kinds: [(String, FurnitureKind, String)] = [
            ("sofa", .sofa, "Sofa"), ("couch", .sofa, "Sofa"), ("loveseat", .loveseat, "Loveseat"),
            ("sectionalsofa", .sectional, "Sectional sofa"), ("cornersofa", .sectional, "Corner sofa"),
            ("armchair", .armchair, "Armchair"), ("ottoman", .ottoman, "Ottoman"), ("pouf", .ottoman, "Pouf"),
            ("bench", .bench, "Bench"), ("coffeetable", .coffeeTable, "Coffee table"),
            ("sidetable", .sideTable, "Side table"), ("endtable", .sideTable, "End table"),
            ("consoletable", .consoleTable, "Console table"), ("tvstand", .tvStand, "TV stand"),
            ("tvcabinet", .tvStand, "TV cabinet"), ("tv", .tv, "TV"), ("television", .tv, "TV"),
            ("bookcase", .bookshelf, "Bookcase"), ("bookshelf", .bookshelf, "Bookshelf"), ("rug", .rug, "Rug"),
            ("floorlamp", .floorLamp, "Floor lamp"), ("tablelamp", .tableLamp, "Table lamp"),
            ("plant", .plant, "Plant"),
            ("pottedplant", .plant, "Plant"), ("bed", .bed, "Bed"), ("singlebed", .bed, "Single bed"),
            ("twinbed", .bed, "Twin bed"), ("doublebed", .bed, "Double bed"), ("queenbed", .bed, "Queen bed"),
            ("kingbed", .bed, "King bed"), ("nightstand", .nightstand, "Nightstand"),
            ("bedsidetable", .nightstand, "Bedside table"), ("dresser", .dresser, "Dresser"),
            ("chestofdrawers", .dresser, "Chest of drawers"), ("wardrobe", .wardrobe, "Wardrobe"),
            ("armoire", .wardrobe, "Armoire"), ("desk", .desk, "Desk"), ("deskchair", .deskChair, "Desk chair"),
            ("officechair", .deskChair, "Office chair"), ("diningtable", .diningTable, "Dining table"),
            ("diningchair", .diningChair, "Dining chair"), ("sideboard", .sideboard, "Sideboard"),
            ("buffet", .sideboard, "Buffet"),
        ]
        for (symbol, kind, words) in kinds { table[symbol] = .kind(kind, words: words) }
        let fixtures: [(String, String)] = [
            ("toilet", "Toilet"), ("bathtub", "Bathtub"), ("bath", "Bath"), ("shower", "Shower"), ("sink", "Sink"),
            ("washbasin", "Washbasin"), ("kitchensink", "Kitchen sink"), ("stove", "Stove"), ("oven", "Oven"),
            ("cooktop", "Cooktop"), ("refrigerator", "Refrigerator"), ("fridge", "Refrigerator"),
            ("dishwasher", "Dishwasher"), ("washingmachine", "Washing machine"), ("washer", "Washer"),
            ("dryer", "Dryer"), ("stairs", "Stairs"), ("staircase", "Staircase"), ("pillar", "Pillar"),
            ("column", "Column"), ("kitchencabinet", "Kitchen cabinet"), ("kitchenisland", "Kitchen island"),
            ("fireplace", "Fireplace"), ("radiator", "Radiator"), ("waterheater", "Water heater"),
            ("furnace", "Furnace"),
        ]
        for (symbol, words) in fixtures { table[symbol] = .notAPiece(words: words) }
        return table
    }()

    /// The entry for `symbol`, matched exactly after lowercasing; `nil` when the table does not name it.
    public static func entry(for symbol: String) -> Entry? {
        table[symbol.lowercased()]
    }

    /// Whether `symbol` is one of MagicPlan's library symbols named by a UUID (`furniture-…`, `plumbing-…`), whose
    /// name only MagicPlan's own app knows.
    public static func isLibrarySymbol(_ symbol: String) -> Bool {
        symbol.lowercased().wholeMatch(of: /[a-z]+-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/) != nil
    }
}
