import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("CatalogRecord")
struct CatalogRecordTests {
    static func product(
        offers: [CatalogOffer] = [], photos: [String] = ["https://img.example.com/1.jpg"],
        identifiers: [CatalogIdentifier] = [], variants: [CatalogVariant] = [], models: [CatalogMedia] = [],
        options: [CatalogOption] = []
    ) -> CatalogProduct {
        CatalogProduct(
            source: "example-furniture", itemID: "EX-1", name: "Example Harbor Sofa",
            pageURL: "https://shop.example.com/p/EX-1/", identifiers: identifiers, maker: "Example Furniture Co.",
            category: "Furniture > Sofas", description: "A sofa.",
            dimensions: FeedDimensionsText(width: "84 in", depth: "37 in", height: "34 in"), offers: offers,
            photos: photos.map { CatalogMedia(url: $0) }, models: models, options: options, variants: variants,
            evidence: ["style": "Example Modern"], extra: ["example.note": "kept, never read"])
    }

    static func day(_ number: Int) -> Date { Date(timeIntervalSince1970: Double(number) * 86_400) }

    @Test func theBaseRecordCarriesTheFields() {
        let record = FeedRecord(Self.product())
        #expect(record.source == "example-furniture")
        #expect(record.itemID == "EX-1")
        #expect(record.name == "Example Harbor Sofa")
        #expect(record.maker == "Example Furniture Co.")
        #expect(record.category == "Furniture > Sofas")
        #expect(record.description == "A sofa.")
        #expect(record.pageURL == "https://shop.example.com/p/EX-1/")
        #expect(record.photoURLs == ["https://img.example.com/1.jpg"])
        #expect(record.dimensionFields == FeedDimensions(width: "84 in", depth: "37 in", height: "34 in"))
        #expect(record.evidence == ["style": "Example Modern"])
        #expect(record.price == nil)
    }

    @Test func thePriceIsTheNewestUSDOffer() {
        let usd100 = CatalogOffer(amount: "100", currency: "USD", seenAt: Self.day(1))
        let eur90 = CatalogOffer(amount: "90", currency: "EUR", seenAt: Self.day(3))
        let usd120 = CatalogOffer(amount: "120.50", currency: "USD", seenAt: Self.day(2))
        #expect(
            Self.product(offers: [usd100, eur90, usd120]).newestUSDOffer
                == Money(amount: Decimal(string: "120.50")!, currency: "USD"))
        #expect(Self.product(offers: [eur90]).newestUSDOffer == nil)
        let undated = CatalogOffer(amount: "50", currency: "USD", seenAt: nil)
        #expect(Self.product(offers: [undated, usd100]).newestUSDOffer?.amount == 100)
        #expect(Self.product(offers: [usd100, undated]).newestUSDOffer?.amount == 100)
        #expect(FeedRecord(Self.product(offers: [usd100])).price?.amount == 100)
    }

    @Test func anUnreadableAmountIsUnpriced() {
        for bad in ["12,x0", "", "-5", "0", "1,899.00", ".5", "5.", "1e3", "1.2.3"] {
            let offer = CatalogOffer(amount: bad, currency: "USD", seenAt: Self.day(1))
            #expect(Self.product(offers: [offer]).newestUSDOffer == nil, "\(bad)")
        }
        #expect(CatalogOffer(amount: "10", currency: "usd").money == nil)
    }

    @Test func variantsAndModelsAreStoredButUnread() {
        let plain = FeedRecord(Self.product())
        let rich = FeedRecord(
            Self.product(
                variants: [
                    CatalogVariant(choices: ["Fabric": "Oat"]), CatalogVariant(choices: ["Fabric": "Slate"]),
                ], models: [CatalogMedia(url: "https://img.example.com/1.glb", format: "glb")],
                options: [CatalogOption(name: "Fabric", values: ["Oat", "Slate"])]))
        #expect(plain == rich)
    }

    @Test func aNonWebPhotoIsDropped() {
        let record = FeedRecord(
            Self.product(photos: [
                "file:///x.jpg", "javascript:alert(1)", "https://img.example.com/ok.jpg",
                "http://img.example.com/b.jpg",
            ]))
        #expect(record.photoURLs == ["https://img.example.com/ok.jpg", "http://img.example.com/b.jpg"])
    }

    @Test func theCanonicalPageIsAnIdentifier() {
        let record = FeedRecord(Self.product())
        #expect(record.identifiers == [.canonicalURL("https://shop.example.com/p/EX-1")])
    }

    @Test func identifiersReadThroughProductIdentifier() {
        let record = FeedRecord(
            Self.product(identifiers: [
                CatalogIdentifier(kind: .gtin, value: "0012345678905"), CatalogIdentifier(kind: .mpn, value: "hs-84"),
                CatalogIdentifier(kind: .gtin, value: "123"), CatalogIdentifier(kind: .sku, value: "SKU1"),
            ]))
        #expect(record.identifiers.contains(.gtin("00012345678905")))
        #expect(record.identifiers.contains(.makerPart(maker: "examplefurnitureco", mpn: "HS84")))
        #expect(record.identifiers.contains(.retailerID(retailer: "example-furniture", id: "SKU1")))
        #expect(record.identifiers.count == 4)
    }
}
