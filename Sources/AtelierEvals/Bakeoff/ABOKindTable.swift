import AtelierCore
import Foundation

/// What the bake-off's kind table makes of a listing.
public enum ABOKindReading: Sendable, Equatable {
    /// One of the twelve candidate kinds.
    case kind(FurnitureKind)
    /// A product type that is not furniture at all.
    case notFurniture
    /// Furniture whose kind is not a candidate, or whose name does not say which candidate it is.
    case unmapped
}

/// ABO's `product_type` to `FurnitureKind`, the reference the bake-off's kind metric checks a judge's kind against
/// (decision 782, changeable). A type that names one kind maps directly (`SOFA`); one that covers several (`CHAIR`,
/// `TABLE`, `LAMP`, `SHELF`, `HOME_FURNITURE_AND_DECOR`) is split by words in the name, and a name that says none of
/// them, or more than one kind, is unmapped. Only the twelve candidate kinds of the suggestions design (section 4) map.
public enum ABOKindTable {
    /// The kinds the bake-off samples from.
    public static let candidateKinds: [FurnitureKind] = [
        .sofa, .armchair, .coffeeTable, .sideTable, .diningChair, .diningTable, .bed, .dresser, .bookshelf, .floorLamp,
        .rug, .tvStand,
    ]

    /// Types that map to one kind whatever the name says.
    static let direct: [String: FurnitureKind] = [
        "SOFA": .sofa, "RUG": .rug, "BED": .bed, "BED_FRAME": .bed, "DRESSER": .dresser, "BOOKCASE": .bookshelf,
        "TV_STAND": .tvStand,
    ]

    /// Types split by the name's words: each kind with the phrases that name it, folded as `words(_:)` folds.
    static let split: [String: [(kind: FurnitureKind, phrases: [String])]] = [
        "CHAIR": [
            (.diningChair, ["dining", "kitchen chair", "side chair"]),
            (.armchair, ["accent", "arm", "armchair", "club", "lounge chair", "wingback"]),
        ],
        "TABLE": [
            (.coffeeTable, ["coffee", "cocktail"]),
            (.sideTable, ["end", "side", "accent"]),
            (.diningTable, ["dining", "kitchen"]),
        ],
        "LAMP": [(.floorLamp, ["floor", "torchiere"])],
        "SHELF": [(.bookshelf, ["bookcase", "bookshelf", "book shelf"])],
        "HOME_FURNITURE_AND_DECOR": [
            (.tvStand, ["tv stand", "tv console", "media console", "entertainment center"]),
            (.dresser, ["dresser", "chest of drawers"]),
            (.bookshelf, ["bookcase", "bookshelf"]),
        ],
    ]

    /// Furniture types whose products are never a candidate kind, or not one the name can tell: unmapped rather than
    /// "not furniture".
    static let otherFurniture: Set<String> = [
        "OTTOMAN", "STOOL_SEATING", "BENCH", "HEADBOARD", "DESK", "CABINET", "FURNITURE", "HOME", "OUTDOOR_LIVING",
        "WALL_ART", "LIGHT_FIXTURE", "HOME_MIRROR", "PILLOW", "PLANTER", "HOME_BED_AND_BATH", "FURNITURE_COVER",
    ]

    /// Every product type the table treats as furniture.
    public static var furnitureTypes: [String] {
        (Set(direct.keys).union(split.keys).union(otherFurniture)).sorted()
    }

    /// The listing's kind by its first product type and its name.
    public static func kind(of listing: BakeoffListing) -> ABOKindReading {
        guard let type = listing.productTypes.first?.uppercased() else { return .notFurniture }
        if let kind = direct[type] { return .kind(kind) }
        if let rules = split[type] {
            let words = Self.words(listing.name ?? "")
            let kinds = rules.filter { rule in rule.phrases.contains { contains(phrase: $0, in: words) } }.map(\.kind)
            return Set(kinds).count == 1 ? .kind(kinds[0]) : .unmapped
        }
        return otherFurniture.contains(type) ? .unmapped : .notFurniture
    }

    /// Text as lowercase words without accents, split on anything but letters and digits, as `DatasetText.words`
    /// folds a name (that type is in `AtelierStudio`, which this target does not link).
    public static func words(_ text: String) -> [String] {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .lowercased()
        .split { !$0.isLetter && !$0.isNumber }
        .map(String.init)
    }

    /// Whether the phrase's words appear one after another in `words`.
    static func contains(phrase: String, in words: [String]) -> Bool {
        let needle = Self.words(phrase)
        guard !needle.isEmpty, words.count >= needle.count else { return false }
        return (0...(words.count - needle.count)).contains { Array(words[$0..<($0 + needle.count)]) == needle }
    }
}
