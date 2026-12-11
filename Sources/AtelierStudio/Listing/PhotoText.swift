import AtelierCore
import Foundation

/// What a product photo's words say of it beyond the selection (decision 565): whether its alt text or caption names
/// another product.
enum PhotoText {
    /// The nouns that name a kind of product. "Chaise" is not one: a configuration names it.
    static let productNouns: Set<String> = [
        "sofa", "sofas", "sectional", "sectionals", "loveseat", "couch", "chair", "chairs", "armchair", "recliner",
        "table", "tables", "bed", "beds", "ottoman", "bench", "desk", "dresser", "cabinet", "bookcase", "bookshelf",
        "lamp", "rug", "sideboard", "stool", "nightstand", "credenza", "headboard", "pouf", "daybed", "sleeper",
    ]

    /// Words that describe without naming: articles, colors, styles, sizes.
    static let describing: Set<String> = [
        "a", "an", "the", "our", "with", "and", "in", "of", "for", "set", "piece", "seat", "seater", "modern",
        "contemporary", "mid", "century", "classic", "plush", "large", "small", "grey", "gray", "white", "black",
        "beige", "cream", "ivory", "blue", "green", "brown", "tan", "natural", "optional", "backless", "full", "arm",
        "corner", "chaise", "left", "right", "hand", "facing", "shown", "new",
    ]

    /// The words of a product's name that tell it from others: not a kind of product, not a describing word, not a
    /// number ("Zorvane" of "Zorvane 2-Piece Sectional Sofa With Chaise").
    static func distinctive(_ name: String?) -> Set<String> {
        guard let name else { return [] }
        return Set(
            ListingParser.words(name).split(separator: " ").map(String.init).filter { word in
                !productNouns.contains(word) && !describing.contains(word) && !word.allSatisfy(\.isNumber)
                    && word.firstMatch(of: #/^\d/#) == nil
            })
    }

    /// Whether `described` (a photo's alt text and caption, not its file name) names a product other than
    /// `productName`: it names a kind of product, a capitalized word before that noun that is not a describing word
    /// names it, and none of the product's own distinctive words appear.
    static func namesOtherProduct(_ described: String, productName: String?) -> Bool {
        let own = distinctive(productName)
        guard !own.isEmpty else { return false }
        let tokens = described.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let lower = tokens.map { $0.lowercased() }
        guard own.isDisjoint(with: lower), let noun = lower.firstIndex(where: productNouns.contains) else {
            return false
        }
        return tokens[..<noun].contains { token in
            token.first?.isUppercase == true && !describing.contains(token.lowercased())
                && token.firstMatch(of: #/^\d/#) == nil
        }
    }

    /// The alt text and caption of a photo text built as "alt | caption | file name": every part but the last.
    static func described(_ photoText: String) -> String {
        let parts = photoText.components(separatedBy: " | ")
        return parts.dropLast().joined(separator: " ; ")
    }
}
