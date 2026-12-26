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

        private func scripted(_ generator: ListingScript.Generator = .done, withoutPageModels: Bool = true) throws
            -> ScriptedListingServices
        {
            try ScriptedListingServices(
                script: ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: withoutPageModels,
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

        // MARK: The generation (decision 1822)

        /// A generator whose first wait fails with `failure`, after Tripo took the task; later ones go as `inner`'s.
        private final class FailingOnceGenerator: ModelGenerating {
            private let hasFailed = Mutex(false)
            let inner: StandInGenerator
            let failure: GenerationError
            var service: String { inner.service }

            init(inner: StandInGenerator, failure: GenerationError) {
                self.inner = inner
                self.failure = failure
            }

            func estimate(_ options: GenerationOptions) -> Money { inner.estimate(options) }

            func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
                try await inner.submit(photo: photo, options: options)
            }

            func wait(
                for task: SubmittedGeneration, into folder: URL,
                progress: @escaping @Sendable (GenerationProgress) -> Void
            ) async throws(GenerationError) -> GeneratedModel {
                let fails = hasFailed.withLock { failed in
                    defer { failed = true }
                    return !failed
                }
                if fails { throw failure }
                return try await inner.wait(for: task, into: folder, progress: progress)
            }
        }

        /// Spending whose first reservation cannot be read, as with a ledger the Mac could not open.
        private final class UnreadableOnceSpending: GenerationSpending {
            private let hasFailed = Mutex(false)
            let inner: StandInSpending

            init(inner: StandInSpending) { self.inner = inner }

            func monthToDate() async throws(SpendingError) -> Money { try await inner.monthToDate() }
            func cap() async throws(SpendingError) -> Money { try await inner.cap() }
            func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation {
                let fails = hasFailed.withLock { failed in
                    defer { failed = true }
                    return !failed
                }
                if fails { throw .unusable("made-up: the ledger could not be read") }
                return try await inner.reserve(estimate: estimate, service: service)
            }
            func settle(_ reservation: SpendingReservation, cost: Money) async {
                await inner.settle(reservation, cost: cost)
            }
            func release(_ reservation: SpendingReservation) async { await inner.release(reservation) }
        }

        /// Adds the chair, confirms its photo as Generate does and waits for what follows, its sheet open.
        private func generate(_ services: ListingServices) async throws -> (StudioModel, UUID) {
            let model = model(services)
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.confirmGeneration()
            await model.waitForListing()
            model.openListingRow(id)
            return (model, id)
        }

        /// A generation Tripo took whose model did not arrive stops at its record, and Retry Download brings the model
        /// without a second generation.
        @Test(arguments: [
            GenerationError.timedOut, .downloadFailed("made-up: the connection dropped"),
            .checkFailed(code: -1, message: "made-up: no answer."),
        ])
        func aPaidModelThatDidNotArriveIsDownloadedAgain(failure: GenerationError) async throws {
            let scripted = try scripted()
            let generator = try #require(scripted.generator)
            var services = scripted.services
            services.generator = FailingOnceGenerator(inner: generator, failure: failure)
            let (model, id) = try await generate(services)
            guard case .review(_, let search?)? = model.listingSheet?.phase,
                case .pendingGeneration(let pending, let reason) = search.result
            else {
                Issue.record("expected the paid generation, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(pending.canRetry && reason.contains(failure.description))
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.pendingGeneration))
            #expect(model.notice?.message == failure.description)
            #expect(model.generationLine.running.isEmpty && model.listingConsents.isEmpty)
            model.retryPendingGeneration()
            await model.waitForListing()
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.readyToPlace))
            #expect(generator.submitCount == 1 && scripted.spending.reservations == 1)
        }

        /// A lost answer names no task, so nothing can be downloaded; the owner discards it before any other generation.
        @Test func aGenerationWhoseAnswerWasLostIsNeverOfferedAgainUnasked() async throws {
            let scripted = try scripted()
            let generator = StandInGenerator(.losingAnswer)
            var services = scripted.services
            services.generator = generator
            let (model, id) = try await generate(services)
            guard case .review(_, let search?)? = model.listingSheet?.phase,
                case .pendingGeneration(let pending, _) = search.result
            else {
                Issue.record("expected the paid generation, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(!pending.canRetry)
            model.retryPendingGeneration()
            #expect(model.listingTasks[id] == nil)
            #expect(generator.submitCount == 1 && scripted.spending.released == 0)
        }

        /// A generation that ended without a model, or that never reached Tripo, comes back to its offer: nothing is
        /// charged, and only another press of Generate starts one.
        @Test func aGenerationThatWasNotChargedComesBackToItsOffer() async throws {
            let ended = try scripted()
            let generator = try #require(ended.generator)
            var services = ended.services
            services.generator = FailingOnceGenerator(inner: generator, failure: .ended(status: "failed"))
            try await comesBack(services, generator: generator, submitted: 1)

            let unread = try scripted()
            var unreadable = unread.services
            unreadable.catalog = LocalProductCatalog(url: directory.appending(path: "second-catalog"))
            unreadable.spending = UnreadableOnceSpending(inner: unread.spending)
            try await comesBack(unreadable, generator: try #require(unread.generator), submitted: 0)
        }

        private func comesBack(_ services: ListingServices, generator: StandInGenerator, submitted: Int) async throws {
            let (model, id) = try await generate(services)
            guard case .offer(_, _?)? = model.listingSheet?.phase else {
                Issue.record("expected the offer, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(model.listingSheet?.problem != nil && model.listingSheet?.problem == model.notice?.message)
            #expect(generator.submitCount == submitted)
            #expect(services.catalog.pendingGenerations(now: Date()).isEmpty)
            model.confirmGeneration()
            await model.waitForListing()
            #expect(generator.submitCount == submitted + 1)
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.readyToPlace))
        }

        // MARK: The search (decision 1823)

        /// Photos that could not be downloaded, as when the network dropped after the page was read, are downloaded
        /// again by Look Again, which makes the offer the first search could not.
        @Test func photosThatCouldNotBeDownloadedAreLookedForAgain() async throws {
            let scripted = try scripted()
            var services = scripted.services
            let transport = UnreachableUntilOpened(inner: services.transport)
            services.transport = transport
            let model = model(services)
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            guard case .review(_, let search?)? = model.listingSheet?.phase, case .none(let reason) = search.result
            else {
                Issue.record("expected no model, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(reason == ListingJob.noPhotoReason && model.canLookAgain)
            transport.open()
            model.lookForModelAgain()
            #expect(!model.canLookAgain)
            await model.waitForListing()
            #expect(model.listingRow(id).map(model.importStatus) == .needsYou(.choosePhoto))
            #expect(scripted.generator?.submitCount == 0 && scripted.spending.reservations == 0)
        }

        /// Looking again helps only where the search could not reach something.
        @Test func onlyASearchThatMayFindMoreIsRunAgain() {
            func search(_ reason: String) -> ModelSearch { ModelSearch(result: .none(reason: reason), notes: []) }
            #expect(ListingJob.mayFindMore(search(ListingJob.noPhotoReason)))
            #expect(ListingJob.mayFindMore(search(ListingJob.noSpendReason)))
            #expect(ListingJob.mayFindMore(search(ListingJob.noArtPhotoReason)))
            #expect(!ListingJob.mayFindMore(search(ListingJob.noArtPhotoListedReason)))
            #expect(!ListingJob.mayFindMore(search("Generating a model is not available.")))
        }

        // MARK: The page's own model (decision 1867)

        /// Fails a page's model until `open`, and then prepares it as `inner` does.
        private final class PageModelUntilOpened: ModelPreparing {
            private let isOpen = Mutex(false)
            let inner: any ModelPreparing
            let failure: ModelPreparationError

            init(inner: any ModelPreparing, failure: ModelPreparationError) {
                self.inner = inner
                self.failure = failure
            }

            func open() { isOpen.withLock { $0 = true } }

            func prepare(
                _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
            ) async throws(ModelPreparationError) -> PreparedPageModel {
                guard isOpen.withLock({ $0 }) else { throw failure }
                return try await inner.prepare(links, workFolder: workFolder, progress: progress)
            }

            func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
                try await inner.prepare(file: file, workFolder: workFolder)
            }
        }

        private func offered(
            _ failure: ModelPreparationError
        ) async throws -> (StudioModel, UUID, PageModelUntilOpened, ScriptedListingServices) {
            let scripted = try scripted(withoutPageModels: false)
            var services = scripted.services
            let preparer = PageModelUntilOpened(inner: services.preparer, failure: failure)
            services.preparer = preparer
            let model = model(services)
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            return (model, id, preparer, scripted)
        }

        /// A free model that could not be downloaded is tried again from the paid offer, which stays as it was until the
        /// model arrives; nothing is paid for.
        @Test func thePagesModelIsTriedAgainFromTheOffer() async throws {
            let (model, id, preparer, scripted) = try await offered(.notDownloaded(["A made-up time-out."]))
            guard case .offer(let offer, _)? = model.listingSheet?.phase else {
                Issue.record("expected the offer, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(offer.photos.count > 0 && model.canRetryPageModel)
            model.selectListingPhoto(offer.photos.count - 1)
            let before = model.listingSheet?.phase

            model.retryPageModel()
            #expect(!model.canRetryPageModel)
            await model.waitForListing()
            #expect(model.listingSheet?.phase == before)
            #expect(model.listingSheet?.problem == "A made-up time-out." && model.canRetryPageModel)

            preparer.open()
            model.retryPageModel()
            await model.waitForListing()
            guard case .review(_, let search?)? = model.listingSheet?.phase, case .fromPage(let entry) = search.result
            else {
                Issue.record("expected the page's model, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(model.listingRow(id)?.entry == entry && model.listingSheet?.problem == nil)
            #expect(!model.canRetryPageModel)
            #expect(scripted.generator?.submitCount == 0 && scripted.spending.reservations == 0)
        }

        /// A model that arrived and could not be used stays so, and has no Try Again.
        @Test func aModelThatCannotBeUsedIsNotTriedAgain() async throws {
            let (model, _, _, _) = try await offered(.noUsableModel(["A made-up broken file."]))
            guard case .offer? = model.listingSheet?.phase else {
                Issue.record("expected the offer, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(!model.canRetryPageModel)
        }

        /// No download arrives until `open`.
        private final class UnreachableUntilOpened: HTTPTransport {
            private let isOpen = Mutex(false)
            let inner: any HTTPTransport

            init(inner: any HTTPTransport) { self.inner = inner }

            func open() { isOpen.withLock { $0 = true } }

            func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
                guard isOpen.withLock({ $0 }) else { throw .unreachable("made-up: no connection") }
                return try await inner.data(for: request)
            }

            func download(
                _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
            ) async throws(TransportError) {
                guard isOpen.withLock({ $0 }) else { throw .unreachable("made-up: no connection") }
                try await inner.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
            }
        }
    }
#endif
