import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up feed and its reader (decisions 867 and 868).
struct FeedReaderTests {
    static let header =
        "id,title,description,link,image_link,additional_image_link,price,brand,gtin,mpn,product_type,material,"
        + "color,style,product_width,product_depth,product_height\n"

    static let feedURL = repoRoot.appending(path: "Fixtures/suggestions/made-up-feed.csv")

    private func read(_ rows: String) -> FeedReadResult {
        MadeUpFeedReader.read(Data((Self.header + rows).utf8))
    }

    @Test func readsEveryColumn() throws {
        let result = read(
            "A1,Made-Up Sofa,\"Soft, deep.\",https://shop.example.com/a1,https://img.example.com/a1.jpg,"
                + "\"https://img.example.com/a1-b.jpg, https://img.example.com/a1-c.jpg\",1899.00 USD,Made-Up Maker,"
                + "2000000000015,MS-1,Furniture > Living Room > Sofas,\"Oak, linen\",Oat,Japandi,86 in,38 in,31 in\n")
        #expect(result.problems.isEmpty)
        let record = try #require(result.records.first)
        #expect(record.source == "made-up")
        #expect(record.itemID == "A1")
        #expect(record.name == "Made-Up Sofa")
        #expect(record.maker == "Made-Up Maker")
        #expect(record.description == "Soft, deep.")
        #expect(record.price == Money(amount: 1899, currency: "USD"))
        #expect(record.category == "Furniture > Living Room > Sofas")
        #expect(record.dimensionFields == FeedDimensions(width: "86 in", depth: "38 in", height: "31 in"))
        #expect(record.photoURLs.count == 3)
        #expect(record.evidence == ["material": "Oak, linen", "color": "Oat", "style": "Japandi"])
        #expect(record.identifiers.contains(.gtin("02000000000015")))
        #expect(record.identifiers.contains { $0.key.hasPrefix("mpn:") })
    }

    @Test func quotedCommasAndNewlines() throws {
        let result = read(
            "A2,\"Sofa, \"\"Long\"\"\",\"Line one\nline two\",https://shop.example.com/a2,,,,,,,,,,,,,\n")
        let record = try #require(result.records.first)
        #expect(record.name == "Sofa, \"Long\"")
        #expect(record.description == "Line one\nline two")
        #expect(record.price == nil)
    }

    @Test func aBrokenRowIsSkippedAndCounted() {
        let result = read(
            "B1,Short Row,https://shop.example.com/b1\n"
                + ",No ID,,https://shop.example.com/b2,,,,,,,,,,,,,\n"
                + "B3,Two Prices,,https://shop.example.com/b3,,,$80–$120,,,,,,,,,,\n"
                + "B4,Fine,,https://shop.example.com/b4,,,,,,,,,,,,,\n"
                + "B5,\"Unclosed,,https://shop.example.com/b5,,,,,,,,,,,,,\n")
        #expect(result.records.map(\.itemID) == ["B3", "B4"])
        #expect(result.records.first?.price == nil)
        #expect(result.problems.count == 4)
    }

    @Test func priceInCADKeepsItsCurrency() {
        let result = read("C1,Sofa,,https://shop.example.com/c1,,,2499.00 CAD,,,,,,,,,,\n")
        #expect(result.records.first?.price == Money(amount: 2499, currency: "CAD"))
    }

    @Test func categoryMapsToAKind() {
        #expect(SuggestionKindTable.reading(category: "Furniture > Living Room > Sofas") == .kind(.sofa))
        #expect(SuggestionKindTable.reading(category: "Home > Rugs > Area Rugs") == .kind(.rug))
        #expect(SuggestionKindTable.reading(category: "Furniture > Living Room > Accent-Chairs") == .kind(.armchair))
    }

    @Test func homeDecorIsNotFurniture() {
        #expect(SuggestionKindTable.reading(category: "Home Decor > Pillows > Throw Pillows") == .notFurniture)
    }

    @Test func unknownCategoryIsUnmapped() {
        #expect(SuggestionKindTable.reading(category: "Furniture > Living Room > Statement Seating") == .unmapped)
        #expect(SuggestionKindTable.reading(category: nil) == .unmapped)
    }

    @Test func theFixtureFeedReadsWithoutProblems() throws {
        let result = MadeUpFeedReader.read(try Data(contentsOf: Self.feedURL))
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.records.count >= 40)
        let readings = result.records.map { SuggestionKindTable.reading(category: $0.category) }
        #expect(readings.contains(.notFurniture))
        #expect(readings.contains(.unmapped))
    }

    @Test func theFixtureIsMadeUp() throws {
        let result = MadeUpFeedReader.read(try Data(contentsOf: Self.feedURL))
        for record in result.records {
            for address in [record.pageURL] + record.photoURLs {
                let host = URL(string: address)?.host() ?? ""
                #expect(host == "example.com" || host.hasSuffix(".example.com"), "\(address)")
            }
            for identifier in record.identifiers {
                // Every GTIN is in GS1's restricted-circulation range 20, never a product's global number.
                if case .gtin(let digits) = identifier { #expect(digits.hasPrefix("020"), "\(digits)") }
            }
        }
    }
}
