import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The origin a piece records from a suggestion (decision 953).
@Suite("SuggestionOrigin from a product")
struct SuggestionOriginProductTests {
    static let day1 = SourceExpiryTests.day1
    static let day8 = SourceExpiryTests.day8

    @Test func theStampedEntryIsCopiedExactly() throws {
        let product = SourceExpiryTests.product(
            "p", sources: [SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day8)])
        let origin = try #require(
            SuggestionOrigin.make(from: product, registry: try SourceExpiryTests.registry(), now: Self.day1))
        #expect(
            origin
                == SuggestionOrigin(
                    source: "example-furniture", termsVersion: "1", fetchedAt: Self.day1, expiresAt: Self.day8,
                    itemID: "1", width: product.size?.width, depth: product.size?.depth, height: product.size?.height))
    }

    @Test func theFirstShownEntryWinsOverAnExpiredFirstOne() throws {
        let product = SourceExpiryTests.product(
            "p",
            sources: [
                SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day1),
                SourceExpiryTests.ref("example-credit", "2", expiresAt: Self.day8),
            ])
        let origin = SuggestionOrigin.make(
            from: product, registry: try SourceExpiryTests.registry(), now: Self.day8.addingTimeInterval(-10))
        #expect(origin?.source == "example-credit")
        // With every entry out of date the first is kept.
        let late = SuggestionOrigin.make(
            from: product, registry: try SourceExpiryTests.registry(), now: Self.day8.addingTimeInterval(10))
        #expect(late?.source == "example-furniture")
    }

    @Test func aMadeUpProductRecordsNoTermsVersion() throws {
        let product = SuggestionMatcherTests.product("m")
        let origin = try #require(
            SuggestionOrigin.make(from: product, registry: try SourceExpiryTests.registry(), now: Self.day1))
        #expect(origin == SuggestionOrigin(source: "made-up", itemID: "m", width: 2.2, depth: 0.95, height: 0.85))
    }

    @Test func aProductWithNoSourceHasNoOrigin() throws {
        var product = SuggestionMatcherTests.product("m")
        product.sources = []
        #expect(SuggestionOrigin.make(from: product, registry: try SourceExpiryTests.registry(), now: Self.day1) == nil)
    }

    @Test func theWordsNameTheSourceTermsDateAndCredit() throws {
        let registry = try SourceExpiryTests.registry()
        let zone = TimeZone(identifier: "UTC")!
        let origin = SuggestionOrigin(source: "example-credit", termsVersion: "2026-12-01", fetchedAt: Self.day1)
        #expect(
            SuggestionOrigin.words(origin, registry: registry, timeZone: zone)
                == "From example-credit, terms 2026-12-01, fetched Dec 11. Example Co.")
        var named = registry
        named.names = ["example-credit": "Example Credit"]
        #expect(
            SuggestionOrigin.words(origin, registry: named, timeZone: zone)
                == "From Example Credit, terms 2026-12-01, fetched Dec 11. Example Co.")
        let gone = SuggestionOrigin(source: "example-gone")
        #expect(
            SuggestionOrigin.words(gone, registry: registry, timeZone: zone)
                == "From example-gone. This source is no longer installed.")
    }
}
