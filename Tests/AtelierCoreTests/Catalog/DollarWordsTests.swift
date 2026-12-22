import Foundation
import Testing

@testable import AtelierCore

/// The one dollar amount in a price ceiling's words (decision 1207). Every phrase is made up.
struct DollarWordsTests {
    @Test(arguments: [
        ("$400", 400), ("under $400", 400), ("$1,200 or less", 1200), ("400 dollars", 400), ("less than 400", 400),
        ("400", 400), ("Under 400 USD.", 400), ("at most $1,250.50", 1250.5), ("no more than $ 800", 800),
        ("about 90 bucks", 90),
    ])
    func oneAmountIsRead(words: String, dollars: Double) throws {
        let read = try #require(DollarWords.amount(in: words), "\(words)")
        #expect(NSDecimalNumber(decimal: read).doubleValue == dollars, "\(words)")
    }

    @Test(arguments: [
        "", "cheap", "$1.5k", "1.5k", "$2 thousand", "3 hundred dollars", "$300 to $400", "$300-400",
        "between 300 and 400",
        "€400", "400 euros", "£300", "$0", "-$5", "$4,00", "$1.234.567",
    ])
    func anythingElseIsNot(words: String) {
        #expect(DollarWords.amount(in: words) == nil, "\(words)")
    }
}
