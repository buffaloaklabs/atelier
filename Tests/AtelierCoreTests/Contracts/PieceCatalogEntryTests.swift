import Foundation
import Testing

@testable import AtelierCore

/// A piece's catalog entry and price (decision 431).
struct PieceCatalogEntryTests {
    @Test func oldCatalogIsByteIdentical() throws {
        let url = try FixtureCatalog().root.appending(path: "pieces/catalog.json")
        let data = try Data(contentsOf: url)
        let list = try ContractCoding.decoder.decode(PieceList.self, from: data)
        let encoded = try ContractCoding.encoder.encode(list) + Data("\n".utf8)
        #expect(encoded == data)
    }

    @Test func priceAndEntryRoundTrip() throws {
        var piece = PieceTests.harbor
        piece.catalogEntryID = "harbor-pine-made-up-lounge-chair-0123456789"
        piece.price = Money(amount: 1899, currency: "USD")
        let list = PieceList(pieces: [piece])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        #expect(String(decoding: data, as: UTF8.self).contains("\"catalogEntryID\""))
    }

    @Test func validationRefusesBadPriceAndEntryID() {
        var piece = PieceTests.harbor
        piece.catalogEntryID = "Not An Entry"
        piece.price = Money(amount: 0, currency: "usd")
        do {
            _ = try PieceList(pieces: [piece]).validated()
            Issue.record("validated")
        } catch {
            let paths = Set(error.issues.map(\.path))
            #expect(paths == ["/pieces/0/catalogEntryID", "/pieces/0/price/amount", "/pieces/0/price/currency"])
        }
    }
}
