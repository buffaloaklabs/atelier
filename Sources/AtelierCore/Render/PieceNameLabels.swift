import Foundation

/// The names of the owner's pieces as the blueprint look's item labels (decision 1886).
extension SceneBuilder {
    /// The name each item of `layout` is labeled with, by item ID (`PlanItemNames`); one left out is labeled with its ID.
    func itemNames(in layout: Layout) -> [String: String] {
        isBlueprint ? PlanItemNames(layout: layout, pieceNames: options.pieceNames).names : [:]
    }

    /// `name` on one line, then split between words onto two and three lines, each split as even as its words allow.
    static func nameVariants(_ name: String) -> [[String]] {
        let words = name.split(separator: " ").map(String.init)
        return [[name]] + [2, 3].compactMap { evenly(words, lines: $0) }
    }

    /// `name` for a label outside its item: a long one on two lines first, since one line reaches far from the item.
    static func outsideVariants(_ name: String) -> [[String]] {
        let variants = nameVariants(name)
        guard name.count > longestSingleLine, variants.count > 1 else { return variants }
        return Array(variants.dropFirst()) + [variants[0]]
    }

    /// The most characters a name outside its item keeps on one line when it can take two. Source: interpretation
    /// (decision 1886).
    static let longestSingleLine = 16

    /// `words` in order on `lines` lines, the longest line as short as it can be; `nil` with fewer words than lines.
    private static func evenly(_ words: [String], lines: Int) -> [String]? {
        guard words.count >= lines else { return nil }
        guard lines > 1 else { return [words.joined(separator: " ")] }
        return (1...(words.count - lines + 1)).compactMap { count in
            evenly(Array(words[count...]), lines: lines - 1).map { [words[..<count].joined(separator: " ")] + $0 }
        }.min { ($0.map(\.count).max() ?? 0) < ($1.map(\.count).max() ?? 0) }
    }
}
