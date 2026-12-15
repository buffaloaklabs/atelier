import Foundation
import Testing

@testable import AtelierCore

@Suite("CatalogFormat")
struct CatalogFormatTests {
    static let terms = CatalogTerms(
        mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false, mayShowInApp: true, refreshDays: 7,
        removalDeadlineDays: 2, automatedAccess: .feed, attribution: "Products from Example Furniture")

    static let header = CatalogHeader(
        source: "example-furniture", termsVersion: "2026-12-01", complete: true, terms: terms)

    static let product = CatalogProduct(
        source: "example-furniture", itemID: "EX-1042", name: "Example Harbor Sofa",
        pageURL: "https://shop.example.com/p/EX-1042",
        identifiers: [CatalogIdentifier(kind: .mpn, value: "HS-84")], maker: "Example Furniture Co.",
        category: "Furniture > Living Room > Sofas",
        dimensions: FeedDimensionsText(width: "84 in", depth: "37 in", height: "34 in"),
        offers: [
            CatalogOffer(
                amount: "1899.00", currency: "USD", seenAt: Date(timeIntervalSince1970: 1_797_314_400))
        ],
        photos: [CatalogMedia(url: "https://img.example.com/EX-1042.jpg")],
        options: [CatalogOption(name: "Fabric", values: ["Oat", "Slate"])])

    private func encode(_ line: CatalogLine) throws -> Data {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(line)
    }

    @Test func aHeaderAndProductRoundTripBytes() throws {
        for line in [CatalogLine.header(Self.header), .product(Self.product)] {
            let first = try encode(line)
            let decoded = try ContractCoding.decoder.decode(CatalogLine.self, from: first)
            #expect(decoded == line)
            #expect(try encode(decoded) == first)
        }
    }

    @Test func sourceMustMatchThePattern() throws {
        func header(_ source: String) -> CatalogHeader {
            CatalogHeader(source: source, termsVersion: "1", complete: true, terms: Self.terms)
        }
        for bad in ["Example Furniture", "", String(repeating: "a", count: 41), "a/b"] {
            #expect(throws: CatalogFormatError.self) { try header(bad).validated() }
        }
        #expect(throws: Never.self) { try header("example-furniture").validated() }
        #expect(throws: Never.self) { try header(String(repeating: "a", count: 40)).validated() }
    }

    @Test func lineTypeNamesTheCase() throws {
        let line = CatalogLine.delete(source: "example-furniture", itemID: "EX-1")
        let text = String(decoding: try encode(line), as: UTF8.self)
        #expect(text.contains("\"type\":\"delete\""))
        #expect(try ContractCoding.decoder.decode(CatalogLine.self, from: Data(text.utf8)) == line)
        let header = String(decoding: try encode(.header(Self.header)), as: UTF8.self)
        #expect(header.contains("\"type\":\"header\""))
    }

    @Test func schemaIsCurrent() throws {
        func issues(_ data: Data) -> [ValidationIssue] {
            JSONSchemaValidator.validate(
                data, against: CatalogLine.jsonSchema, definitions: ContractSchemas.definitions)
        }
        #expect(issues(try encode(.header(Self.header))).isEmpty)
        #expect(issues(try encode(.product(Self.product))).isEmpty)
        #expect(issues(try encode(.delete(source: "example-furniture", itemID: "EX-1"))).isEmpty)
        var broken = try JSONSerialization.jsonObject(with: encode(.product(Self.product))) as! [String: Any]
        broken["pageURL"] = nil
        #expect(!issues(try JSONSerialization.data(withJSONObject: broken)).isEmpty)
    }
}
