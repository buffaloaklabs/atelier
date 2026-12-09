import Foundation

/// A price as a product page writes it, read by Core rather than trusted from a model (decisions 431 and 435).
public enum ProductPrice {
    /// Currency marks and the code each names, longest first so `CA$` is not read as `$`.
    private static let symbols: [(mark: String, currency: String)] = [
        ("CA$", "CAD"), ("C$", "CAD"), ("US$", "USD"), ("A$", "AUD"), ("$", "USD"), ("€", "EUR"), ("£", "GBP"),
        ("¥", "JPY"),
    ]

    /// The one price in `text`: `$1,899`, `$1,899.00`, `USD 1899`, `1.899,00 €`, `£45`, `CA$120`. A bare number takes
    /// `defaultCurrency` (and is refused without one). A range (`$80–$120`), a second number, a negative amount or zero
    /// gives `nil`.
    public static func read(_ text: String, defaultCurrency: String?) -> Money? {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty, rest.count <= 64 else { return nil }
        var currency: String?
        for (mark, code) in symbols where rest.contains(mark) {
            currency = code
            rest = rest.replacingOccurrences(of: mark, with: " ")
            break
        }
        if let match = rest.firstMatch(of: /\b([A-Z]{3})\b/) {
            let code = String(match.1)
            if let currency, currency != code { return nil }
            currency = code
            rest.replaceSubrange(match.range, with: " ")
        }
        let trimmed = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("-"), !trimmed.hasPrefix("−") else { return nil }
        guard let number = trimmed.wholeMatch(of: /[0-9][0-9.,' ]*/) else { return nil }
        let digits = String(number.output).trimmingCharacters(in: .whitespaces)
        guard let amount = amount(digits, currency: currency) else { return nil }
        guard let currency = currency ?? defaultCurrency, Money.isCurrencyCode(currency), amount > 0 else {
            return nil
        }
        return Money(amount: amount, currency: currency)
    }

    /// `1,899.00`, `1.899,00`, `1 899,00`, `1'899.00` or `1899`: the last `.` or `,` followed by one or two digits is
    /// the decimal mark, every other mark groups thousands in threes.
    private static func amount(_ text: String, currency: String?) -> Decimal? {
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "'", with: "")
        guard !compact.isEmpty else { return nil }
        var whole = compact
        var fraction = ""
        if let mark = compact.lastIndex(where: { $0 == "." || $0 == "," }) {
            let after = compact[compact.index(after: mark)...]
            if (1...2).contains(after.count) {
                whole = String(compact[..<mark])
                fraction = String(after)
            }
        }
        let groups = whole.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard let first = groups.first, !first.isEmpty, first.count <= (groups.count > 1 ? 3 : 9),
            groups.dropFirst().allSatisfy({ $0.count == 3 }),
            groups.allSatisfy({ $0.allSatisfy(\.isNumber) }), fraction.allSatisfy(\.isNumber)
        else { return nil }
        let marks = Set(whole.filter { $0 == "." || $0 == "," })
        guard marks.count <= 1 else { return nil }
        return Decimal(
            string: groups.joined() + (fraction.isEmpty ? "" : "." + fraction),
            locale: Locale(identifier: "en_US_POSIX"))
    }
}
