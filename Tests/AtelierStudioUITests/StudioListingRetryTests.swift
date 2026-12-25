#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The way on from an import that stopped, once what stopped it is fixed (decisions 1821 to 1823): every service is
    /// scripted, so no test loads a page or generates.
    @MainActor
    final class StudioListingRetryTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private static let chair = URL(string: "https://shop.example.com/p/made-up-lounge-chair/")!

        /// A loader that fails its first load with `failure`, as with no network, and then loads as `inner` does.
        private final class FailingOnceLoader: ProductPageLoading {
            private let count = Mutex(0)
            let inner: any ProductPageLoading
            let failure: PageLoadError

            init(inner: any ProductPageLoading, failure: PageLoadError) {
                self.inner = inner
                self.failure = failure
            }

            var loads: Int { count.withLock { $0 } }

            func load(
                _ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void
            ) async throws(PageLoadError) -> ProductPage {
                let load = count.withLock { count in
                    count += 1
                    return count
                }
                if load == 1 { throw failure }
                return try await inner.load(url, progress: progress)
            }
        }

        private func scripted(_ generator: ListingScript.Generator = .done) throws -> ScriptedListingServices {
            try ScriptedListingServices(
                script: ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: true,
                    generator: generator,
                    photoStats: [
                        PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
                    ]),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog"))
        }

        private func model(_ services: ListingServices) -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = services
            return model
        }

        // MARK: The page (decision 1821)

        /// A page that did not load is read again from its row, which keeps its address and goes on as any other.
        @Test(arguments: [
            PageLoadError.unreachable("made-up: no connection"), .timedOut,
            .blocked(site: "shop.example.com", status: 429),
        ])
        func aPageThatDidNotLoadIsReadAgain(failure: PageLoadError) async throws {
            var services = try scripted().services
            let loader = FailingOnceLoader(inner: services.pageLoader, failure: failure)
            services.pageLoader = loader
            let model = model(services)
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            guard case .failed? = model.listingSheet?.phase else {
                Issue.record("expected a failure")
                return
            }
            #expect(model.canReadListingAgain(id))
            model.readListingAgain(id)
            #expect(model.listingSheet?.phase == .reading)
            #expect(!model.canReadListingAgain(id))
            await model.waitForListing()
            #expect(loader.loads == 2)
            #expect(model.listingRows.map(\.url) == [Self.chair])
            guard case .offer? = model.listingSheet?.phase else {
                Issue.record("expected the offer, got \(String(describing: model.listingSheet?.phase))")
                return
            }
        }

        /// A page sent from Safari reads the same every time, so it is not read again: its words say to send it again.
        @Test func aCapturedPageIsNotReadAgain() async throws {
            var services = try scripted().services
            services.pageLoader = CapturedBlockPage()
            let model = model(services)
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            guard case .failed(_, let reason)? = model.listingRow(id)?.phase else {
                Issue.record("expected a failure")
                return
            }
            #expect(reason.contains(ListingJob.refusedCapturedHint))
            #expect(!model.canReadListingAgain(id))
            model.readListingAgain(id)
            #expect(model.listingTasks[id] == nil)
        }

        private struct CapturedBlockPage: ProductPageLoading {
            var isCapturedPage: Bool { true }

            func load(
                _ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void
            ) async throws(PageLoadError) -> ProductPage {
                throw .blocked(site: "shop.example.com", status: nil)
            }
        }
    }
#endif
