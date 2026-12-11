import AtelierCore
import Foundation

/// What a product photo's words say of it beyond the selection (decisions 565 and 566): whether its alt text or
/// caption names another product, and whether it is a fabric swatch rather than a photo of the product.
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

    /// A product's parts and finishes, which a photo's words name ("Walnut Leg Sofa") without naming another product
    /// (decision 571).
    static let partWords: Set<String> = [
        "leg", "legs", "base", "arm", "arms", "seat", "seats", "back", "cushion", "cushions", "feet", "foot", "finish",
        "upholstery", "fabric", "frame",
    ]

    /// Whether `described` (a photo's alt text and caption, not its file name) names a product other than
    /// `productName`: it names a kind of product, a capitalized word before that noun that is not a describing word
    /// names it, and none of the product's own distinctive words appear.
    ///
    /// A word that names a material, a built-in finish or one of the selection's values never names another product,
    /// so "Walnut Leg Sofa" or "<the chosen fabric> Sofa" stays this product's photo (decision 571).
    static func namesOtherProduct(_ described: String, productName: String?, selection: ProductSelection? = nil)
        -> Bool
    {
        let own = distinctive(productName)
        guard !own.isEmpty else { return false }
        let tokens = described.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let lower = tokens.map { $0.lowercased() }
        guard own.isDisjoint(with: lower), let noun = lower.firstIndex(where: productNouns.contains) else {
            return false
        }
        let chosen = Set(
            (selection?.options ?? []).flatMap { ListingParser.words($0.value).split(separator: " ").map(String.init) })
        return tokens[..<noun].contains { token in
            let word = token.lowercased()
            return token.first?.isUppercase == true && !describing.contains(word)
                && token.firstMatch(of: #/^\d/#) == nil && !chosen.contains(word)
                && !partWords.contains(word) && !SelectionReader.namesMaterial(word) && BuiltInFinish.match(word) == nil
        }
    }

    /// Words in a file name that mark a photo of a feature or a detail of the product rather than the product: its
    /// frame, foam, cover, care or construction (decision 567).
    static let detailWords: Set<String> = [
        "frame", "foam", "cover", "care", "cutaway", "construction", "detail", "details", "closeup", "joinery",
        "stitching", "springs", "filling", "layered", "layers", "diagram", "texture",
    ]

    /// Whether a photo text ("alt | caption | file name") shows a feature or detail rather than the product: its alt
    /// text and caption name no kind of product, no hand and none of the product's own words, and its file name holds
    /// one of `detailWords` (decision 567).
    static func showsDetail(_ photoText: String, productName: String?) -> Bool {
        let described = described(photoText)
        let said = Set(ListingParser.words(described).split(separator: " ").map(String.init))
        guard said.isDisjoint(with: productNouns), said.isDisjoint(with: distinctive(productName)),
            Handedness.read(described) == nil
        else { return false }
        let file = photoText.components(separatedBy: " | ").last ?? ""
        let stem = (file as NSString).deletingPathExtension
        return !Set(ListingParser.words(stem).split(separator: " ").map(String.init)).isDisjoint(with: detailWords)
    }

    /// The alt text and caption of a photo text built as "alt | caption | file name": every part but the last.
    static func described(_ photoText: String) -> String {
        let parts = photoText.components(separatedBy: " | ")
        return parts.dropLast().joined(separator: " ; ")
    }

    /// The longest side, in pixels, at or under which an image is small enough to be a swatch by its alt text alone.
    static let smallestPhotoSide = 400

    /// Whether an image is a fabric swatch, not a photo of the product: inside a control when that is known, else
    /// square, with alt text of at most four words that names no kind of product, no hand and none of the product's
    /// own words ("Made-Up Fern"), or, square or small, alt text that is one of the selection's values.
    static func looksLikeSwatch(
        _ image: ProductPage.PageImage, productName: String?, selection: ProductSelection?
    ) -> Bool {
        if image.inControl == true { return true }
        let alt = ListingParser.words(image.alt)
        guard !alt.isEmpty else { return false }
        guard image.width > 0, image.height > 0 else { return false }
        let square = abs(Double(image.width) / Double(image.height) - 1) <= 0.05
        // A selection's value as alt text marks a swatch only on a square or small image: a variant's photo often
        // carries its value too (decision 572).
        if let selection, square || max(image.width, image.height) <= smallestPhotoSide,
            selection.options.contains(where: { ListingParser.words($0.value) == alt })
        {
            return true
        }
        guard square else { return false }
        let words = alt.split(separator: " ").map(String.init)
        return words.count <= 4 && !words.contains(where: productNouns.contains)
            && Handedness.read(image.alt) == nil && distinctive(productName).isDisjoint(with: words)
    }
}
