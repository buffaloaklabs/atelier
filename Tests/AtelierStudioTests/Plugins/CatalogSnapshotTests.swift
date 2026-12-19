import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("CatalogSnapshot")
struct CatalogSnapshotTests {
    static let day1 = Date(timeIntervalSince1970: 1_797_000_000)
    static let day8 = day1.addingTimeInterval(7 * 86_400)

    static func record(_ id: String, price: Decimal = 1899) -> FeedRecord {
        SuggestionNormalizerTests.record(id, source: "example-furniture", price: Money(amount: price, currency: "USD"))
    }

    static func stamp(_ date: Date) -> SourceStamp {
        SourceStamp(fetchedAt: date, refreshDays: 7, termsVersion: "2026-12-01")
    }

    static func normalize(
        _ records: [FeedRecord], into existing: [SuggestionProduct] = [], at date: Date = day1,
        complete: Bool = true
    ) -> [SuggestionProduct] {
        SuggestionNormalizer.normalize(
            records, source: "example-furniture", into: existing, seenAt: date, complete: complete,
            stamp: stamp(date))
    }

    @Test func aPartialPassDropsNothing() {
        let three = Self.normalize([Self.record("A"), Self.record("B"), Self.record("C")])
        #expect(three.count == 3)
        let partial = Self.normalize([Self.record("A")], into: three, at: Self.day8, complete: false)
        #expect(partial.count == 3)
        let complete = Self.normalize([Self.record("A")], into: three, at: Self.day8, complete: true)
        #expect(complete.count == 1)
        // The unlisted entries of a partial pass keep their old stamps.
        let bStamp = partial.first { $0.name == "Made-Up B" }?.sources.first?.fetchedAt
        #expect(bStamp == Self.day1)
        #expect(partial.first { $0.name == "Made-Up A" }?.sources.first?.fetchedAt == Self.day8)
    }

    @Test func refreshedStampsDoNotDuplicateASourceEntry() throws {
        let first = Self.normalize([Self.record("A")])
        let second = Self.normalize([Self.record("A")], into: first, at: Self.day8)
        #expect(second.count == 1)
        let product = try #require(second.first)
        #expect(product.sources.count == 1)
        #expect(product.sources[0].fetchedAt == Self.day8)
        #expect(product.sources[0].expiresAt == Self.day8.addingTimeInterval(7 * 86_400))
        #expect(product.sources[0].termsVersion == "2026-12-01")
        #expect(product.prices.count == 1)
        let repriced = Self.normalize([Self.record("A", price: 1799)], into: second, at: Self.day8)
        #expect(repriced[0].prices.count == 2)
        #expect(repriced[0].sources.count == 1)
    }

    @Test func refsAreEqualWhateverTheirStamps() {
        let a = ProductSourceRef(source: "s", itemID: "1", fetchedAt: Self.day1)
        let b = ProductSourceRef(source: "s", itemID: "1", fetchedAt: Self.day8, expiresAt: Self.day8)
        #expect(a == b)
        #expect(Set([a, b]).count == 1)
        #expect(a != ProductSourceRef(source: "s", itemID: "2"))
    }

    @Test func anOldProductsFileStillDecodes() throws {
        // A file as written before stamps existed: today's bytes with the stamp keys taken out of each source entry.
        let stamped = Self.normalize([Self.record("A")])
        let current = try ContractCoding.encoder.encode(SuggestionProductsFile(products: stamped))
        #expect(String(decoding: current, as: UTF8.self).contains("fetchedAt"))
        var root = try #require(try JSONSerialization.jsonObject(with: current) as? [String: Any])
        var products = try #require(root["products"] as? [[String: Any]])
        for index in products.indices {
            var sources = try #require(products[index]["sources"] as? [[String: Any]])
            for entry in sources.indices {
                for key in ["fetchedAt", "expiresAt", "termsVersion"] { sources[entry][key] = nil }
            }
            products[index]["sources"] = sources
        }
        root["products"] = products
        // Written as version 1, before variants (decision 1141).
        root["schemaVersion"] = 1
        let old = try JSONSerialization.data(withJSONObject: root)
        #expect(!String(decoding: old, as: UTF8.self).contains("fetchedAt"))
        let file = try ContractCoding.decoder.decode(SuggestionProductsFile.self, from: old)
        #expect(file.products.count == 1)
        let ref = try #require(file.products.first?.sources.first)
        #expect(ref.fetchedAt == nil && ref.expiresAt == nil && ref.termsVersion == nil)
        #expect(file.schemaVersion == 1)
    }

    @Test func expiresAtIsFetchedPlusRefreshDays() {
        #expect(Self.stamp(Self.day1).expiresAt == Self.day1.addingTimeInterval(7 * 86_400))
        #expect(SourceStamp(fetchedAt: Self.day1, refreshDays: nil, termsVersion: nil).expiresAt == nil)
    }

    static func product(_ id: String, name: String? = nil) -> CatalogProduct {
        CatalogProduct(
            source: "example-furniture", itemID: id, name: name ?? "Example \(id)",
            pageURL: "https://shop.example.com/p/\(id)")
    }

    @Test func mergedAppliesUpsertsAndDeletes() {
        let merged = CatalogSnapshot.merged(
            previous: [Self.product("a"), Self.product("b"), Self.product("c")],
            upserts: [Self.product("b", name: "Example B2"), Self.product("d")], deletes: ["c"])
        #expect(merged.map(\.itemID) == ["a", "b", "d"])
        #expect(merged[1].name == "Example B2")
    }

    @Test func aDeleteOfAnUnknownItemIsIgnored() {
        let previous = [Self.product("a")]
        #expect(CatalogSnapshot.merged(previous: previous, upserts: [], deletes: ["zzz"]) == previous)
    }

    @Test func mergingTwiceIsStable() {
        let upserts = [Self.product("b", name: "Example B2"), Self.product("d")]
        let once = CatalogSnapshot.merged(
            previous: [Self.product("a"), Self.product("b")], upserts: upserts, deletes: ["a"])
        let twice = CatalogSnapshot.merged(previous: once, upserts: upserts, deletes: ["a"])
        #expect(once == twice)
    }
}
