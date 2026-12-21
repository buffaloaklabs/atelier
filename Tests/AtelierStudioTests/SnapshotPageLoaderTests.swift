import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `SnapshotPageLoader`: a page Send to Drawing Room captured in Safari, read by the listing job without loading
/// anything (decision 506).
struct SnapshotPageLoaderTests {
    /// The steps a load reported.
    final class Steps: Sendable {
        let value = Mutex<[PageLoadProgress]>([])
    }

    static func fixturePage(_ name: String) throws -> ProductPage {
        let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    @Test func returnsItsPageForAnyAddress() async throws {
        let page = try Self.fixturePage("jsonld-product-3dmodel")
        let steps = Steps()
        let loaded = try await SnapshotPageLoader(page: page).load(URL(string: "https://elsewhere.example.com/")!) {
            step in steps.value.withLock { $0.append(step) }
        }
        #expect(loaded == page)
        #expect(steps.value.withLock { $0 } == [.reading])
    }

    /// The job's reading step over a snapshot: the proposal comes from the page, and no request goes to its address.
    @Test func aSnapshotRunsThroughTheJobsReadingStep() async throws {
        let page = try Self.fixturePage("jsonld-product-3dmodel")
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: "model.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: model)
        let transport = StandInTransport()
        let services = ListingServices(
            pageLoader: SnapshotPageLoader(page: page), transport: transport,
            catalog: LocalProductCatalog(url: folder.appending(path: "catalog")),
            preparer: StandInPreparer(working: model), generator: nil, spending: nil,
            photos: StandInPhotoSampler([:]), extractor: nil)
        let url = try #require(URL(string: page.finalURL))
        let job = ListingJob(url: url, services: services, workFolder: folder.appending(path: "work"))
        let review = try await job.read(extractionModel: nil)
        #expect(review.listing.name == ListingParser.parse(page).name)
        #expect(review.listing.name != nil)
        #expect(!transport.requests.contains { $0.url.absoluteString == page.finalURL })
    }

    /// A captured block page fails the reading step as the hidden view's would: `noProduct`, naming the site.
    @Test func aCapturedRefusalIsNoProduct() async throws {
        var page = try Self.fixturePage("refusal-page")
        page.finalURL = "https://shop.example.com/p/refusal"
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let services = ListingServices(
            pageLoader: SnapshotPageLoader(page: page), transport: StandInTransport(),
            catalog: LocalProductCatalog(url: folder.appending(path: "catalog")),
            preparer: StandInPreparer(working: folder.appending(path: "none.usdz")), generator: nil, spending: nil,
            photos: StandInPhotoSampler([:]), extractor: nil)
        let job = ListingJob(
            url: URL(string: page.finalURL)!, services: services, workFolder: folder.appending(path: "work"))
        await #expect {
            _ = try await job.read(extractionModel: nil)
        } throws: { error in
            guard case .noProduct(let reason) = error as? ListingFailure else { return false }
            return reason.contains("shop.example.com refused to show the page")
                && reason.hasSuffix(ListingJob.refusedCapturedHint) && !reason.contains(ListingJob.refusedHint)
        }
    }
}
