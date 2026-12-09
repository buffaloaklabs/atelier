import Foundation
import Testing

@testable import AtelierCore

/// `ProductIdentifier`: a product named so that two pages naming the same product give the same key (decision 430).
struct ProductIdentifierTests {
    @Test func gtinNormalizesToFourteenDigits() {
        #expect(ProductIdentifier.gtin("0 12345 67890 5")?.key == "gtin:00012345678905")
        #expect(ProductIdentifier.gtin("4006381333931")?.key == "gtin:04006381333931")
        #expect(ProductIdentifier.gtin("4006381333932") == nil)
        #expect(ProductIdentifier.gtin("12345") == nil)
        #expect(ProductIdentifier.gtin("96385074")?.key == "gtin:00000096385074")
        #expect(ProductIdentifier.gtin("4006-381-333931")?.key == "gtin:04006381333931")
    }

    @Test func makerPartIgnoresCaseSpacesAndPunctuation() {
        #expect(ProductIdentifier.makerPart(maker: "Harbor & Pine", mpn: "hp-1234.a")?.key == "mpn:harborpine:HP1234A")
        #expect(
            ProductIdentifier.makerPart(maker: "Harbor&Pine", mpn: "HP 1234 A")
                == ProductIdentifier.makerPart(maker: "harbor & pine", mpn: "hp1234a"))
        #expect(ProductIdentifier.makerPart(maker: "&", mpn: "HP1") == nil)
        #expect(ProductIdentifier.makerPart(maker: "Harbor", mpn: " - ") == nil)
    }

    @Test func asinComesFromAmazonPaths() throws {
        let slug = try #require(URL(string: "https://www.amazon.com/Made-Up-Chair/dp/B0TESTASIN?th=1"))
        #expect(ProductIdentifier.amazonASIN(from: slug)?.key == "asin:B0TESTASIN")
        let direct = try #require(URL(string: "https://amazon.co.uk/dp/B0TESTASIN"))
        #expect(ProductIdentifier.amazonASIN(from: direct)?.key == "asin:B0TESTASIN")
        let product = try #require(URL(string: "https://www.amazon.de/gp/product/B0TESTASIN/ref=x"))
        #expect(ProductIdentifier.amazonASIN(from: product)?.key == "asin:B0TESTASIN")
        let other = try #require(URL(string: "https://shop.example.com/dp/B0TESTASIN"))
        #expect(ProductIdentifier.amazonASIN(from: other) == nil)
        let lowercase = try #require(URL(string: "https://www.amazon.com/dp/b0testasin"))
        #expect(ProductIdentifier.amazonASIN(from: lowercase) == nil)
    }

    @Test func canonicalURLDropsQueryAndFragment() {
        #expect(
            ProductIdentifier.canonicalURL("HTTPS://Shop.Example.com/p/made-up-sofa/?color=2#reviews")?.key
                == "url:https://shop.example.com/p/made-up-sofa")
        #expect(ProductIdentifier.canonicalURL("https://shop.example.com/")?.key == "url:https://shop.example.com/")
        #expect(ProductIdentifier.canonicalURL("https://shop.example.com")?.key == "url:https://shop.example.com/")
        #expect(ProductIdentifier.canonicalURL("ftp://shop.example.com/a") == nil)
        #expect(ProductIdentifier.canonicalURL("/p/made-up-sofa") == nil)
    }

    @Test func identifiersSortStrongestFirst() throws {
        let gtin = try #require(ProductIdentifier.gtin("4006381333931"))
        let mpn = try #require(ProductIdentifier.makerPart(maker: "Harbor & Pine", mpn: "HP1"))
        let asin = ProductIdentifier.retailerID(retailer: "amazon", id: "B0TESTASIN")
        let url = try #require(ProductIdentifier.canonicalURL("https://shop.example.com/p/a"))
        #expect([url, asin, gtin, mpn].sorted() == [gtin, mpn, asin, url])
    }

    @Test func keysRoundTrip() throws {
        let identifiers: [ProductIdentifier] = [
            try #require(ProductIdentifier.gtin("4006381333931")),
            try #require(ProductIdentifier.makerPart(maker: "Harbor & Pine", mpn: "HP1")),
            .retailerID(retailer: "amazon", id: "B0TESTASIN"),
            try #require(ProductIdentifier.canonicalURL("https://shop.example.com:8443/p/a")),
        ]
        for identifier in identifiers {
            #expect(ProductIdentifier(key: identifier.key) == identifier)
            let data = try JSONEncoder().encode(identifier)
            #expect(try JSONDecoder().decode(ProductIdentifier.self, from: data) == identifier)
        }
        #expect(ProductIdentifier(key: "gtin:4006381333931") == nil)
        #expect(ProductIdentifier(key: "mpn:Harbor:hp1") == nil)
        #expect(ProductIdentifier(key: "isbn:123") == nil)
    }
}
