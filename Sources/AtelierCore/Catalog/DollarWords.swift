import Foundation

/// A price ceiling as an owner or a model writes it, read by Core so a model never states a number (decision 1207).
public enum DollarWords {
    /// The one dollar amount in `text`, above zero: "$400", "under $400", "$1,200 or less", "400 dollars", "less than
    /// 400". `nil` when it holds no number or more than one ("$300 to $400"), a number with a letter, a percent sign or
    /// a word such as "thousand" after it ("$1.5k"), a negative one, or another currency.
    public static func amount(in text: String) -> Decimal? {
        guard !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .currencySymbol && $0 != "$" })
        else { return nil }
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        guard !words.contains(where: otherUnits.contains) else { return nil }

        let numbers = text.matches(of: /\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?/)
        guard numbers.count == 1, let number = numbers.first else { return nil }
        let before = text[..<number.range.lowerBound].last { $0 != "$" && !$0.isWhitespace }
        let adjacent = text[..<number.range.lowerBound].last
        guard before != "-", before != "−", adjacent != ".", adjacent.map({ $0.isLetter }) != true else { return nil }
        let after = text[number.range.upperBound...].lowercased()
        guard after.first != "%", after.first.map({ $0.isLetter }) != true || after.hasPrefix("usd") else { return nil }
        let digits = String(number.output.filter { $0 != "," })
        guard let amount = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else {
            return nil
        }
        return amount
    }

    /// Words that make the number beside them not an amount of dollars.
    private static let otherUnits: Set<String> = [
        "k", "grand", "hundred", "thousand", "million", "euro", "euros", "eur", "pound", "pounds", "gbp", "quid",
        "yen", "jpy", "cad", "aud", "cents", "percent",
    ]
}
