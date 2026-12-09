import Foundation

/// An amount of money in one currency, as a product page gives a price or a service charges for a call.
public struct Money: Codable, Sendable, Equatable, Hashable {
    /// Whether `code` is three uppercase ASCII letters, the form of an ISO 4217 code.
    public static func isCurrencyCode(_ code: String) -> Bool {
        code.count == 3 && code.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    public var amount: Decimal
    /// An ISO 4217 code: three uppercase letters.
    public var currency: String

    public init(amount: Decimal, currency: String) {
        self.amount = amount
        self.currency = currency
    }

    /// The amount with two decimals and grouped thousands, written the same on every machine: `$1,899.00`,
    /// `CA$120.00`, `£45.00`, `€1.899,00`, and `1899.00 XYZ` for a currency without a symbol here.
    public var words: String {
        let negative = amount < 0
        var rounded = Decimal()
        var magnitude = negative ? -amount : amount
        NSDecimalRound(&rounded, &magnitude, 2, .plain)
        let cents = NSDecimalNumber(decimal: rounded * 100).int64Value
        let whole = String(cents / 100)
        let fraction = String(format: "%02lld", cents % 100)
        let sign = negative ? "-" : ""
        switch currency {
        case "USD": return "\(sign)$\(Money.grouped(whole, by: ","))\(".")\(fraction)"
        case "CAD": return "\(sign)CA$\(Money.grouped(whole, by: ","))\(".")\(fraction)"
        case "GBP": return "\(sign)£\(Money.grouped(whole, by: ","))\(".")\(fraction)"
        case "EUR": return "\(sign)€\(Money.grouped(whole, by: "."))\(",")\(fraction)"
        default: return "\(sign)\(whole).\(fraction) \(currency)"
        }
    }

    private static func grouped(_ digits: String, by separator: String) -> String {
        var groups: [String] = []
        var rest = Substring(digits)
        while rest.count > 3 {
            groups.insert(String(rest.suffix(3)), at: 0)
            rest = rest.dropLast(3)
        }
        groups.insert(String(rest), at: 0)
        return groups.joined(separator: separator)
    }
}

/// A price seen on a product page, and when.
public struct PriceSighting: Codable, Sendable, Equatable {
    public var price: Money
    public var seenAt: Date
    public var pageURL: String

    public init(price: Money, seenAt: Date, pageURL: String) {
        self.price = price
        self.seenAt = seenAt
        self.pageURL = pageURL
    }
}
