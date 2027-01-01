import AtelierCore
import Foundation

/// Whether a product's name or category says it is something that goes with furniture rather than a piece of it: a pillow, a
/// cushion, a cover, bedding, a swatch (decision 2148). A store files a duvet cover under beds and a slipcover under
/// sofas, and a kind model asked about a pillow picks the nearest kind it is offered, so a name that is plain wins over
/// both.
///
/// Only what the name ends in is read, before a comma, a dash or words such as "with" and "for", its sizes and "set"
/// aside: "Example Sofa Cover, Gray" is a cover, and "Example Side Chair with Seat Cushion" and "Example Blanket Chest"
/// are furniture. Of things joined by "and", "&", "+" or a slash, the first and the last must both be accessories, so
/// "Example Bench & Cushion" and "Example Pillow and Blanket Storage Ottoman" keep their kind.
public enum SuggestionAccessories {
    /// Last words that name an accessory.
    static let words: Set<String> = [
        "pillow", "pillows", "pillowcase", "pillowcases", "cushion", "cushions", "bolster", "bolsters", "sham", "shams",
        "quilt", "quilts", "duvet", "duvets", "coverlet", "coverlets", "comforter", "comforters", "bedspread",
        "bedspreads", "bedding", "blanket", "blankets", "throw", "throws", "sheet", "sheets", "towel", "towels",
        "slipcover", "slipcovers", "cover", "covers", "swatch", "swatches", "replacement",
    ]

    /// Last two words that name one, where the last alone does not.
    static let phrases: Set<[String]> = [
        ["pillow", "insert"], ["pillow", "inserts"], ["duvet", "insert"], ["duvet", "inserts"], ["rug", "pad"],
        ["rug", "pads"], ["mattress", "pad"], ["mattress", "pads"], ["mattress", "topper"],
        ["mattress", "toppers"], ["chair", "pad"], ["chair", "pads"],
        ["seat", "pad"], ["seat", "pads"],
    ]

    /// Words before "pillow" or "cushion" that make it a seat of its own.
    static let seats: Set<String> = ["floor", "meditation", "pouf", "seating"]

    /// Words after which a name says what the product comes with or without, is made of or is for.
    static let stops: Set<String> = [
        "with", "w", "without", "including", "includes", "included", "incl", "plus", "no", "in", "at", "for", "by",
    ]

    /// Words that say a size or a count, passed over at the end of a name and before a joint ("Twin/Full Quilt").
    static let sizes: Set<String> = [
        "set", "sets", "x", "small", "medium", "large", "twin", "full", "queen", "king", "xl", "cal", "california",
        "of",
    ]

    /// Words of a category that make what it holds pictures. In a name they may be a pattern ("Floral Print Pillow").
    static let art: Set<String> = [
        "print", "prints", "poster", "posters", "artwork", "artworks", "painting", "paintings",
    ]

    /// Whether the product's name, or the last part of its category ("Slipcovers"), makes it an accessory. Wall art is
    /// never one: its name is its title, so what it is called ("Example Quilt, Framed Print") says nothing of what it is.
    public static func isAccessory(_ name: String, category: String? = nil) -> Bool {
        let filedUnder = category?.split(separator: ">").last.map(String.init) ?? ""
        guard endsInAccessory(name) || (holdsOnlyAccessories(filedUnder) && !namesASeat(name)) else { return false }
        if SuggestionKindTable.reading(category: category) == .kind(.wallArt) { return false }
        return art.isDisjoint(with: DatasetText.words(filedUnder))
            && ![name, filedUnder].contains { SuggestionKindKeywords.kinds(in: $0).contains(.wallArt) }
    }

    private static func endsInAccessory(_ name: String) -> Bool {
        guard !namesFurnitureAfterADash(name) else { return false }
        let parts = Self.parts(of: head(of: name))
        guard let first = parts.first, let last = parts.last else { return false }
        return isOne(first) && isOne(last)
    }

    /// Whether everything a category lists is an accessory: "Pillows & Throws", not "Pillows, Throws & Poufs". A comma,
    /// a colon or a dash parts a category's list, where in a name it starts a description.
    private static func holdsOnlyAccessories(_ category: String) -> Bool {
        let parts = Self.parts(of: category.replacing(/[,|;:]|\s[-–—]\s/, with: " and "))
        return !parts.isEmpty && parts.allSatisfy(isOne)
    }

    /// Whether the name is a seat's though it is filed with cushions or covers: a pouf, a floor cushion, a slipcovered
    /// sofa.
    private static func namesASeat(_ name: String) -> Bool {
        guard let part = parts(of: head(of: name)).last, let last = part.last else { return false }
        return ["pouf", "poufs"].contains(last) || part.contains("slipcovered") || isSeatCushion(part)
    }

    /// Whether a dash is followed by the piece itself: "Example's Throw - Mist Rug" is a rug of a line with that name.
    private static func namesFurnitureAfterADash(_ name: String) -> Bool {
        let pieces = name.split(separator: /\s[-–—]\s/)
        guard pieces.count > 1, let tail = pieces.last else { return false }
        let words = DatasetText.words(String(tail))
        return (1...3).contains { SuggestionKindKeywords.table[Array(words.suffix($0))] != nil }
    }

    /// The name up to a comma, a dash or the like.
    private static func head(of name: String) -> Substring {
        let head = name.prefix { !",|(:;".contains($0) }
        return head.split(separator: /\s[-–—]\s/, maxSplits: 1).first ?? head
    }

    /// The words of each thing `text` joins by "and", "&", "+" or a slash, up to a stop word, sizes at the end left out.
    private static func parts(of text: some StringProtocol) -> [[String]] {
        let spelledOut = String(text).replacing(/\bw\//.ignoresCase(), with: " with ").replacing(
            /[&+\/]/, with: " and ")
        var words = Array(DatasetText.words(spelledOut).prefix { !stops.contains($0) })
        // "Twin/Full Quilt" is one quilt of two sizes, not two things.
        let between = words.indices.dropFirst().dropLast().filter {
            words[$0] == "and" && sizes.contains(words[$0 - 1]) && sizes.contains(words[$0 + 1])
        }
        for index in between.reversed() { words.remove(at: index) }
        return words.split(separator: "and").map { trimmed($0) }.filter { !$0.isEmpty }
    }

    /// `part` without the sizes and counts it ends in: "duvet cover set 20x20" is a duvet cover.
    private static func trimmed(_ part: ArraySlice<String>) -> [String] {
        var part = part
        while let last = part.last, sizes.contains(last) || last.first?.isNumber == true { part.removeLast() }
        return Array(part)
    }

    private static func isOne(_ part: [String]) -> Bool {
        guard let last = part.last else { return false }
        let before = part.dropLast().last
        if let before, phrases.contains([before, last]) { return true }
        return words.contains(last) && !isSeatCushion(part)
    }

    private static func isSeatCushion(_ part: [String]) -> Bool {
        guard part.count > 1, let last = part.last, seats.contains(part[part.count - 2]) else { return false }
        return ["pillow", "pillows", "cushion", "cushions"].contains(last)
    }
}
