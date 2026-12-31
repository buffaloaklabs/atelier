import AtelierCore
import Foundation

/// What a source's category makes of a product (the suggestions design, 5.2).
public enum SuggestionKindReading: Codable, Sendable, Equatable, Hashable {
    case kind(FurnitureKind)
    case notFurniture
    /// The table does not name the category: the kind proposer is asked, and its answer is marked proposed.
    case unmapped

    public var kind: FurnitureKind? {
        if case .kind(let kind) = self { return kind }
        return nil
    }
}

/// A category path's last segment to a kind, in the pattern of `MagicPlanFurnitureKinds` (decision 868): a kind, not
/// furniture, or unmapped, never guessed. Segments are folded as `DatasetText.words` folds and run together, so
/// "Accent Chairs" and "accent-chairs" agree.
public enum SuggestionKindTable {
    public static let kinds: [String: FurnitureKind] = {
        let entries: [(FurnitureKind, [String])] = [
            (.sofa, ["sofas", "sofa", "couches", "couch"]), (.loveseat, ["loveseats", "loveseat"]),
            (.sectional, ["sectionals", "sectional", "sectional sofas"]),
            (.armchair, ["accent chairs", "armchairs", "armchair", "lounge chairs", "club chairs"]),
            (.ottoman, ["ottomans", "poufs", "ottomans and poufs"]), (.bench, ["benches"]),
            (.coffeeTable, ["coffee tables"]), (.sideTable, ["side tables", "end tables", "accent tables"]),
            (.consoleTable, ["console tables"]), (.tvStand, ["tv stands", "media consoles"]),
            (.bookshelf, ["bookcases", "bookshelves"]), (.shelvingUnit, ["shelving", "etageres", "shelving units"]),
            (
                .rug,
                [
                    "rugs", "area rugs", "floor coverings", "floor covering", "runners", "rug runners",
                    "runner rugs", "round rugs", "outdoor rugs", "rugs and runners", "rugs & runners", "doormats",
                    "door mats",
                ]
            ), (.floorLamp, ["floor lamps"]), (.tableLamp, ["table lamps"]),
            (.wallLamp, ["wall lamps", "sconces", "wall sconces"]),
            (.ceilingLight, ["ceiling lights", "pendants", "chandeliers"]),
            (.bed, ["beds", "bed frames", "platform beds"]), (.crib, ["cribs"]), (.nightstand, ["nightstands"]),
            (.dresser, ["dressers"]), (.wardrobe, ["wardrobes", "armoires"]), (.desk, ["desks"]),
            (.deskChair, ["desk chairs", "office chairs"]), (.diningTable, ["dining tables"]),
            (.diningChair, ["dining chairs"]), (.sideboard, ["sideboards", "buffets"]), (.wallArt, ["wall art"]),
            (.mirror, ["mirrors"]), (.plant, ["artificial plants"]),
        ]
        var table: [String: FurnitureKind] = [:]
        for (kind, names) in entries {
            for name in names { table[key(name)] = kind }
        }
        return table
    }()

    /// Segments that are not furniture: what a home store sells besides.
    public static let notFurniture: Set<String> = Set(
        [
            "bedding", "pillows", "throw pillows", "throws", "blankets", "curtains", "candles", "vases", "tabletop",
            "cookware", "bath towels", "baskets", "light bulbs", "clocks",
        ]
        .map(key))

    /// The reading of a product: not furniture when its name says so (`SuggestionAccessories`), else its category's.
    public static func reading(name: String, category: String?) -> SuggestionKindReading {
        SuggestionAccessories.isAccessory(name, category: category) ? .notFurniture : reading(category: category)
    }

    /// The reading of a category path, by its last segment.
    public static func reading(category: String?) -> SuggestionKindReading {
        guard let category,
            let last = category.split(separator: ">").last.map({ key(String($0)) }), !last.isEmpty
        else { return .unmapped }
        if let kind = kinds[last] { return .kind(kind) }
        if notFurniture.contains(last) { return .notFurniture }
        return .unmapped
    }

    static func key(_ text: String) -> String {
        DatasetText.words(text).joined()
    }
}
