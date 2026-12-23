import Foundation

/// Whether a piece's leg finish is known to be wood (decision 1443). An `AppliedFinish` records no material, only the
/// option as the page wrote it and the built-in finish it was matched to, read by whole words, the page's first.
enum WoodNames {
    /// Common furniture species, and the words that say wood outright. A stain's name, "espresso", is not one: metal
    /// legs are sold in it too.
    static let words: Set<String> = [
        "acacia", "ash", "beech", "birch", "cherry", "ebonized", "ebony", "hickory", "mahogany", "maple", "oak", "pine",
        "rosewood", "teak", "walnut", "wenge", "wood",
    ]
    /// Metals, any of which outweighs a wood's name: "walnut-look steel".
    static let metals: Set<String> = [
        "aluminum", "brass", "bronze", "chrome", "copper", "gold", "iron", "metal", "nickel", "silver", "steel",
    ]

    /// Whether `finish` is on legs and named as wood. The page's own words decide when they name a wood or a metal, and
    /// the built-in finish only when they name neither: "Black Oak" is wood, though it was matched to "black metal".
    static func isWood(_ finish: AppliedFinish) -> Bool {
        guard finish.part == .legs else { return false }
        if let isWood = isWood(finish.optionValue) { return isWood }
        guard case .builtIn(let name) = finish.source else { return false }
        return isWood(name) ?? false
    }

    /// `false` when `text` names a metal, else `true` when it names a wood, else `nil`.
    private static func isWood(_ text: String) -> Bool? {
        let named = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        if !named.isDisjoint(with: metals) { return false }
        return named.isDisjoint(with: words) ? nil : true
    }
}
