import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `ListingProposal`: Core's structured values first, the extraction's for the rest (decision 435).
struct ListingProposalTests {
    private func listing(_ name: String) throws -> ProductListing {
        ListingParser.parse(try ListingParserTests.page(name))
    }

    @Test func structuredValuesWin() throws {
        let listing = try listing("jsonld-product-3dmodel")
        let extracted = PieceFormProposal(
            name: "Lounge Chair", kind: .armchair, width: .init(meters: 0.47, quote: "18.5\""), notes: "Made up.")
        let merged = ListingProposal.merged(listing: listing, extracted: extracted)
        #expect(merged.width?.meters == listing.dimensions.width?.value)
        #expect(abs((merged.width?.meters ?? 0) - 0.460375) < 1e-9)
        #expect(merged.name == "Made-Up Lounge Chair")
        #expect(merged.kind == .armchair)
        #expect(merged.notes == "Made up.")
        #expect(merged.price?.money == Money(amount: 80, currency: "USD"))
        #expect(merged.productURL == "https://shop.example.com/p/made-up-lounge-chair/")
        #expect(merged.dropped.contains { $0.hasPrefix("The width it gave, 18.5\"") })
        #expect(merged.dropped.contains { $0.hasPrefix("The name it gave, Lounge Chair") })
    }

    @Test func extractionFillsVisibleTextDimensions() throws {
        var listing = try listing("visible-text-only")
        listing.dimensions.height = nil
        let extracted = PieceFormProposal(
            name: "Made-Up Sleeper Sofa", maker: "Northwind Home", kind: .sofa,
            height: .init(meters: 0.82042, quote: "32.3'' H"),
            price: .init(money: Money(amount: Decimal(string: "649.99")!, currency: "USD"), quote: "$649.99"))
        let merged = ListingProposal.merged(listing: listing, extracted: extracted)
        #expect(merged.name == "Made-Up Sleeper Sofa")
        #expect(merged.maker == "Northwind Home")
        #expect(merged.height?.quote == "32.3'' H")
        #expect(abs((merged.width?.meters ?? 0) - 1.67132) < 1e-6)
        #expect(merged.price?.quote == "$649.99")
        #expect(merged.dropped.isEmpty)
    }

    @Test func withoutAnExtractionOnlyCoresValues() throws {
        let merged = ListingProposal.merged(listing: try listing("microdata-gtin"), extracted: nil)
        #expect(merged.name == "Made-Up Side Table")
        #expect(merged.kind == nil)
        #expect(merged.price?.money == Money(amount: 149, currency: "USD"))
    }

    @Test func descriptionFitsTheLimit() throws {
        var listing = try listing("jsonld-product-3dmodel")
        listing.visibleText = String(repeating: "Made-up words. ", count: 3000)
        let description = ListingProposal.description(for: listing)
        #expect(description.count <= PieceForm.maximumDescriptionLength)
        #expect(
            description.hasPrefix("Name: Made-Up Lounge Chair\nBrand: Harbor & Pine\nPrice: 80.00 USD\nWidth: 18 1/8\"")
        )
        #expect(description.contains("\nPage text:\nMade-up words."))
    }
}
