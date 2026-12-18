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

    @Test func theCreditIsTheSourceWhoseDataTheRowShows() throws {
        let store = try SourceRegistryTests.store([
            "example-credit/2026-12-01.catalog.jsonl":
                SourceRegistryTests.header(source: "example-credit", attribution: "Example Co."),
            "example-lamps/2026-12-01.catalog.jsonl":
                SourceRegistryTests.header(source: "example-lamps", attribution: "Lamps by Example"),
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture"),
        ])
        let registry = SourceRegistry.load(store: store)
        func product(_ sources: [String]) -> SuggestionProduct {
            SourceExpiryTests.product(
                "p", sources: sources.map { SourceExpiryTests.ref($0, "1", expiresAt: nil) })
        }
        func credits(_ product: SuggestionProduct) -> [String] {
            SuggestionAttribution.credits(for: product, registry: registry, now: Self.day1, includeExpired: false)
        }
        // The first entry's data is what the row shows, so its credit is the one shown, once.
        #expect(credits(product(["example-lamps", "example-credit"])) == ["Lamps by Example"])
        #expect(credits(product(["example-credit", "example-credit"])) == ["Example Co."])
        // A credited second source does not credit an uncredited first one's row.
        #expect(credits(product(["example-furniture", "example-credit"])).isEmpty)
        #expect(credits(product(["unregistered"])).isEmpty)
        #expect(
            SuggestionAttribution.footerCredits(
                for: [product(["example-lamps"]), product(["example-credit"]), product(["example-lamps"])],
                registry: registry, now: Self.day1, includeExpired: false) == ["Lamps by Example", "Example Co."])
        #expect(
            SuggestionAttribution.uncreditedSources(
                in: [product(["example-furniture"]), product(["example-lamps"]), product(["made-up"])],
                registry: registry) == ["example-furniture", "made-up"])
    }

    @Test func aProductIsExpiredOnlyByTheEntriesTheStudioWouldShow() throws {
        let registry = try registry()
        let day = Double(86_400)
        // An expired entry of a source the registry does not know is not counted: the live one decides.
        let mixed = SourceExpiryTests.product(
            "m",
            sources: [
                SourceExpiryTests.ref("example-furniture", "1", expiresAt: Self.day1),
                SourceExpiryTests.ref("unregistered", "1", expiresAt: nil),
            ])
        let inside = Self.day1.addingTimeInterval(2 * day)
        #expect(!SuggestionAttribution.isExpired(mixed, now: inside))
        #expect(SuggestionAttribution.isExpired(mixed, now: inside, registry: registry))
        // Past its grace an entry is no longer shown at all, so the product is not shown as expired either.
        let pastGrace = SourceExpiryTests.product(
            "g", sources: [SourceExpiryTests.ref("example-furniture", "2", expiresAt: Self.day1)])
        let later = Self.day1.addingTimeInterval(8 * day)
        #expect(!SuggestionAttribution.isExpired(pastGrace, now: later, registry: registry))
        #expect(
            SuggestionAttribution.isExpired(pastGrace, now: Self.day1.addingTimeInterval(2 * day), registry: registry))
    }

    @Test func anExpiredEntryIsShownOnlyWhenExpiredProductsAreAskedFor() throws {
        let registry = try registry()
        let entry = SourceExpiryTests.ref("example-credit", "1", expiresAt: Self.day1)
        let inside = Self.day1.addingTimeInterval(2 * 86_400)
        #expect(!SuggestionSources.isShown(entry, registry: registry, now: inside, includeExpired: false))
        #expect(SuggestionSources.isShown(entry, registry: registry, now: inside, includeExpired: true))
        #expect(
            !SuggestionSources.isShown(
                entry, registry: registry, now: Self.day1.addingTimeInterval(8 * 86_400), includeExpired: true))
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

    @Test func theFooterCreditsTheSourceInItsOwnWordsAndNeverCoversAnUncreditedRow() {
        #expect(
            SuggestionSheetText.footer(sources: ["made-up"])
                == "Products from a made-up feed. Prices as last seen; check the page.")
        #expect(
            SuggestionSheetText.footer(
                sources: ["example-credit"], credits: ["Products from Example Co.", "Lamps by Example"])
                == "Products from Example Co. Lamps by Example. Prices as last seen; check the page.")
        #expect(
            SuggestionSheetText.footer(
                sources: ["example-credit", "made-up"], credits: ["Products from Example Co."], uncredited: ["made-up"])
                == "Products from Example Co. Other products are from a made-up feed. "
                + "Prices as last seen; check the page.")
    }

    /// Open Page opens a source's https affiliate link when there is one, else the page; the footer discloses it
    /// (decision 1025).
    @Test func openPageUsesAnHTTPSAffiliateLinkAndTheFooterDisclosesIt() {
        func product(affiliate: String?) -> SuggestionProduct {
            SuggestionProduct(
                id: "p", sources: [SourceExpiryTests.ref("example-furniture", "1", expiresAt: nil)], identifiers: [],
                name: "Example Sofa", maker: nil, category: nil, kindReading: .unmapped, size: nil, prices: [],
                pageURL: "https://shop.example.com/p/1", photoURL: nil, affiliateURL: affiliate)
        }
        #expect(
            SuggestionSheetText.openPageURL(for: product(affiliate: "https://track.example.com/c/1"))?.absoluteString
                == "https://track.example.com/c/1")
        #expect(
            SuggestionSheetText.openPageURL(for: product(affiliate: "http://track.example.com/c/1"))?.absoluteString
                == "https://shop.example.com/p/1")
        #expect(
            SuggestionSheetText.openPageURL(for: product(affiliate: nil))?.absoluteString
                == "https://shop.example.com/p/1")
        #expect(
            SuggestionSheetText.footer(sources: ["made-up"], hasAffiliateLinks: true)
                == "Products from a made-up feed. Prices as last seen; check the page. "
                + "Some links earn Drawing Room a commission.")
    }
}
