#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Suggest… reading sizes from pages on its own (decisions 1130 and 1131), over the made-up suggestion script in a
    /// temporary folder, made-up pages through stand-in loaders, a stand-in network for `robots.txt` and a `GatedClock`
    /// for the pause: no network, no model, no wall-clock pacing, never the owner's index.
    @MainActor
    struct StudioAutoSizeReadTests {
        /// A loader that hands out a made-up page once given a permit, one per load, and remembers every address it was
        /// asked for and how many loads ran at once. A canceled load ends at once.
        final class PermitPageLoader: ProductPageLoading {
            private struct State {
                var permits: Int
                var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]
                var order: [UUID] = []
                var asked: [URL] = []
                var active = 0
                var mostActive = 0
            }

            let page: ProductPage
            private let state: Mutex<State>

            init(_ page: ProductPage, permits: Int = .max) {
                self.page = page
                state = Mutex(State(permits: permits))
            }

            var asked: [URL] { state.withLock { $0.asked } }
            var mostActive: Int { state.withLock { $0.mostActive } }
            var waitingCount: Int { state.withLock { $0.waiting.count } }

            /// Lets `count` more loads finish, the longest waiting first.
            func release(_ count: Int = 1) {
                let woken = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
                    var woken: [CheckedContinuation<Bool, Never>] = []
                    var left = count
                    while left > 0, let id = state.order.first(where: { state.waiting[$0] != nil }) {
                        state.order.removeAll { $0 == id }
                        if let continuation = state.waiting.removeValue(forKey: id) { woken.append(continuation) }
                        left -= 1
                    }
                    state.permits = state.permits == .max ? .max : state.permits + left
                    return woken
                }
                for continuation in woken { continuation.resume(returning: true) }
            }

            func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
                -> ProductPage
            {
                let id = UUID()
                state.withLock {
                    $0.asked.append(url)
                    $0.active += 1
                    $0.mostActive = max($0.mostActive, $0.active)
                }
                defer { state.withLock { $0.active -= 1 } }
                let granted = await withTaskCancellationHandler {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                        let answer = state.withLock { state -> Bool? in
                            if Task.isCancelled { return false }
                            if state.permits > 0 {
                                if state.permits != .max { state.permits -= 1 }
                                return true
                            }
                            state.waiting[id] = continuation
                            state.order.append(id)
                            return nil
                        }
                        if let answer { continuation.resume(returning: answer) }
                    }
                } onCancel: {
                    let continuation = state.withLock { $0.waiting.removeValue(forKey: id) }
                    continuation?.resume(returning: false)
                }
                guard granted else { throw .timedOut }
                return page
            }
        }

        private static let allowEverything = "User-agent: *\nDisallow: /cart\n"

        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        static func page(_ name: String) throws -> ProductPage {
            try JSONDecoder().decode(
                ProductPage.self,
                from: Data(contentsOf: repoRoot.appending(path: "Fixtures/listings/pages/\(name).page.json")))
        }

        /// A stand-in network whose `shop.example.com` answers `robots` (nothing when `nil`).
        static func network(robots: String? = allowEverything) -> StandInTransport {
            let transport = StandInTransport()
            if let robots { transport.stub("https://shop.example.com/robots.txt", .body(Data(robots.utf8))) }
            return transport
        }

        /// The small fixture house on `living-rect/good`, `sofa-1` selected, the made-up index installed (with `extra`
        /// more unsized sofas), listing services over `loader` and `transport`, reading on its own set to `automatic`,
        /// the pause on `clock`, and Suggest… open.
        private func open(
            _ loader: any ProductPageLoading, transport: StandInTransport = network(), automatic: Bool = true,
            clock: GatedClock = GatedClock(), extra: Int = 0, prepare: (SuggestionStore) throws -> Void = { _ in }
        ) async throws -> (StudioModel, SuggestionStore) {
            let model = StudioModel(house: house, playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            if extra > 0 {
                try store.updateProducts { products in
                    guard let model = products.first(where: { $0.sources.first?.itemID == "MU-0102" }) else {
                        return products
                    }
                    return products
                        + (1...extra).map { index in
                            var copy = model
                            copy.id = "made-up-extra-\(index)"
                            copy.aliases = []
                            copy.identifiers = []
                            copy.name = "Made-Up Extra Sofa \(index)"
                            copy.sources = [ProductSourceRef(source: "made-up", itemID: "EXTRA-\(index)")]
                            copy.pageURL = "https://shop.example.com/products/made-up-extra-\(index)"
                            return copy
                        }
                }
            }
            try prepare(store)
            model.suggestionStore = store
            model.pieceFitChecker = { piece, layout, variant, room, _, preferred in
                PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            var services = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/product-group.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            services.pageLoader = loader
            services.transport = transport
            model.listingServices = services
            model.autoReadsSizes = automatic
            model.autoSizeReadSleep = { try await clock.sleep($0) }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            return (model, store)
        }

        /// Waits, without pacing anything, until `condition` holds.
        private func until(_ condition: @MainActor () -> Bool) async throws {
            for _ in 0..<2_000 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("The condition never held.")
            throw CancellationError()
        }

        /// Waits for the run and for every read and refresh it set off. The sheet's list first, since a new opening's run
        /// starts only once its list arrives.
        private func settle(_ model: StudioModel) async {
            await model.waitForSuggestions()
            await model.waitForAutoSizeReads()
            await model.waitForSizeReads()
            await model.waitForSuggestions()
        }

        private func robotsRequests(_ transport: StandInTransport) -> Int {
            transport.requests.filter { $0.url.path() == "/robots.txt" }.count
        }

        @Test func aReadOnItsOwnSizesTheProductsShownInOrderAndListsThem() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            let transport = Self.network()
            let (model, store) = try await open(loader, transport: transport, automatic: false)
            let shown = try #require(model.suggestionSheet?.sizeUnknown).map(\.product)
            #expect(shown.count >= 3)
            model.setAutoReadsSizes(true)
            await settle(model)
            // In the order shown, each page once, never an affiliate link.
            #expect(loader.asked == shown.compactMap { URL(string: $0.pageURL) })
            #expect(loader.mostActive == 1)
            let state = try #require(model.suggestionSheet)
            for product in shown {
                #expect(try store.pageSizes().contains { $0.productID == product.id })
                #expect(!state.sizeUnknown.contains { $0.product.id == product.id })
                let listed = try #require(state.candidates.first { $0.product.id == product.id })
                #expect(listed.pageSize != nil && listed.fit != nil)
            }
            #expect(state.sizeReadMessage?.hasPrefix("Read ") == true)
            #expect(model.notice == nil)
            #expect(!model.isAutoReadingSizes)
            // The host's robots.txt was read once for all its pages.
            #expect(robotsRequests(transport) == 1)
        }

        @Test func atMostTwelveAreReadAnOpening() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            let transport = Self.network()
            let (model, _) = try await open(loader, transport: transport, automatic: false, extra: 15)
            let shown = try #require(model.suggestionSheet?.sizeUnknown).map(\.product)
            #expect(shown.count > SuggestionAutoSizeRead.maximumPerOpening)
            model.setAutoReadsSizes(true)
            await settle(model)
            #expect(
                loader.asked
                    == shown.prefix(SuggestionAutoSizeRead.maximumPerOpening).compactMap { URL(string: $0.pageURL) })
            // The refreshes after each read start no second run in the same opening.
            model.refreshSuggestions()
            await settle(model)
            #expect(loader.asked.count == SuggestionAutoSizeRead.maximumPerOpening)
            // A new opening has its own twelve, and reads the host's robots.txt from the launch's cache.
            model.closeSuggestions()
            model.openSuggestions()
            await settle(model)
            #expect(loader.asked.count == shown.count)
            #expect(robotsRequests(transport) == 1)
        }

        @Test func closingTheSheetStopsTheRestAndThePageUnderWay() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, store) = try await open(loader)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            #expect(model.isAutoReadingSizes)
            let first = try #require(model.sizeReads.first?.key)
            #expect(model.sizeReads[first]?.isReading == true)
            model.closeSuggestions()
            #expect(!model.isAutoReadingSizes)
            #expect(model.sizeReads.isEmpty)
            await model.waitForSizeReads()
            loader.release(10)
            await settle(model)
            #expect(loader.asked.count == 1)
            #expect(try store.pageSizes().allSatisfy { $0.itemID == "MU-0101" })
            #expect(model.notice == nil)
        }

        /// The ranked list's last row counts the products still to find, down to none (decision 1144).
        @Test func theFindingRowCountsDownAsEachReadEnds() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, _) = try await open(loader)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            let planned = min(
                try #require(model.suggestionSheet?.sizeUnknown).count, SuggestionAutoSizeRead.maximumPerOpening)
            #expect(model.sizesBeingFound == planned)
            #expect(
                SuggestionSheetText.findingSizes(model.sizesBeingFound)
                    == "Finding sizes for \(planned) more products…")
            loader.release(1)
            try await until { model.sizesBeingFound == planned - 1 }
            loader.release(100)
            await settle(model)
            #expect(model.sizesBeingFound == 0)
            #expect(SuggestionSheetText.findingSizes(model.sizesBeingFound) == nil)
        }

        @Test func theFindingRowGoesWhenTheSheetCloses() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, _) = try await open(loader)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            #expect(model.sizesBeingFound > 0)
            model.closeSuggestions()
            #expect(model.sizesBeingFound == 0)
            loader.release(10)
            await settle(model)
        }

        @Test func choosingAnotherItemStopsTheFirstItemsReads() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, _) = try await open(loader)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            let sofaTarget = try #require(model.suggestionSheet?.target)
            let sofaPages = Set(
                try #require(model.suggestionSheet?.sizeUnknown).compactMap { URL(string: $0.product.pageURL) })
            model.closeSuggestions()
            model.selectedItemID = "armchair-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.target != sofaTarget)
            loader.release(10)
            await settle(model)
            // No sofa's page after the first, and no read for the sofa left.
            #expect(loader.asked.filter { sofaPages.contains($0) }.count == 1)
            #expect(!model.sizeReads.values.contains { $0.target == sofaTarget })
        }

        @Test func aPageRobotsTxtDisallowsIsNeverLoaded() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            let transport = Self.network(robots: "User-agent: *\nDisallow: /products/\n")
            let (model, _) = try await open(loader, transport: transport)
            await settle(model)
            #expect(loader.asked.isEmpty)
            #expect(model.sizeReads.isEmpty)
            #expect(robotsRequests(transport) == 1)
            #expect(!model.isAutoReadingSizes)
        }

        @Test func aRobotsTxtThatCannotBeReadSkipsItsHostForTheOpening() async throws {
            for answer: StandInTransport.Stub? in [nil, .body(Data("down".utf8), status: 503)] {
                let loader = PermitPageLoader(try Self.page("product-group"))
                let transport = Self.network(robots: nil)
                if let answer { transport.stub("https://shop.example.com/robots.txt", answer) }
                let (model, _) = try await open(loader, transport: transport)
                await settle(model)
                // Asked once for the opening, then the host's other pages skipped without asking again.
                #expect(loader.asked.isEmpty)
                #expect(robotsRequests(transport) == 1)
                #expect(model.sizeReads.isEmpty)
                // A failure is not kept: the next opening asks again, and reads once it is answered.
                transport.stub("https://shop.example.com/robots.txt", .body(Data(Self.allowEverything.utf8)))
                model.closeSuggestions()
                model.openSuggestions()
                await settle(model)
                #expect(robotsRequests(transport) == 2)
                #expect(!loader.asked.isEmpty)
            }
        }

        @Test func productsSizedFromTheirPageOrFailedThisLaunchAreSkipped() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            // MU-0103's page gave a size far outside a sofa's, kept: it stays in the section, marked, and is not read.
            let (model, _) = try await open(loader, automatic: false) { store in
                let product = try #require(try store.products().first { $0.sources.first?.itemID == "MU-0103" })
                #expect(
                    try store.recordPageSize(
                        PageSizeRecord(
                            source: "made-up", itemID: "MU-0103", productID: product.id, width: 20, depth: 9,
                            height: nil, pageURL: product.pageURL, readAt: Date())))
            }
            let state = try #require(model.suggestionSheet)
            let held = try #require(state.sizeUnknown.first { $0.product.sources.first?.itemID == "MU-0103" })
            #expect(held.pageSize != nil)
            // MU-0102's read failed this launch: a page that is not https.
            let failing = try #require(state.sizeUnknown.first { $0.product.sources.first?.itemID == "MU-0102" })
            model.suggestionSheet?.sizeUnknown = state.sizeUnknown.map { candidate in
                guard candidate.product.id == failing.product.id else { return candidate }
                var changed = candidate
                changed.product.pageURL = "http://shop.example.com/products/made-up"
                return changed
            }
            #expect(!model.readSuggestionSize(failing.product.id))
            #expect(model.sizeReadFailures.contains(failing.product.id))
            model.suggestionSheet?.sizeUnknown = state.sizeUnknown
            // The row's failure cleared, the launch still remembers it.
            model.sizeReads[failing.product.id] = nil
            model.setAutoReadsSizes(true)
            await settle(model)
            let read = Set(loader.asked)
            #expect(!read.isEmpty)
            #expect(!read.contains(URL(string: held.product.pageURL)!))
            #expect(!read.contains(URL(string: failing.product.pageURL)!))
        }

        @Test func aClickDuringAReadOnItsOwnGoesFirst() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, store) = try await open(loader)
            let shown = try #require(model.suggestionSheet?.sizeUnknown).map(\.product)
            try #require(shown.count >= 2)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            #expect(loader.asked == [URL(string: shown[0].pageURL)!])
            // The owner clicks the second row: the read on its own stops, and the click's page loads.
            #expect(model.readSuggestionSize(shown[1].id))
            #expect(model.sizeReads[shown[0].id] == nil)
            try await until { loader.asked.count == 2 && loader.waitingCount == 1 }
            #expect(loader.asked.last == URL(string: shown[1].pageURL))
            // Nothing loads beside the click's read; once it ends, the stopped product is read again, first.
            loader.release()
            try await until { loader.asked.count == 3 }
            #expect(loader.asked.last == URL(string: shown[0].pageURL))
            loader.release(20)
            await settle(model)
            #expect(try store.pageSizes().contains { $0.productID == shown[0].id })
            #expect(try store.pageSizes().contains { $0.productID == shown[1].id })
            #expect(loader.asked.filter { $0 == URL(string: shown[1].pageURL) }.count == 1)
        }

        @Test func turnedOffNothingIsReadAndTheChoiceIsKept() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            let transport = Self.network()
            let (model, _) = try await open(loader, transport: transport, automatic: false)
            await settle(model)
            #expect(loader.asked.isEmpty)
            #expect(transport.requests.isEmpty)
            // The setting is on until the owner turns it off, and kept in the app's defaults.
            let suite = "atelier-auto-size-read-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            model.autoSizeReadSetting = SuggestionAutoSizeReadSetting(defaults: defaults)
            #expect(SuggestionAutoSizeReadSetting(defaults: defaults).isOn)
            #expect(SuggestionAutoSizeReadSetting(defaults: nil).isOn)
            model.setAutoReadsSizes(false)
            #expect(!SuggestionAutoSizeReadSetting(defaults: defaults).isOn)
            model.setAutoReadsSizes(true)
            #expect(SuggestionAutoSizeReadSetting(defaults: defaults).isOn)
            await settle(model)
            #expect(!loader.asked.isEmpty)
        }

        @Test func turningItOffStopsTheRunUnderWay() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"), permits: 0)
            let (model, _) = try await open(loader)
            try await until { loader.asked.count == 1 && loader.waitingCount == 1 }
            model.setAutoReadsSizes(false)
            #expect(!model.isAutoReadingSizes)
            #expect(model.sizeReads.isEmpty)
            loader.release(10)
            await settle(model)
            #expect(loader.asked.count == 1)
        }

        @Test func pagesAreReadOneAtATimeWithAPauseBetween() async throws {
            let loader = PermitPageLoader(try Self.page("product-group"))
            let clock = GatedClock(open: false)
            let (model, _) = try await open(loader, automatic: false, clock: clock)
            let count = try #require(model.suggestionSheet?.sizeUnknown.count)
            try #require(count >= 2)
            model.setAutoReadsSizes(true)
            // The first page loads at once; the second waits for the pause.
            try await until { clock.waitingCount == 1 }
            #expect(loader.asked.count == 1)
            #expect(model.isAutoReadingSizes)
            clock.open()
            await settle(model)
            #expect(loader.asked.count == count)
            #expect(loader.mostActive == 1)
            #expect(clock.sleeps == Array(repeating: SuggestionAutoSizeRead.pause, count: count - 1))
        }
    }
#endif
