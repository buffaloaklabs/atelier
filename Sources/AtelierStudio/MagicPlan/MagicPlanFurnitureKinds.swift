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
/// symbol named by a UUID is matched exactly when the table names it: twelve `furniture-…` symbols whose names
/// MagicPlan's public API gave (decision 617). Any other is matched by its category only when the category is a
/// fixture's (`appliances-…`, `plumbing-…`); every other `furniture-…` symbol, and every edited library item
/// (`@edit:`), stays unmapped, since only MagicPlan's library knows what it is. A room update recognizes one as a
/// cabinet by its catalog name when the house holds it (`SymbolNames`; decision 1371).
public enum MagicPlanFurnitureKinds {
    public enum Entry: Sendable, Equatable {
        /// A piece of this kind, its name starting with `words` ("Double bed").
        case kind(FurnitureKind, words: String)
        /// A fixture of the house, not furniture the owner moves: listed apart and never added.
        case notAPiece(words: String)
        /// A fixture of the house that a room update proposes as a `FixedFeature` of this kind (decisions 1045 and
        /// 1371); for the furniture import it is a fixture, as `notAPiece` is.
        case feature(FixedFeature.Kind, words: String)

        /// The words, whatever the entry.
        public var words: String {
            switch self {
            case .kind(_, let words), .notAPiece(let words), .feature(_, let words): words
            }
        }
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
            ("shelvingunit", .shelvingUnit, "Shelving unit"),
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
            ("crib", .crib, "Crib"), ("treadmills", .other, "Treadmill"), ("treadmill", .other, "Treadmill"),
        ]
        for (symbol, kind, words) in kinds { table[symbol] = .kind(kind, words: words) }
        let fixtures: [(String, String)] = [
            ("toilet", "Toilet"), ("bathtub", "Bathtub"), ("bath", "Bath"), ("shower", "Shower"), ("sink", "Sink"),
            ("washbasin", "Washbasin"), ("kitchensink", "Kitchen sink"), ("stove", "Stove"), ("oven", "Oven"),
            ("cooktop", "Cooktop"), ("refrigerator", "Refrigerator"), ("fridge", "Refrigerator"),
            ("dishwasher", "Dishwasher"), ("washingmachine", "Washing machine"), ("washer", "Washer"),
            ("dryer", "Dryer"), ("stairs", "Stairs"), ("staircase", "Staircase"), ("waterheater", "Water heater"),
            // A sink is its own symbol standing in a counter, never a cabinet, and breaks no run (decision 1371).
            ("sinkdouble", "Sink"), ("sinksingle", "Sink"), ("ceilinglight", "Ceiling light"), ("wall", "Wall"),
            ("staircaseupright", "Staircase"),
        ]
        for (symbol, words) in fixtures { table[symbol] = .notAPiece(words: words) }
        // Fixtures a room update proposes as fixed features (decision 1045), cabinets among them, hung ones too (decision
        // 1371). A ceiling light hangs from the ceiling and is no feature, so it stays a fixture.
        let features: [(String, FixedFeature.Kind, String)] = [
            ("fireplace", .fireplace, "Fireplace"), ("radiator", .radiator, "Radiator"), ("column", .column, "Column"),
            ("pillar", .column, "Pillar"), ("furnace", .other, "Furnace"),
            ("kitchencabinet", .baseCabinet, "Base cabinet"), ("basecabinet", .baseCabinet, "Base cabinet"),
            ("basecabinetcarousel", .baseCabinet, "Base cabinet"),
            ("basecabinetadjustable", .baseCabinet, "Base cabinet"),
            ("basecabinetdrawers", .baseCabinet, "Base cabinet"),
            ("basecabinetdrawersadjustable", .baseCabinet, "Base cabinet"),
            ("basecabinetfiller", .baseCabinet, "Base cabinet"), ("counterkitchen", .baseCabinet, "Kitchen counter"),
            ("counterkitchen2", .baseCabinet, "Kitchen counter"), ("kitchenisland", .island, "Kitchen island"),
            ("islandkitchen", .island, "Kitchen island"), ("wallcabinet", .wallCabinet, "Wall cabinet"),
            ("cabinetwithhood", .wallCabinet, "Cabinet with hood"),
        ]
        for (symbol, kind, words) in features { table[symbol] = .feature(kind, words: words) }
        // MagicPlan library symbols named by its public API, lowercased (decision 617).
        let library: [(String, Entry)] = [
            ("furniture-1519e280-8cf4-400e-9ff4-cfce103b5eff", .kind(.diningTable, words: "Dining table")),
            ("furniture-213f35be-c876-4a87-8d78-ad64b7b31c57", .kind(.dresser, words: "Chest of drawers")),
            ("furniture-4358c9fa-f49e-4346-aa0c-c378c9178879", .kind(.bed, words: "Full bed")),
            ("furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", .feature(.shelving, words: "Wall shelf")),
            ("furniture-661c2ba9-1b87-4e86-883f-484a7cb531fb", .kind(.diningTable, words: "Dining table")),
            ("furniture-b2e77462-8a9b-4712-8879-e6b3e4709372", .kind(.bed, words: "King bed")),
            ("furniture-bfeb694b-ad83-4c4a-adf9-8765fd065047", .kind(.bench, words: "Bench")),
            ("furniture-cf19404d-d69c-4599-a9e2-16e0db9b9008", .kind(.sectional, words: "Sectional sofa")),
            ("furniture-d6344045-b235-4836-9605-8903f2852d79", .kind(.armchair, words: "Armchair")),
            ("furniture-e06a776d-dad4-4564-80d7-f0c2ebdad963", .kind(.bookshelf, words: "China cabinet")),
            ("furniture-e5f80d7e-d8c0-455a-a0c8-8b7da74669fd", .kind(.bed, words: "Bunk bed")),
            ("furniture-efd4293a-dfd4-4b7a-a568-ee9d5b023168", .kind(.floorLamp, words: "Floor lamp")),
        ]
        for (symbol, entry) in library { table[symbol] = entry }
        return table
    }()

    /// The library categories whose symbols are fixtures of the house, never pieces (decision 587).
    static let fixtureCategories: [String: Entry] = [
        "appliances": .notAPiece(words: "Appliance"), "plumbing": .notAPiece(words: "Plumbing fixture"),
    ]

    /// The entry for `symbol`, lowercased: matched exactly (a library symbol the table names among them; decision 617),
    /// else by its stem (`stem(of:)`), else, for a library symbol named by a UUID, by a fixture's category; `nil` when
    /// the table does not name it (decision 587). Any symbol holding `@edit:` has no entry: an edited object is never
    /// classified by its prefix or `clonedFrom` (decision 1371).
    public static func entry(for symbol: String) -> Entry? {
        let lowered = symbol.lowercased()
        guard !lowered.contains("@edit:") else { return nil }
        if let entry = table[lowered] { return entry }
        if let entry = table[stem(of: lowered)] { return entry }
        if let match = lowered.wholeMatch(of: uuidSymbol) { return fixtureCategories[String(match.1)] }
        return nil
    }

    /// The cabinet MagicPlan's catalog calls `name` (decision 1371): `Base Cabinet 15"`, `Wall Cabinet (Resizable)`.
    /// The name is trimmed and lowercased, and trailing sizes in inches and parentheses are dropped; `nil` for any
    /// name that is not one of these.
    public static func entry(forCatalogName name: String) -> Entry? {
        var name = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        while let ending = name.firstMatch(of: nameEnding) {
            name = name[..<ending.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch name {
        case "base cabinet", "base drawers", "base filler", "carousel base cabinet", "corner base":
            return .feature(.baseCabinet, words: "Base cabinet")
        case "kitchen counter": return .feature(.baseCabinet, words: "Kitchen counter")
        case "kitchen island": return .feature(.island, words: "Kitchen island")
        case "wall cabinet", "single wall cabinet", "double wall cabinet", "corner wall cabinet":
            return .feature(.wallCabinet, words: "Wall cabinet")
        default: return name.hasSuffix(" corner base") ? .feature(.baseCabinet, words: "Base cabinet") : nil
        }
    }

    /// A size in inches, or a parenthesis, at the end of a catalog name.
    private nonisolated(unsafe) static let nameEnding = /(?:[0-9]+(?:\.[0-9]+)?\s*["\u{2033}\u{201D}]|\([^()]*\))$/

    /// Whether the table names `symbol` itself, lowercased, rather than by its stem or category: a fixture named so is
    /// recommended on a room update's review (decision 1045), and a cabinet however it is named (decision 1371).
    public static func isExact(_ symbol: String) -> Bool {
        table[symbol.lowercased()] != nil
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
