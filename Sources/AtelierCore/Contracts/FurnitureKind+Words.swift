import Foundation

extension FurnitureKind {
    /// `coffeeTable` → `coffee-table`: the stem of a hand-added item's ID, and a kind word a request may name.
    public var kebab: String {
        lowercaseWords.joined(separator: "-")
    }

    /// `coffeeTable` → `["coffee", "table"]`: the raw value split before each capital letter, lowercased.
    public var lowercaseWords: [String] {
        var words: [String] = []
        for character in rawValue {
            if character.isUppercase || words.isEmpty {
                words.append(character.lowercased())
            } else {
                words[words.count - 1].append(character)
            }
        }
        return words
    }
}
