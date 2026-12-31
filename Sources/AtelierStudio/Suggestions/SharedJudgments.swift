import AtelierCore
import Foundation

/// A pass's products that wait for a judgment, by what they show, so that one judgment serves them all (decision 2143):
/// a catalog lists each size of a rug, a bed or a print as a product of its own, all with one photo. Two products share
/// a judgment when they have one photo address, one kind and one name but for its size, so that a chair and a table
/// pictured together, or the picture a store shows for a product that has none, never do.
struct SharedJudgments {
    private struct Key: Hashable {
        var photoURL: String
        var kind: FurnitureKind
        var name: [String]
    }

    /// The waiting products' places in the pass's list, in its order.
    private var waiting: [Key: [Int]] = [:]

    init(waiting indices: [Int], of products: [SuggestionProduct]) {
        for index in indices {
            if let key = Self.key(products[index]) { waiting[key, default: []].append(index) }
        }
    }

    private static func key(_ product: SuggestionProduct) -> Key? {
        guard let photoURL = product.photoURL, let kind = product.kind else { return nil }
        let name = nameWithoutSize(product.name)
        return name.isEmpty ? nil : Key(photoURL: photoURL, kind: kind, name: name)
    }

    /// The waiting products that may take `line`, a judgment of `product`, `product` itself among them when it waited;
    /// they wait no longer. None when the judge saw no photo, or another photo than the product shows now: a store may
    /// change a product's photo after it was judged.
    mutating func take(_ line: SuggestionJudgmentLine, of product: SuggestionProduct) -> [Int] {
        guard line.photoSHA256 != nil, line.photoURL != nil, line.photoURL == product.photoURL,
            let key = Self.key(product)
        else { return [] }
        return waiting.removeValue(forKey: key) ?? []
    }

    /// The words catalogs name a size with: a bed's, a rug's or a sofa's, their units and the "x" between two numbers;
    /// and whether a print is framed, which a store lists as it lists sizes.
    private static let sizeWords: Set<String> = [
        "x", "in", "inch", "inches", "ft", "feet", "cm", "size", "sized", "twin", "single", "full", "double", "queen",
        "king", "cal", "california", "wyoming", "alaskan", "emperor", "super", "xl", "xxl", "extra", "small", "medium",
        "large", "framed", "unframed",
    ]

    /// A name's words in lower case, without `sizeWords` and those that hold a digit: "Example Queen Size Bed" and
    /// "Example Bed, King" are both "example bed".
    static func nameWithoutSize(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { !sizeWords.contains($0) && !$0.contains(where: \.isNumber) }
    }
}
