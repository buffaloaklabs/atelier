import Foundation

/// Whether a piece's leg finish is known to be wood (decision 1443). An `AppliedFinish` records no material, only the
/// option as the page wrote it and the built-in finish it was matched to, so both are read by whole words.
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

    /// Whether `finish` is on legs, names a wood and names no metal.
    static func isWood(_ finish: AppliedFinish) -> Bool {
        guard finish.part == .legs else { return false }
        var text = finish.optionValue
        if case .builtIn(let name) = finish.source { text += " " + name }
        let named = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        return !named.isDisjoint(with: words) && named.isDisjoint(with: metals)
    }
}
