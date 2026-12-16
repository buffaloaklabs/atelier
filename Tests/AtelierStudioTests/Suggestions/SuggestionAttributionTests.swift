import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What Suggest… owes a source: its credit near each product and a mark on an expired one (decisions 951 and 952).
@Suite("SuggestionAttribution")
struct SuggestionAttributionTests {
    static let day1 = SourceExpiryTests.day1
    static let day8 = SourceExpiryTests.day8

    private func registry() throws -> SourceRegistry { try SourceExpiryTests.registry() }

    @Test func everyShownSourceIsCredited() throws {
        let merged = SourceExpiryTests.product(
            "m",
            sources: [
                SourceExpiryTests.ref("example-credit", "1", expiresAt: Self.day8),
                SourceExpiryTests.ref("example-furniture", "9", expiresAt: Self.day8),
                SourceExpiryTests.ref("example-credit", "2", expiresAt: Self.day8),
            ])
        let credits = SuggestionAttribution.credits(
            for: merged, registry: try registry(), now: Self.day1, includeExpired: false)
        #expect(credits == ["Example Co."])
        // Two sources with credits show both, once each.
        let store = try SourceRegistryTests.store([
            "example-credit/2026-12-01.catalog.jsonl":
                SourceRegistryTests.header(source: "example-credit", attribution: "Example Co."),
            "example-lamps/2026-12-01.catalog.jsonl":
                SourceRegistryTests.header(source: "example-lamps", attribution: "Lamps by Example"),
        ])
        let both = SourceExpiryTests.product(
            "b",
            sources: [
                SourceExpiryTests.ref("example-lamps", "1", expiresAt: nil),
                SourceExpiryTests.ref("example-credit", "1", expiresAt: nil),
            ])
        #expect(
            SuggestionAttribution.credits(
                for: both, registry: SourceRegistry.load(store: store), now: Self.day1, includeExpired: false)
                == ["Lamps by Example", "Example Co."])
    }

    @Test func aSourceWithoutAttributionAddsNoLine() throws {
        let plain = SourceExpiryTests.product(
            "p", sources: [SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day8)])
        #expect(
            SuggestionAttribution.credits(for: plain, registry: try registry(), now: Self.day1, includeExpired: false)
                == [])
    }

    @Test func anExpiredEntryIsCreditedOnlyWhenExpiredProductsAreShown() throws {
        let expired = SourceExpiryTests.product(
            "e", sources: [SourceExpiryTests.ref("example-credit", "1", expiresAt: Self.day1)])
        let registry = try registry()
        #expect(
            SuggestionAttribution.credits(for: expired, registry: registry, now: Self.day8, includeExpired: false)
                == [])
        #expect(
            SuggestionAttribution.credits(for: expired, registry: registry, now: Self.day8, includeExpired: true)
                == ["Example Co."])
    }

    @Test func anExpiredPriceIsNeverCurrent() throws {
        let zone = TimeZone(identifier: "UTC")!
        let live = SourceExpiryTests.product(
            "l", sources: [SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day8)])
        let expired = SourceExpiryTests.product(
            "x", sources: [SourceExpiryTests.ref("example-furniture", "2", expiresAt: Self.day1)])
        let current = SuggestionText.price(live, now: Self.day1, timeZone: zone)
        #expect(current == SuggestionText.price(live, timeZone: zone) && !current.contains("expired"))
        let marked = SuggestionText.price(expired, now: Self.day8, timeZone: zone)
        #expect(marked.contains("last seen") && marked.hasSuffix(", expired") && !marked.contains(", seen"))
        #expect(
            SuggestionAttribution.isExpired(expired, now: Self.day8)
                && !SuggestionAttribution.isExpired(live, now: Self.day1))
        let note = try #require(SuggestionAttribution.expiredNote(expired, now: Self.day8, timeZone: zone))
        #expect(note.hasPrefix("Expired Dec 11") && note.contains("check the page"))
        #expect(SuggestionAttribution.expiredNote(live, now: Self.day1) == nil)
    }

    @Test func mixedEntriesAreNotExpiredWhileOneIsCurrent() {
        let mixed = SourceExpiryTests.product(
            "m",
            sources: [
                SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day1),
                SourceExpiryTests.ref("made-up", "1", expiresAt: nil),
            ])
        #expect(!SuggestionAttribution.isExpired(mixed, now: Self.day8))
    }

    @Test func theFooterCreditsTheSourceInItsOwnWords() {
        #expect(
            SuggestionSheetText.footer(sources: ["made-up"])
                == "Products from a made-up feed. Prices as last seen; check the page.")
        #expect(
            SuggestionSheetText.footer(
                sources: ["example-credit"], credits: ["Products from Example Co.", "Lamps by Example"])
                == "Products from Example Co. Lamps by Example. Prices as last seen; check the page.")
    }
}
