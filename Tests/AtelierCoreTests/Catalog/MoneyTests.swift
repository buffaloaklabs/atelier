import Foundation
import Testing

@testable import AtelierCore

/// `Money`: a price or a charge, written the same on every machine.
struct MoneyTests {
    @Test func moneyWords() {
        #expect(Money(amount: 1899, currency: "USD").words == "$1,899.00")
        #expect(Money(amount: Decimal(string: "0.3")!, currency: "USD").words == "$0.30")
        #expect(Money(amount: Decimal(string: "1899.5")!, currency: "EUR").words == "€1.899,50")
        #expect(Money(amount: 45, currency: "GBP").words == "£45.00")
        #expect(Money(amount: 1_234_567, currency: "CAD").words == "CA$1,234,567.00")
        #expect(Money(amount: 1899, currency: "XYZ").words == "1899.00 XYZ")
    }

    @Test func currencyCodes() {
        #expect(Money.isCurrencyCode("USD"))
        #expect(!Money.isCurrencyCode("usd"))
        #expect(!Money.isCurrencyCode("US"))
    }

    @Test func moneyRoundTrips() throws {
        let money = Money(amount: Decimal(string: "1899.99")!, currency: "USD")
        let data = try ContractCoding.encoder.encode(money)
        #expect(try ContractCoding.decoder.decode(Money.self, from: data) == money)
    }
}
