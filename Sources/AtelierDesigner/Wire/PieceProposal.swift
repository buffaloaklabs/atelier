import AtelierCore
import Foundation
import FoundationModels

// The model-facing shape of a piece read from a pasted product description. Nothing here reaches the piece form until
// `PieceProposalWire.converted(description:)` has read every dimension again from the text it quotes (decision 309).

/// A product's fields as a model read them from a description.
@Generable(description: "The fields of one furniture product, read from its description")
struct PieceProposalWire: Sendable, Equatable, Codable {
    @Guide(description: "The product's name as the description gives it; omit when it gives none")
    var name: String?
    @Guide(description: "The maker or brand as the description gives it; omit when it gives none")
    var maker: String?
    @Guide(
        description: "What the product is, one of the listed kinds, or other",
        .anyOf(FurnitureKind.allCases.map(\.rawValue)))
    var kind: String?
    @Guide(description: "The overall width, side to side; omit when the description does not state it")
    var width: DimensionWire?
    @Guide(description: "The overall depth, front to back; omit when the description does not state it")
    var depth: DimensionWire?
    @Guide(description: "The overall height, floor to top; omit when the description does not state it")
    var height: DimensionWire?
    @Guide(description: "The product page's address, only when it appears in the description")
    var productURL: String?
    @Guide(description: "One or two short sentences of anything else the description states that matters for fit")
    var notes: String?
    @Guide(description: "The product's current price; omit when the description does not state one")
    var price: PriceWire?
}

/// A price as the description writes it.
@Generable(description: "The product's price, copied from the description")
struct PriceWire: Sendable, Equatable, Codable {
    @Guide(description: "The price's text exactly as the description writes it, such as $1,899.00")
    var quote: String
    @Guide(description: "The amount in the quote")
    var amount: Double
    @Guide(description: "The ISO 4217 currency code, such as USD")
    var currency: String
}

/// One dimension as the description writes it.
@Generable(description: "One dimension, copied from the description")
struct DimensionWire: Sendable, Equatable, Codable {
    @Guide(description: "The dimension's text exactly as the description writes it, such as 84\"W or 213 cm")
    var quote: String
    @Guide(description: "The number in the quote")
    var value: Double
    @Guide(description: "The unit of the number", .anyOf(["in", "ft", "cm", "mm", "m"]))
    var unit: String
}

/// A checked proposal: what the extractor kept, and what it dropped and why.
public struct PieceProposal: Sendable, Equatable {
    /// A length Core read from the description, and the text it read it from.
    public struct Dimension: Sendable, Equatable {
        public var meters: Double
        public var quote: String

        public init(meters: Double, quote: String) {
            self.meters = meters
            self.quote = quote
        }
    }

    public var name: String?
    public var maker: String?
    public var kind: FurnitureKind?
    public var width: Dimension?
    public var depth: Dimension?
    public var height: Dimension?
    public var productURL: String?
    public var notes: String?
    /// A price Core read from its quote, and the quote (decision 435).
    public var price: Price?
    /// What the conversion dropped and why, one sentence each.
    public var dropped: [String]

    /// A price Core read from the description, and the text it read it from.
    public struct Price: Sendable, Equatable {
        public var money: Money
        public var quote: String

        public init(money: Money, quote: String) {
            self.money = money
            self.quote = quote
        }
    }

    public init(
        name: String? = nil, maker: String? = nil, kind: FurnitureKind? = nil, width: Dimension? = nil,
        depth: Dimension? = nil, height: Dimension? = nil, productURL: String? = nil, notes: String? = nil,
        price: Price? = nil, dropped: [String] = []
    ) {
        self.name = name
        self.maker = maker
        self.kind = kind
        self.width = width
        self.depth = depth
        self.height = height
        self.productURL = productURL
        self.notes = notes
        self.price = price
        self.dropped = dropped
    }
}

