#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
    import AtelierTestSupport
    import CoreGraphics
    import Foundation
    import ImageIO
    import Synchronization
    import Testing
    import UniformTypeIdentifiers

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Suggest…'s thumbnails in the studio (decisions 1012 to 1014, 1016, 1017 and 1021): which rows may load one, the
    /// cache's line, its bound and its cancellation, a failure kept until the sheet reopens, the decode's checks, and
    /// the made-up photos the screenshots draw. Every network here is a stand-in.
    @MainActor
    struct SuggestionThumbnailTests {
        static func request(_ id: String, host: String = "img.example.com", source: String = "made-up")
            -> SuggestionThumbnailRequest
        {
            SuggestionThumbnailRequest(
                productID: id, url: URL(string: "https://\(host)/made-up/\(id).jpg")!, source: source)
        }

        /// A loader whose every load waits until canceled.
        static func hanging() -> StandInThumbnailLoader {
            StandInThumbnailLoader { _ in
                try? await Task.sleep(for: .seconds(600))
                return nil
            }
        }

        static func drawn() -> StandInThumbnailLoader {
            StandInThumbnailLoader { SampleThumbnailImages.photo(for: $0) }
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            return model
        }

        // MARK: The model

        // MARK: The saved suggestion's row (decision 1032)

        @Test func aSavedSuggestionKeepsTheImageSuggestShowedWithTheSheetClosed() async throws {
            let model = try await openGood()
            model.thumbnailBinding = .drawn()
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            let candidate = try #require(state.candidates.first { state.thumbnails[$0.product.id] != nil })
            let request = try #require(state.thumbnails[candidate.product.id])
            model.suggestionThumbnails.want(request)
            await model.suggestionThumbnails.waitForLoads()
            #expect(model.suggestionThumbnails.image(for: request) != nil)
            model.closeSuggestions()
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            model.suggestionPieceSaved(
                piece, target: state.target, source: candidate.product.sources.first?.source, thumbnail: request)
            #expect(model.savedSuggestions.first?.thumbnail == request)
            // Carried over from Suggest…'s cache: nothing is asked again.
            #expect(model.savedSuggestionThumbnails.image(for: request) != nil)
            #expect(model.savedSuggestionThumbnails.inFlight == 0 && model.savedSuggestionThumbnails.queued == 0)
        }

        @Test func aSavedRowLoadsItsThumbnailThroughTheBoundLoaderAndLetsItGoWhenDone() async throws {
            let model = try await openGood()
            let loader = Self.drawn()
            model.thumbnailBinding = .standIn(loader, scripted: true)
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            let request = Self.request("saved-1", host: "img.example.com")
            model.suggestionPieceSaved(
                piece, target: SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1"),
                thumbnail: request)
            #expect(model.savedSuggestionThumbnails.hasLoader && loader.requests.isEmpty)
            // The row comes on screen: its thumbnail is loaded with the sheet closed, and kept in memory.
            await model.prepareSavedSuggestionThumbnails()
            #expect(loader.requests == [request])
            #expect(model.savedSuggestionThumbnails.image(for: request) != nil)
            #expect(model.suggestionThumbnails.image(for: request) == nil)
            // Closing a Suggest… sheet does not touch the saved row's cache.
            model.openSuggestions()
            await model.waitForSuggestions()
            model.closeSuggestions()
            #expect(model.savedSuggestionThumbnails.hasLoader)
            let saved = try #require(model.savedSuggestions.first)
            model.forgetSaved(saved.id)
            #expect(!model.savedSuggestionThumbnails.hasLoader)
            #expect(model.savedSuggestionThumbnails.image(for: request) != nil)
        }

        @Test func aSavedSuggestionWithNoThumbnailAsksForNothing() async throws {
            let model = try await openGood()
            let loader = Self.drawn()
            model.thumbnailBinding = .standIn(loader, scripted: true)
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            model.suggestionPieceSaved(
                piece, target: SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1"))
            await model.prepareSavedSuggestionThumbnails()
            #expect(model.savedSuggestions.first?.thumbnail == nil && loader.requests.isEmpty)
            #expect(!model.savedSuggestionThumbnails.hasLoader)
        }

        @Test func theScriptedSavedRowGetsAMadeUpThumbnailUnderThePolicy() async throws {
            let model = try await openGood()
            #expect(model.firstSuggestionThumbnail() == nil)
            model.thumbnailBinding = .drawn()
            let request = try #require(model.firstSuggestionThumbnail())
            #expect(request.source == "made-up" && request.url.host()?.hasSuffix("example.com") == true)
        }

        @Test func theMadeUpFeedAsksNoThumbnailInTheApp() async throws {
            let model = try await openGood()
            model.thumbnailBinding = .standIn(Self.drawn(), scripted: false)
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(!state.candidates.isEmpty && state.thumbnails.isEmpty)
        }

        @Test func everyMadeUpRowMayLoadItsPhotoTheSizeUnknownOnesToo() async throws {
            let model = try await openGood()
            model.thumbnailBinding = .drawn()
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(!state.candidates.isEmpty && !state.sizeUnknown.isEmpty)
            for candidate in state.candidates + state.sizeUnknown {
                let request = state.thumbnails[candidate.product.id]
                if let photo = candidate.product.photoURL {
                    #expect(request?.url.absoluteString == photo && request?.source == "made-up")
                } else {
                    #expect(request == nil)
                }
            }
            #expect(state.sizeUnknown.contains { state.thumbnails[$0.product.id] != nil })
        }

        @Test func theSheetLoadsThroughTheBoundLoaderAndCancelsOnClose() async throws {
            let model = try await openGood()
            let loader = Self.drawn()
            model.thumbnailBinding = .standIn(loader, scripted: true)
            model.openSuggestions()
            await model.waitForSuggestions()
            await model.prepareSuggestionThumbnails(rows: 3)
            let state = try #require(model.suggestionSheet)
            let shown = state.candidates.prefix(3).compactMap { state.thumbnails[$0.product.id] }
            #expect(!shown.isEmpty)
            #expect(shown.allSatisfy { model.suggestionThumbnails.image(for: $0) != nil })
            #expect(shown.allSatisfy { model.suggestionThumbnails.slot(for: $0).image != nil })
            #expect(Set(loader.requests) == Set(shown))
            // Closing the sheet cancels what runs; the decoded images stay for the session.
            model.suggestionThumbnails.setLoader(Self.hanging())
            model.suggestionThumbnails.want(Self.request("MU-9999"))
            #expect(model.suggestionThumbnails.inFlight == 1)
            model.closeSuggestions()
            await model.suggestionThumbnails.waitForLoads()
            #expect(model.suggestionThumbnails.inFlight == 0 && model.suggestionThumbnails.queued == 0)
            #expect(model.suggestionThumbnails.failed.isEmpty)
            #expect(shown.allSatisfy { model.suggestionThumbnails.image(for: $0) != nil })
        }

        @Test func aFailureIsAskedAgainWhenTheSheetReopensOnly() async throws {
            let model = try await openGood()
            let loader = StandInThumbnailLoader { _ in nil }
            model.thumbnailBinding = .standIn(loader, scripted: true)
            model.openSuggestions()
            await model.waitForSuggestions()
            await model.prepareSuggestionThumbnails(rows: 1)
            let first = loader.requests.count
            #expect(first == 1 && model.suggestionThumbnails.failed.count == 1)
            // Not again while the sheet is up.
            await model.prepareSuggestionThumbnails(rows: 1)
            #expect(loader.requests.count == first)
            model.closeSuggestions()
            model.openSuggestions()
            #expect(model.suggestionThumbnails.failed.isEmpty)
            await model.waitForSuggestions()
            await model.prepareSuggestionThumbnails(rows: 1)
            #expect(loader.requests.count == first + 1)
        }

        @Test func noLoaderLoadsNothing() async throws {
            let model = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            await model.prepareSuggestionThumbnails()
            let state = try #require(model.suggestionSheet)
            #expect(state.thumbnails.isEmpty)
            #expect(model.suggestionThumbnails.inFlight == 0 && model.suggestionThumbnails.queued == 0)
        }

        // MARK: The cache

        @Test func atMostFourLoadAtOnceAndTheRestWaitInOrder() async throws {
            let cache = SuggestionThumbnailCache()
            cache.setLoader(Self.hanging())
            for index in 1...6 { cache.want(Self.request("MU-\(index)")) }
            cache.want(Self.request("MU-1"))
            #expect(cache.inFlight == SuggestionThumbnailCache.maximumInFlight && cache.queued == 2)
            // A row scrolled away gives up its load; its slot is free once the load has ended, never sooner.
            cache.release(Self.request("MU-2"))
            #expect(cache.inFlight == 4 && cache.queued == 2)
            try await Wait.until("a queued photo to start or leave the line") { cache.queued != 2 }
            #expect(cache.inFlight == 4 && cache.queued == 1)
            cache.release(Self.request("MU-6"))
            #expect(cache.inFlight == 4 && cache.queued == 0)
            cache.cancelAll()
            await cache.waitForLoads()
            #expect(cache.inFlight == 0 && cache.queued == 0)
            // A canceled load is not a failure.
            #expect(cache.failed.isEmpty)
        }

        @Test func aFailureIsKeptAndNeverAskedAgainWhileTheSheetIsUp() async {
            let cache = SuggestionThumbnailCache()
            let loader = StandInThumbnailLoader { url in
                url.lastPathComponent == "MU-1.jpg" ? nil : Data("not an image".utf8)
            }
            cache.setLoader(loader)
            cache.want(Self.request("MU-1"))
            cache.want(Self.request("MU-2"))
            await cache.waitForLoads()
            #expect(cache.failed == [Self.request("MU-1"), Self.request("MU-2")])
            for _ in 0..<3 {
                cache.want(Self.request("MU-1"))
                cache.want(Self.request("MU-2"))
                await cache.waitForLoads()
            }
            #expect(loader.requests.count == 2)
            #expect(cache.image(for: Self.request("MU-1")) == nil)
        }

        @Test func aReleasedRowLoadsAgainWhenItComesBack() async {
            let cache = SuggestionThumbnailCache()
            cache.setLoader(Self.hanging())
            cache.want(Self.request("MU-1"))
            cache.release(Self.request("MU-1"))
            await cache.waitForLoads()
            let drawn = Self.drawn()
            cache.setLoader(drawn)
            cache.want(Self.request("MU-1"))
            await cache.waitForLoads()
            #expect(cache.image(for: Self.request("MU-1")) != nil && cache.failed.isEmpty)
            #expect(drawn.requests == [Self.request("MU-1")])
        }

        @Test func aPhotoThatArrivesAfterItsRowLeftIsKeptAndHeldItsSlot() async throws {
            let photo = try #require(SampleThumbnailImages.photo(for: Self.request("MU-1").url))
            /// A download that had finished: its bytes come back whatever the cancel says.
            struct Finished: SuggestionThumbnailLoading {
                let photo: Data
                func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult {
                    await withCheckedContinuation { continuation in
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { continuation.resume() }
                    }
                    return .loaded(photo)
                }
            }
            let cache = SuggestionThumbnailCache()
            cache.setLoader(Finished(photo: photo))
            for index in 1...5 { cache.want(Self.request("MU-\(index)")) }
            cache.release(Self.request("MU-1"))
            // The released load still holds its slot until it ends, so the fifth row still waits.
            #expect(cache.inFlight == 4 && cache.queued == 1)
            await cache.waitForLoads()
            #expect(cache.image(for: Self.request("MU-1")) != nil)
            #expect((1...5).allSatisfy { cache.image(for: Self.request("MU-\($0)")) != nil })
        }

        @Test func aLoadThatWasNeverSentGoesBackInLineOnce() async {
            let cache = SuggestionThumbnailCache()
            let calls = TestCounter()
            struct NotTried: SuggestionThumbnailLoading {
                let calls: TestCounter
                func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult {
                    calls.increment()
                    return .notTried
                }
            }
            cache.setLoader(NotTried(calls: calls))
            cache.want(Self.request("MU-1"))
            await cache.waitForLoads()
            #expect(calls.value == 2)
            #expect(cache.failed.isEmpty && cache.image(for: Self.request("MU-1")) == nil)
        }

        @Test func theLeastRecentlyShownImageIsLetGoPastCapacity() async {
            let cache = SuggestionThumbnailCache(capacity: 2)
            cache.setLoader(Self.drawn())
            for index in 1...3 {
                cache.want(Self.request("MU-\(index)"))
                await cache.waitForLoads()
            }
            #expect(cache.image(for: Self.request("MU-1")) == nil)
            #expect(cache.slot(for: Self.request("MU-1")).image == nil)
            #expect(cache.image(for: Self.request("MU-3")) != nil)
        }

        /// Rows flicked past over the live loader and a plugin at ten a second, on a clock that moves only when told:
        /// the rows now on screen still load, and no load waits more than a few turns, because the rows that left gave
        /// their turns back (decision 1016).
        @Test func rowsOnScreenStillLoadAfterAScrollPastMany() async throws {
            let data = try temporaryDirectory()
            let scratch = try temporaryDirectory()
            let mock = MockCatalogPlugin()
            try await mock.installAndRun(dataDirectory: data, scratch: scratch)
            let requests = (1...60).map { Self.request("MC-\($0)", host: mock.host, source: mock.id) }
            var stubs: [String: StandInTransport.Stub] = [:]
            for request in requests {
                stubs[request.url.absoluteString] = .body(try #require(SampleThumbnailImages.photo(for: request.url)))
            }
            let network = StandInTransport(stubs)
            let clock = GatedClock(open: false)
            let cache = SuggestionThumbnailCache()
            cache.setLoader(
                SuggestionThumbnailLoader(
                    base: network, dataDirectory: data, now: { clock.now }, sleep: { try await clock.sleep($0) }))
            // Each row comes on screen and leaves as the next arrives; the last four stay. Every row but the first, which
            // goes at once, is waiting at the clock for its turn before the next arrives, so each took one.
            for (index, request) in requests.enumerated() {
                cache.want(request)
                if index >= 4 { cache.release(requests[index - 4]) }
                var looks = 0
                while clock.sleeps.count < index, looks < 1_000_000 {
                    looks += 1
                    await Task.yield()
                }
                try #require(clock.sleeps.count == index)
            }
            clock.open()
            await cache.waitForLoads()
            #expect(requests.suffix(4).allSatisfy { cache.image(for: $0) != nil })
            #expect(cache.failed.isEmpty)
            // Without turns given back, the last rows would wait about six seconds behind the rows that left.
            #expect(clock.sleeps.allSatisfy { $0 <= .seconds(1) })
        }

        /// A row that leaves and returns while its load unwinds, twice, still loads: our own cancels do not use up its
        /// one retry (decision 1016).
        @Test func aRowBackWhileItsLoadUnwindsLoadsHoweverOftenItReturns() async throws {
            let photo = try #require(SampleThumbnailImages.photo(for: Self.request("MU-1").url))
            let calls = TestCounter()
            /// Hangs until canceled for its first two loads; answers the third.
            struct Hanging: SuggestionThumbnailLoading {
                let calls: TestCounter
                let photo: Data
                func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult {
                    calls.increment()
                    guard calls.value > 2 else {
                        try? await Task.sleep(for: .seconds(600))
                        return .notTried
                    }
                    return .loaded(photo)
                }
            }
            let cache = SuggestionThumbnailCache()
            cache.setLoader(Hanging(calls: calls, photo: photo))
            cache.want(Self.request("MU-1"))
            for round in 1...2 {
                try await Wait.until("photo \(round) to be asked for") { calls.value >= round }
                cache.release(Self.request("MU-1"))
                cache.want(Self.request("MU-1"))
                try await Wait.until("photo \(round) to be let go of") { cache.inFlight != 1 || calls.value != round }
            }
            await cache.waitForLoads()
            #expect(calls.value == 3)
            #expect(cache.image(for: Self.request("MU-1")) != nil && cache.failed.isEmpty)
        }

        // MARK: Decoding and the made-up photos

        /// PNG, TIFF or other bytes of a `width` × `height` image.
        static func encoded(width: Int, height: Int, type: UTType) -> Data {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let data = NSMutableData()
            let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
            return data as Data
        }

        // MARK: The larger photo (decision 1540)

        @Test func theLargerPhotoIsAskedOfTheSameLoaderOnlyWhenOpened() async throws {
            let photo = Self.encoded(width: 1500, height: 900, type: .jpeg)
            let loader = StandInThumbnailLoader { _ in photo }
            let cache = SuggestionThumbnailCache()
            let larger = try #require(cache.enlarged)
            #expect(larger.enlarged == nil)
            cache.setLoader(loader)
            let request = Self.request("a")
            cache.want(request)
            await cache.waitForLoads()
            #expect(loader.requests == [request])
            #expect(cache.image(for: request)?.width == SuggestionThumbnailCache.maximumPixelSize)
            #expect(larger.image(for: request) == nil)
            let slot = larger.slot(for: request)
            larger.open(request)
            await larger.waitForLoads()
            #expect(loader.requests == [request, request])
            #expect(slot.image?.width == SuggestionThumbnailCache.enlargedPixelSize)
            // Closed, it is let go, so the next click asks the loader, and with it the terms, again.
            larger.release(request)
            #expect(slot.image == nil && larger.image(for: request) == nil)
            larger.open(request)
            await larger.waitForLoads()
            #expect(loader.requests.count == 3)
            // A change of the plugins asks again for the one open.
            larger.askAgain()
            #expect(slot.image == nil)
            await larger.waitForLoads()
            #expect(loader.requests.count == 4)
            #expect(slot.image != nil)
            cache.cancelAll()
            #expect(larger.image(for: request) == nil && !larger.hasLoader)
            #expect(cache.image(for: request) != nil)
        }

        @Test func aLargerPhotoStillLoadingWhenItClosesIsNotKept() async throws {
            let photo = Self.encoded(width: 1500, height: 900, type: .jpeg)
            for closesSheet in [false, true] {
                let cache = SuggestionThumbnailCache()
                let larger = try #require(cache.enlarged)
                cache.setLoader(StandInThumbnailLoader { _ in photo })
                let request = Self.request("a")
                larger.open(request)
                #expect(larger.inFlight == 1)
                if closesSheet { cache.cancelAll() } else { larger.release(request) }
                await larger.waitForLoads()
                #expect(larger.image(for: request) == nil)
            }
        }

        @Test func aLargerPhotoThatFailedIsAskedAgainWithTheNextClick() async throws {
            let loader = StandInThumbnailLoader { _ in nil }
            let cache = SuggestionThumbnailCache()
            let larger = try #require(cache.enlarged)
            cache.setLoader(loader)
            let request = Self.request("a")
            let slot = larger.slot(for: request)
            larger.open(request)
            await larger.waitForLoads()
            #expect(slot.hasFailed)
            #expect(loader.requests.count == 1)
            larger.release(request)
            larger.open(request)
            #expect(!slot.hasFailed)
            await larger.waitForLoads()
            #expect(slot.hasFailed)
            #expect(loader.requests.count == 2)
        }

        @Test func aThumbnailIsDecodedSmall() throws {
            let photo = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let image = try #require(SuggestionThumbnailCache.decode(photo))
            #expect(max(image.width, image.height) <= SuggestionThumbnailCache.maximumPixelSize)
            #expect(SuggestionThumbnailCache.decode(Data("not an image".utf8)) == nil)
            #expect(SuggestionThumbnailCache.decode(Data()) == nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: 40, height: 30, type: .jpeg)) != nil)
        }

        /// The header is read before any pixel is decoded (decision 1017): too many pixels a side, or a type that is
        /// not a product photo's, is refused.
        @Test func anOversizedOrUnexpectedImageIsRefusedBeforeDecoding() {
            let limit = SuggestionThumbnailCache.maximumSourcePixels
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: limit, height: 1, type: .png)) != nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: limit + 1, height: 1, type: .png)) == nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: 1, height: limit + 1, type: .png)) == nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: 40, height: 30, type: .tiff)) == nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: 40, height: 30, type: .gif)) == nil)
            #expect(SuggestionThumbnailCache.decode(Self.encoded(width: 40, height: 30, type: .bmp)) == nil)
        }

        @Test func theMadeUpPhotosAreOnlyForExampleHostsAndDifferByProduct() throws {
            let first = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let again = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let other = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0003").url))
            #expect(first == again && first != other)
            #expect(SampleThumbnailImages.photo(for: URL(string: "https://example.net/a.jpg")!) == nil)
            #expect(SampleThumbnailImages.photo(for: URL(string: "https://notexample.com/a.jpg")!) == nil)
        }
    }

    /// A count a stand-in loader adds to from any task.
    final class TestCounter: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func increment() { count.withLock { $0 += 1 } }
    }
#endif
