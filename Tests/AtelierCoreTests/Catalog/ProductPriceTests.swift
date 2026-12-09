import Foundation
import Testing

@testable import AtelierCore

/// `ProductPrice`: a page's price read by Core (decisions 431 and 435).
struct ProductPriceTests {
    @Test func readsCommonForms() {
        let cases: [(String, String?, Money)] = [
            ("$1,899", nil, Money(amount: 1899, currency: "USD")),
            ("$1,899.00", nil, Money(amount: 1899, currency: "USD")),
            ("USD 1899", nil, Money(amount: 1899, currency: "USD")),
            ("1.899,00 €", nil, Money(amount: 1899, currency: "EUR")),
            ("£45", nil, Money(amount: 45, currency: "GBP")),
            ("CA$120", nil, Money(amount: 120, currency: "CAD")),
            ("80.00", "USD", Money(amount: 80, currency: "USD")),
            ("249", "EUR", Money(amount: 249, currency: "EUR")),
            ("$649.99", nil, Money(amount: Decimal(string: "649.99")!, currency: "USD")),
        ]
        for (text, currency, expected) in cases {
            #expect(ProductPrice.read(text, defaultCurrency: currency) == expected, "\(text)")
        }
    }

    @Test func refusesRanges() {
        for text in ["$80–$120", "$80 - $120", "$80 to $120", "-$5", "$0", "$0.00", "free", "1899"] {
            #expect(ProductPrice.read(text, defaultCurrency: nil) == nil, "\(text)")
        }
        #expect(ProductPrice.read("$80 USD", defaultCurrency: nil) == Money(amount: 80, currency: "USD"))
        #expect(ProductPrice.read("€80 USD", defaultCurrency: nil) == nil)
    }
}
