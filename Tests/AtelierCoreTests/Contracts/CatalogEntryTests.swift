import Foundation
import Testing

@testable import AtelierCore

/// `CatalogEntry`: one product in the local model catalog (decision 430).
struct CatalogEntryTests {
    static let date = Date(timeIntervalSince1970: 1_796_000_000)

    static func sample() -> CatalogEntry {
        CatalogEntry(
            id: "harbor-pine-made-up-lounge-chair-0123456789",
            identifiers: ["gtin:02001234567893", "url:https://shop.example.com/p/made-up-lounge-chair"],
            name: "Made-Up Lounge Chair", maker: "Harbor & Pine",
            dimensions: ItemSize(width: 0.84, depth: 0.97, height: 0.82),
            prices: [
                PriceSighting(
                    price: Money(amount: 1899, currency: "USD"), seenAt: date,
                    pageURL: "https://shop.example.com/p/made-up-lounge-chair")
            ],
            productURL: "https://shop.example.com/p/made-up-lounge-chair",
            photoURLs: ["https://images.example.com/chair-1.jpg"], photoFiles: ["photos/1.jpg"],
            provenance: .generated(
                service: "tripo", model: "v3.1-20260211", requestID: "made-up-task",
                cost: Money(amount: Decimal(string: "0.3")!, currency: "USD"), at: date),
            modelFile: "model.usdz", fullModelFile: "model.full.usdz", frontTurnDegrees: 270,
            planOutline: [Vec2(x: -0.4, z: -0.4), Vec2(x: -0.4, z: 0.4), Vec2(x: 0.4, z: 0.4), Vec2(x: 0.4, z: -0.4)],
            outlineBounds: OutlineBounds(min: Vec2(x: -0.42, z: -0.485), max: Vec2(x: 0.42, z: 0.485)),
            createdAt: date, updatedAt: date)
    }

    @Test func entryRoundTripsThroughContractCoding() throws {
        let entry = CatalogEntryTests.sample()
        let data = try ContractCoding.encoder.encode(entry)
        #expect(try ContractCoding.decoder.decode(CatalogEntry.self, from: data) == entry)
        #expect(try entry.validated() == entry)
    }

