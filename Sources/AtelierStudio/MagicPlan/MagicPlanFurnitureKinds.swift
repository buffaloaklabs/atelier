import AtelierCore
import Foundation

/// MagicPlan's furniture types and what each becomes (decision 573): a `FurnitureKind` with the words a piece's name
/// starts with, or not a piece at all (a fixture such as a bathtub or a staircase). A type the table does not name is
/// unmapped: listed for the owner with its count, never guessed.
///
/// Matching is on the symbol, lowercased: first exactly, then by its stem, the symbol without a region suffix (`.us`)
/// and without trailing digits, so `couch2` is a `couch` and `basecabinet15.us` a `basecabinet` (decision 587). No
/// prefixes, no keywords, nothing read from the size. The names are MagicPlan's own (lowercase words run together, as in
/// `tablecoffeeround`), taken from the owner check's list of the owner's plan (`OwnersPlanFurnitureTests`). A library
/// symbol named by a UUID is matched by its category only when the category is a fixture's (`appliances-…`,
/// `plumbing-…`); a `furniture-…` symbol stays unmapped, since only MagicPlan's library knows what it is.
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
            ("sectionalsofa", .sectional, "Sectional sofa"), ("sectionalcouch", .sectional, "Sectional sofa"),
            ("cornersofa", .sectional, "Corner sofa"),
            ("armchair", .armchair, "Armchair"), ("ottoman", .ottoman, "Ottoman"), ("pouf", .ottoman, "Pouf"),
            ("bench", .bench, "Bench"), ("coffeetable", .coffeeTable, "Coffee table"),
            ("tablecoffeerectangular", .coffeeTable, "Coffee table"),
            ("tablecoffeeround", .coffeeTable, "Coffee table"),
            ("sidetable", .sideTable, "Side table"), ("endtable", .sideTable, "End table"),
            ("consoletable", .consoleTable, "Console table"), ("tvstand", .tvStand, "TV stand"),
            ("tvcabinet", .tvStand, "TV cabinet"), ("tv", .tv, "TV"), ("television", .tv, "TV"),
            ("bookcase", .bookshelf, "Bookcase"), ("bookshelf", .bookshelf, "Bookshelf"), ("rug", .rug, "Rug"),
            ("carpet", .rug, "Rug"),
            ("shelvingunit", .bookshelf, "Shelving unit"),
            ("floorlamp", .floorLamp, "Floor lamp"), ("tablelamp", .tableLamp, "Table lamp"),
            ("plant", .plant, "Plant"),
            ("pottedplant", .plant, "Plant"), ("treepine", .plant, "Pine tree"), ("bed", .bed, "Bed"),
            ("singlebed", .bed, "Single bed"),
            ("twinbed", .bed, "Twin bed"), ("doublebed", .bed, "Double bed"), ("queenbed", .bed, "Queen bed"),
            ("kingbed", .bed, "King bed"), ("nightstand", .nightstand, "Nightstand"),
            ("bedsidetable", .nightstand, "Bedside table"), ("dresser", .dresser, "Dresser"),
            ("chestofdrawers", .dresser, "Chest of drawers"), ("wardrobe", .wardrobe, "Wardrobe"),
            ("2doorswardrobe", .wardrobe, "Wardrobe"),
            ("armoire", .wardrobe, "Armoire"), ("desk", .desk, "Desk"), ("deskwithchair", .desk, "Desk"),
            ("deskchair", .deskChair, "Desk chair"),
            ("officechair", .deskChair, "Office chair"), ("diningtable", .diningTable, "Dining table"),
            ("tableroundining", .diningTable, "Round dining table"),
            ("tablerounddining", .diningTable, "Round dining table"),
            ("diningchair", .diningChair, "Dining chair"), ("sideboard", .sideboard, "Sideboard"),
            ("buffet", .sideboard, "Buffet"), ("woodtable", .diningTable, "Dining table"),
            ("crib", .other, "Crib"), ("treadmills", .other, "Treadmill"), ("treadmill", .other, "Treadmill"),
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
            ("furnace", "Furnace"), ("basecabinet", "Base cabinet"), ("basecabinetcarousel", "Base cabinet"),
            ("basecabinetadjustable", "Base cabinet"), ("basecabinetdrawers", "Base cabinet"),
            ("basecabinetdrawersadjustable", "Base cabinet"), ("basecabinetfiller", "Cabinet filler"),
            ("wallcabinet", "Wall cabinet"), ("cabinetwithhood", "Cabinet with hood"),
            ("counterkitchen", "Kitchen counter"), ("islandkitchen", "Kitchen island"),
            ("sinkdouble", "Double sink"), ("sinksingle", "Sink"), ("ceilinglight", "Ceiling light"),
            ("wall", "Wall"), ("staircaseupright", "Staircase"),
        ]
        for (symbol, words) in fixtures { table[symbol] = .notAPiece(words: words) }
        return table
    }()

    /// The library categories whose symbols are fixtures of the house, never pieces (decision 587).
    static let fixtureCategories: [String: Entry] = [
        "appliances": .notAPiece(words: "Appliance"), "plumbing": .notAPiece(words: "Plumbing fixture"),
    ]

    /// The entry for `symbol`, lowercased: matched exactly, else by its stem (`stem(of:)`), else, for a library symbol
    /// named by a UUID, by a fixture's category; `nil` when the table does not name it (decision 587).
    public static func entry(for symbol: String) -> Entry? {
        let lowered = symbol.lowercased()
        if let entry = table[lowered] { return entry }
        if let entry = table[stem(of: lowered)] { return entry }
        if let match = lowered.wholeMatch(of: uuidSymbol) { return fixtureCategories[String(match.1)] }
        return nil
    }

    /// `symbol` without a region suffix (`.us`) and then without trailing digits: `basecabinet15.us` to `basecabinet`.
    static func stem(of symbol: String) -> String {
        var stem = Substring(symbol)
        if let dot = stem.lastIndex(of: "."), stem[stem.index(after: dot)...].allSatisfy(\.isLetter) {
            stem = stem[..<dot]
        }
        while let last = stem.last, last.isASCII, last.isNumber { stem.removeLast() }
        return String(stem)
    }

    private nonisolated(unsafe) static let uuidSymbol = /([a-z]+)-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/

    /// Whether `symbol` is one of MagicPlan's library symbols, whose name only MagicPlan's own app knows: one named by a
    /// UUID (`furniture-…`, `plumbing-…`), or a library item the owner edited (`<id>@edit:<uuid>`; decision 587).
    public static func isLibrarySymbol(_ symbol: String) -> Bool {
        let lowered = symbol.lowercased()
        return lowered.wholeMatch(of: uuidSymbol) != nil || lowered.wholeMatch(of: /[0-9a-z]+@edit:[0-9a-z-]+/) != nil
    }
}