extension PieceProposalWire {
    /// The proposal Core keeps: each dimension read again from its quote, which must stand in `description` at token
    /// boundaries; the model's number and unit only a cross-check (decision 309).
    func converted(description: String) -> PieceProposal {
        let text = QuoteMatcher(description)
        var proposal = PieceProposal(
            name: PieceProposalWire.cleaned(name), maker: PieceProposalWire.cleaned(maker),
            notes: PieceProposalWire.cleaned(notes))
        // No number reaches the form unread by Core, and notes are not read: notes holding one are left out.
        if let written = proposal.notes, written.contains(where: \.isNumber) {
            proposal.notes = nil
            proposal.dropped.append("The notes it gave hold a number, which only you may enter, so they are left out.")
        }
        if let kind = PieceProposalWire.cleaned(kind) {
            if let known = FurnitureKind(rawValue: kind) {
                proposal.kind = known
            } else {
                proposal.dropped.append("The kind it gave, '\(kind)', is not one the studio knows.")
            }
        }
        for (field, wire) in [(QuoteMatcher.Field.width, width), (.depth, depth), (.height, height)] {
            guard let wire else { continue }
            switch text.read(wire, as: field) {
            case .success(let meters):
                let dimension = PieceProposal.Dimension(meters: meters, quote: wire.quote)
                switch field {
                case .width: proposal.width = dimension
                case .depth: proposal.depth = dimension
                case .height: proposal.height = dimension
                }
            case .failure(let reason):
                proposal.dropped.append("The \(field.rawValue) it gave, \(wire.quote), \(reason.sentence)")
            }
        }
        if let price {
            let currency = price.currency.uppercased()
            if text.contains(QuoteMatcher.normalized(price.quote)),
                let money = ProductPrice.read(
                    price.quote, defaultCurrency: Money.isCurrencyCode(currency) ? currency : nil)
            {
                let claimed = price.amount
                let read = NSDecimalNumber(decimal: money.amount).doubleValue
                if claimed.isFinite, abs(claimed - read) <= read * 0.005 {
                    proposal.price = PieceProposal.Price(money: money, quote: price.quote)
                } else {
                    proposal.dropped.append("The price it gave, \(price.quote), does not hold the amount it gave.")
                }
            } else if !text.contains(QuoteMatcher.normalized(price.quote)) {
                proposal.dropped.append("The price it gave, \(price.quote), is not in the description.")
            } else {
                proposal.dropped.append("The price it gave, \(price.quote), does not read as one price.")
            }
        }
        if let url = PieceProposalWire.cleaned(productURL) {
            if !Piece.isWebAddress(url) {
                proposal.dropped.append("The product address it gave is not a web address.")
            } else if !description.contains(url) {
                proposal.dropped.append("The product address it gave is not in the description.")
            } else {
                proposal.productURL = url
            }
        }
        return proposal
    }

