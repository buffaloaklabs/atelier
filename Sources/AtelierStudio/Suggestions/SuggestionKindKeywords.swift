import AtelierCore
import Foundation

/// A kind read from whole words of a product's name and category, with no model, for a product the kind models refused
/// (decision 1121). The table is small and explicit: each phrase names one `FurnitureKind`, singular and plural
/// written out, and a word that could be several kinds ("table", "chair", "lamp", "stool" alone) is in no phrase.
///
/// The name and the category are read apart, folded as `DatasetText.words` folds. At each word the longest phrase that
/// starts there is taken and its words used up, so "coffee table" is a coffee table and never also a table, and "sofa
/// table" a console table, not a sofa. A product whose phrases name exactly one kind gets it; one with none, or with
/// phrases for two different kinds ("Sofa Bed", "Bench with Ottoman"), is left unmapped.
public enum SuggestionKindKeywords {
    /// Each kind's phrases, as words a store writes in a name or a category.
    public static let phrases: [(kind: FurnitureKind, phrases: [String])] = [
        (.sofa, ["sofa", "sofas", "couch", "couches", "chesterfield", "chesterfields"]),
        (.sectional, ["sectional", "sectionals", "sectional sofa", "sectional sofas"]),
        (.loveseat, ["loveseat", "loveseats", "love seat", "love seats"]),
        (
            .armchair,
            [
                "armchair", "armchairs", "arm chair", "arm chairs", "accent chair", "accent chairs", "lounge chair",
                "lounge chairs", "club chair", "club chairs", "wingback chair", "wingback chairs", "slipper chair",
                "slipper chairs", "recliner", "recliners",
            ]
        ),
        (.ottoman, ["ottoman", "ottomans", "pouf", "poufs", "pouffe", "pouffes", "footstool", "footstools"]),
        (.bench, ["bench", "benches"]),
        (.coffeeTable, ["coffee table", "coffee tables", "cocktail table", "cocktail tables"]),
        (
            .sideTable,
            [
                "side table", "side tables", "end table", "end tables", "accent table", "accent tables",
                "drink table", "drink tables",
            ]
        ),
        (
            .consoleTable,
            ["console table", "console tables", "sofa table", "sofa tables", "entryway table", "entryway tables"]
        ),
        (.tvStand, ["tv stand", "tv stands", "media console", "media consoles", "media cabinet", "media cabinets"]),
        (.bookshelf, ["bookcase", "bookcases", "bookshelf", "bookshelves", "book shelf", "book shelves"]),
        (.shelvingUnit, ["etagere", "etageres", "shelving unit", "shelving units"]),
        (.rug, ["rug", "rugs", "area rug", "area rugs", "runner rug", "runner rugs"]),
        (.floorLamp, ["floor lamp", "floor lamps", "torchiere", "torchieres"]),
        (.tableLamp, ["table lamp", "table lamps", "desk lamp", "desk lamps"]),
        (.wallLamp, ["sconce", "sconces", "wall sconce", "wall sconces", "wall lamp", "wall lamps"]),
        (
            .ceilingLight,
            [
                "pendant", "pendants", "pendant light", "pendant lights", "chandelier", "chandeliers",
                "ceiling light", "ceiling lights", "flush mount", "semi flush mount",
            ]
        ),
        (.bed, ["bed", "beds", "bed frame", "bed frames", "platform bed", "platform beds", "headboard", "headboards"]),
        (.crib, ["crib", "cribs"]),
        (.nightstand, ["nightstand", "nightstands", "night stand", "night stands", "bedside table", "bedside tables"]),
        (.dresser, ["dresser", "dressers", "chest of drawers"]),
        (.wardrobe, ["wardrobe", "wardrobes", "armoire", "armoires"]),
        (.desk, ["desk", "desks", "writing desk", "writing desks"]),
        (.deskChair, ["desk chair", "desk chairs", "office chair", "office chairs", "task chair", "task chairs"]),
        (.diningTable, ["dining table", "dining tables", "kitchen table", "kitchen tables"]),
        (.diningChair, ["dining chair", "dining chairs", "side chair", "side chairs"]),
        (.sideboard, ["sideboard", "sideboards", "buffet", "buffets", "credenza", "credenzas"]),
        (.mirror, ["mirror", "mirrors"]),
        (.wallArt, ["wall art", "canvas print", "canvas prints", "framed print", "framed prints"]),
    ]

    /// Each phrase's words to its kind.
    static let table: [[String]: FurnitureKind] = {
        var table: [[String]: FurnitureKind] = [:]
        for (kind, phrases) in phrases {
            for phrase in phrases { table[DatasetText.words(phrase)] = kind }
        }
        return table
    }()

    /// The most words in a phrase.
    static let longestPhrase = table.keys.map(\.count).max() ?? 1

    /// The kind the name and category name, or nil when they name none or more than one.
    public static func kind(name: String, category: String?) -> FurnitureKind? {
        let kinds = kinds(in: name).union(category.map(kinds(in:)) ?? [])
        return kinds.count == 1 ? kinds.first : nil
    }

    /// The kinds the phrases in `text` name, the longest phrase at each word taken first.
    static func kinds(in text: String) -> Set<FurnitureKind> {
        let words = DatasetText.words(text)
        var found: Set<FurnitureKind> = []
        var index = 0
        while index < words.count {
            var matched = false
            for length in stride(from: min(longestPhrase, words.count - index), through: 1, by: -1) {
                if let kind = table[Array(words[index..<(index + length)])] {
                    found.insert(kind)
                    index += length
                    matched = true
                    break
                }
            }
            if !matched { index += 1 }
        }
        return found
    }
}
