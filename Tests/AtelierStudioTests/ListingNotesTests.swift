import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The notes under a listing's model line (decision 614).
struct ListingNotesTests {
    private static func entry(_ provenance: CatalogProvenance) -> CatalogEntry {
        CatalogEntry(
            id: "made-up-chair", identifiers: [], name: "Made-Up Chair", productURL: "https://shop.example.com/p/chair",
            provenance: provenance, createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0))
    }

    private static let review = ListingReview(
        listing: ProductListing(productURL: "https://shop.example.com/p/chair", notes: [ListingNotes.noPageModel]),
        proposal: PieceFormProposal(), notes: [ListingNotes.noPageModel, "The price is the lowest variant's."])

    @Test func noPageModelIsLeftOutOnceAModelIsFound() {
        let routes: [ModelSearch.Result] = [
            .inCatalog(Self.entry(.pageModel(url: "https://shop.example.com/chair.usdz"))),
            .fromPage(Self.entry(.pageModel(url: "https://web-api.ikea.com/made-up/chair.glb"))),
            .generatedEarlier(Self.entry(.pageModel(url: "https://shop.example.com/chair.usdz"))),
        ]
        for result in routes {
            let shown = ListingNotes.shown(
                review: Self.review, search: ModelSearch(result: result, notes: [ListingNotes.noPageModel]))
            #expect(shown == ["The price is the lowest variant's."])
        }
    }

    @Test func noPageModelIsSaidOnceWhenNoneIsFound() {
        let shown = ListingNotes.shown(
            review: Self.review,
            search: ModelSearch(result: .none(reason: "x"), notes: [ListingNotes.noPageModel, "Another note."]))
        #expect(shown == [ListingNotes.noPageModel, "The price is the lowest variant's.", "Another note."])
    }

    @Test func aModelFromIKEAsViewerIsKnownByItsHost() {
        #expect(
            ListingNotes.isFromIKEAViewer(Self.entry(.pageModel(url: "https://web-api.ikea.com/made-up/chair.glb"))))
        #expect(!ListingNotes.isFromIKEAViewer(Self.entry(.pageModel(url: "https://www.ikea.com/made-up/chair.glb"))))
        #expect(!ListingNotes.isFromIKEAViewer(Self.entry(.pageModel(url: "https://shop.example.com/chair.usdz"))))
    }

    /// A reading the model answered in prose is one short line, whatever it wrote (decision 802).
    @Test func aSkippedReadingIsOneShortLine() {
        #expect(
            ListingNotes.readingSkipped(.unexpectedAnswer)
                == "The model's reading was skipped: it didn't return the expected fields.")
        let reply = "CLI exited 1: " + String(repeating: "made-up words ", count: 40) + "\n## Heading\n- more"
        let note = ListingNotes.readingSkipped(.failed(reply))
        #expect(!note.contains("\n"))
        #expect(!note.contains("## Heading"))
        #expect(note.hasSuffix("…"))
        #expect(note.count <= "The model's reading was skipped: ".count + ListingNotes.maximumReasonLength + 1)
        #expect(
            ListingNotes.readingSkipped(.failed("The model gave no answer."))
                == "The model's reading was skipped: The model gave no answer.")
    }
}