    private static func cleaned(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// Reads a dimension again from a description: the quote must stand in it at token boundaries, compared with
/// whitespace runs collapsed, case ignored, and `″` and `"`, `′` and `'`, `×` and `x` alike.
struct QuoteMatcher {
    enum Field: String, CaseIterable {
        case width, depth, height
    }

    /// Why a dimension was dropped.
    enum Reason: Error, Equatable {
        case notInDescription
        case noLength
        case fraction
        case wrongLetter
        case noUnit
        case disagrees
        case outOfRange

        var sentence: String {
            switch self {
            case .notInDescription: "is not in the description."
            case .noLength: "does not read as one length."
            case .fraction: "holds a fraction, which is left for you to type."
            case .wrongLetter: "is marked as another dimension."
            case .noUnit: "has no unit the description states."
            case .disagrees: "does not hold the number it gave."
            case .outOfRange: "is not a length between 0 and 6 m."
            }
        }
    }

    /// The description, normalized.
    private let text: [Character]

    init(_ description: String) {
        text = Array(QuoteMatcher.normalized(description))
    }

    /// Whether `quote`, already normalized, stands in the description at a token boundary.
    func contains(_ quote: String) -> Bool {
        !occurrences(of: Array(quote)).isEmpty
    }

    /// `wire`'s length in meters, read from its quote; the reason it is dropped otherwise.
    func read(_ wire: DimensionWire, as field: Field) -> Result<Double, Reason> {
        let quote = QuoteMatcher.normalized(wire.quote)
        let starts = occurrences(of: Array(quote))
        guard !starts.isEmpty else { return .failure(.notInDescription) }

        let words = QuoteMatcher.words(in: quote)
        let letters = Set(words.compactMap(QuoteMatcher.field(of:)))
        if !letters.isEmpty, letters != [field] { return .failure(.wrongLetter) }
        // "L" or "length" is a bed's depth and often a sofa's width, so it confirms either, never a height.
        if field == .height, words.contains(where: QuoteMatcher.lengthWords.contains) { return .failure(.wrongLetter) }
        var rest = quote
        for letter in QuoteMatcher.letterWords { rest = QuoteMatcher.removingWord(letter.0, from: rest) }
        for word in QuoteMatcher.lengthWords { rest = QuoteMatcher.removingWord(word, from: rest) }
        // A letter in parentheses or brackets, as in `63.9″ (W)`, leaves its marks behind.
        rest = String(rest.map { ":()[]".contains($0) ? " " : $0 })
        rest = QuoteMatcher.decimalPoints(rest).trimmingCharacters(in: .whitespaces)
        if rest.contains("/") { return .failure(.fraction) }

        guard let modelScale = QuoteMatcher.scale(of: wire.unit.lowercased()) else { return .failure(.disagrees) }
        let meters: Double
        if let parsed = Length.parse(rest) {
            meters = parsed
        } else if let number = Double(rest) {
            // A bare number in a run such as "84 x 37 x 33 in": the model's unit, only when the run states it.
            let unit = wire.unit.lowercased()
            guard starts.contains(where: { runUnit(after: $0 + quote.count) == unit }) else { return .failure(.noUnit) }
            meters = number * modelScale
        } else {
            return .failure(.noLength)
        }
        guard meters.isFinite, meters > 0, meters <= 6 else { return .failure(.outOfRange) }
        let claimed = wire.value * modelScale
        guard claimed.isFinite, abs(claimed - meters) <= meters * 0.005 else { return .failure(.disagrees) }
        return .success(meters)
    }

    // MARK: Matching

    /// Where `quote` starts in the description at a token boundary: no letter or digit just before or after it, and
    /// no decimal mark joining it to a number.
    private func occurrences(of quote: [Character]) -> [Int] {
        guard !quote.isEmpty, quote.count <= text.count else { return [] }
        var found: [Int] = []
        for start in 0...(text.count - quote.count) where Array(text[start..<(start + quote.count)]) == quote {
            let end = start + quote.count
            if start > 0, QuoteMatcher.joins(text[start - 1], quote[0], before: start >= 2 ? text[start - 2] : nil) {
                continue
            }
            if end < text.count,
                QuoteMatcher.joins(quote[quote.count - 1], text[end], after: end + 1 < text.count ? text[end + 1] : nil)
            {
                continue
            }
            found.append(start)
        }
        return found
    }

    /// Whether `left` and `right` belong to one token: both letters or digits, or a decimal mark between digits.
    private static func joins(_ left: Character, _ right: Character, before: Character?) -> Bool {
        if isWordCharacter(left) && isWordCharacter(right) { return true }
        if left == "." || left == ",", right.isNumber, before?.isNumber == true { return true }
        return false
    }

    private static func joins(_ left: Character, _ right: Character, after: Character?) -> Bool {
        if isWordCharacter(left) && isWordCharacter(right) { return true }
        if left.isNumber, right == "." || right == ",", after?.isNumber == true { return true }
        return false
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// The unit a run of dimensions states after `index`: numbers joined by `x`, `,` or `/`, dimension letters and
    /// spaces are skipped, and the first unit found is the run's; `nil` at anything else.
    private func runUnit(after index: Int) -> String? {
        var position = index
        while position < text.count {
            let character = text[position]
            if character == " " || character == "x" || character == "," || character == "/" || character == "." {
                position += 1
                continue
            }
            if character.isNumber {
                position += 1
                continue
            }
            if character == "\"" { return "in" }
            if character == "'" { return "ft" }
            var word = ""
            var end = position
            while end < text.count, text[end].isLetter {
                word.append(text[end])
                end += 1
            }
            guard !word.isEmpty else { return nil }
            if let unit = QuoteMatcher.unitName(word) { return unit }
            if QuoteMatcher.field(of: word) != nil {
                position = end
                continue
            }
            return nil
        }
        return nil
    }

    // MARK: Words and units

    /// The words that mark a dimension, and the field each marks.
    static let letterWords: [(String, Field)] = [
        ("w", .width), ("wide", .width), ("width", .width), ("d", .depth), ("deep", .depth), ("depth", .depth),
        ("h", .height), ("high", .height), ("height", .height), ("tall", .height),
    ]

    /// Words for a length that a page may give for either the width or the depth (decision 1171).
    static let lengthWords: Set<String> = ["l", "length", "long"]

    private static func field(of word: String) -> Field? {
        letterWords.first { $0.0 == word }?.1
    }

    private static func words(in text: String) -> [String] {
        text.split { !$0.isLetter }.map(String.init)
    }

    private static func removingWord(_ removed: String, from text: String) -> String {
        var result = ""
        var word = ""
        func flush() {
            if word != removed { result += word }
            word = ""
        }
        for character in text {
            if character.isLetter {
                word.append(character)
            } else {
                flush()
                result.append(character)
            }
        }
        flush()
        return result
    }

    /// The unit named by `word`, as a model names it: `in`, `ft`, `cm`, `mm` or `m`.
    private static func unitName(_ word: String) -> String? {
        switch word {
        case "in", "inch", "inches": "in"
        case "ft", "foot", "feet": "ft"
        case "cm": "cm"
        case "mm": "mm"
        case "m", "meter", "meters": "m"
        default: nil
        }
    }

    private static func scale(of unit: String) -> Double? {
        switch unit {
        case "in": Length.metersPerInch
        case "ft": Length.metersPerFoot
        case "cm": 0.01
        case "mm": 0.001
        case "m": 1
        default: nil
        }
    }

    /// A decimal comma between digits as a point (`213,4` → `213.4`).
    private static func decimalPoints(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character == ",", index > 0, index + 1 < characters.count, characters[index - 1].isNumber,
                characters[index + 1].isNumber
            {
                result.append(".")
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// Lowercased, `″`/`”`/`“` as `"`, `′`/`’`/`‘` as `'`, `×` as `x`, and every whitespace run one space.
    static func normalized(_ text: String) -> String {
        var result = ""
        var lastWasSpace = false
        for character in text.lowercased() {
            let mapped: Character
            switch character {
            case "″", "”", "“": mapped = "\""
            case "′", "’", "‘": mapped = "'"
            case "×": mapped = "x"
            default: mapped = character
            }
            if mapped.isWhitespace {
                if !lastWasSpace, !result.isEmpty { result.append(" ") }
                lastWasSpace = true
            } else {
                result.append(mapped)
                lastWasSpace = false
            }
        }
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }
}