    @Test func provenanceEncodesWithType() throws {
        let data = try ContractCoding.encoder.encode(CatalogEntryTests.sample().provenance)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "generated")
        #expect(object["service"] as? String == "tripo")
        #expect(object["requestID"] as? String == "made-up-task")
        let page = try ContractCoding.encoder.encode(
            CatalogProvenance.pageModel(url: "https://models.example.com/a.usdz"))
        #expect(String(decoding: page, as: UTF8.self).contains("\"type\" : \"pageModel\""))
    }

    @Test func ownerScanDecodes() throws {
        let decoded = try ContractCoding.decoder.decode(
            CatalogProvenance.self, from: Data(#"{"type":"ownerScan"}"#.utf8))
        #expect(decoded == .ownerScan)
    }

    /// An entry may lack a page only when it is known by the owner's photo, and only at version 2, which an older build
    /// leaves alone (decision 2102).
    @Test func onlyAPhotosEntryHasNoPage() throws {
        let photo = ProductIdentifier.photo(sha256: String(repeating: "a", count: 64)).key
        func entry(_ identifiers: [String], page: String) -> CatalogEntry {
            CatalogEntry(
                id: "my-chair-0123456789", identifiers: identifiers, name: "my-chair", productURL: page,
                provenance: .ownerScan, modelFile: "model.usdz", createdAt: Self.date, updatedAt: Self.date)
        }
        var made = entry([photo], page: "")
        #expect(made.schemaVersion == 2)
        #expect(try made.validated() == made)
        let data = try ContractCoding.encoder.encode(made)
        #expect(try ContractCoding.decoder.decode(CatalogEntry.self, from: data) == made)
        made.schemaVersion = 1
        #expect(throws: ValidationError.self) { try made.validated() }
        #expect(throws: ValidationError.self) { try entry(["gtin:02001234567893"], page: "").validated() }
        #expect(entry(["gtin:02001234567893"], page: "https://shop.example.com/p/a").schemaVersion == 1)
    }

    /// Each way to break an entry, and the path its issue names.
    static func breaking(_ index: Int) -> (path: String, change: (inout CatalogEntry) -> Void) {
        switch index {
        case 0: ("/schemaVersion", { $0.schemaVersion = 3 })
        case 1: ("/id", { $0.id = "Not An ID" })
        case 2: ("/identifiers", { $0.identifiers = [] })
        case 3: ("/identifiers/1", { $0.identifiers[1] = "isbn:12" })
        case 4: ("/name", { $0.name = "  " })
        case 5: ("/dimensions/width", { $0.dimensions?.width = 0 })
        case 6: ("/dimensions/height", { $0.dimensions?.height = .nan })
        case 7: ("/productURL", { $0.productURL = "file:///tmp/page.html" })
        case 8: ("/photoURLs/0", { $0.photoURLs = ["javascript:alert(1)"] })
        case 9: ("/modelFile", { $0.modelFile = "chair.usdz" })
        case 10: ("/fullModelFile", { $0.modelFile = nil })
        case 11: ("/fullModelFile", { $0.fullModelFile = "full.usdz" })
        case 12: ("/frontTurnDegrees", { $0.frontTurnDegrees = 360 })
        case 13: ("/planOutline", { $0.planOutline = [Vec2(x: 0, z: 0), Vec2(x: 1, z: 1)] })
        case 14: ("/outlineBounds", { $0.outlineBounds = nil })
        case 15: ("/photoFiles/0", { $0.photoFiles = ["photos/../entry.json"] })
        case 16: ("/photoFiles/0", { $0.photoFiles = ["../1.jpg"] })
        default: ("/prices/0/price/currency", { $0.prices[0].price.currency = "usd" })
        }
    }

    @Test(arguments: 0..<18)
    func validationReportsEachProblem(index: Int) {
        let (path, change) = CatalogEntryTests.breaking(index)
        var entry = CatalogEntryTests.sample()
        change(&entry)
        do {
            _ = try entry.validated()
            Issue.record("\(path): the entry validated")
        } catch {
            #expect(error.issues.contains { $0.path == path }, "\(error)")
        }
    }

    @Test func idIsSlugPlusHash() throws {
        let gtin = try #require(ProductIdentifier.gtin("2001234567893"))
        let id = CatalogEntry.makeID(name: "Made-Up Lounge Chair", maker: "Harbor & Pine", firstIdentifier: gtin)
        #expect(id.wholeMatch(of: /harbor-pine-made-up-lounge-chair-[0-9a-f]{10}/) != nil)
        #expect(id == CatalogEntry.makeID(name: "Made-Up Lounge Chair", maker: "Harbor & Pine", firstIdentifier: gtin))
        let other = try #require(ProductIdentifier.canonicalURL("https://shop.example.com/p/a"))
        #expect(id != CatalogEntry.makeID(name: "Made-Up Lounge Chair", maker: "Harbor & Pine", firstIdentifier: other))
        #expect(CatalogEntry.isValidID(id))
    }

    @Test func idIsCutToEightyCharacters() throws {
        let url = try #require(ProductIdentifier.canonicalURL("https://shop.example.com/p/a"))
        let id = CatalogEntry.makeID(
            name: String(repeating: "Very Long Product Name ", count: 10), maker: "Northwind Home", firstIdentifier: url
        )
        #expect(id.count <= 80)
        #expect(CatalogEntry.isValidID(id))
        #expect(!id.contains("--"))
    }

    @Test func sha256MatchesKnownDigests() {
        #expect(SHA256Digest.hex(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(
            SHA256Digest.hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        let long = Data(String(repeating: "a", count: 1000).utf8)
        #expect(SHA256Digest.hex(of: long) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }
}
