#if os(macOS)
    import AtelierCore
    import AtelierPluginTestSupport
    import CoreGraphics
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Suggest…'s thumbnails in the studio (decisions 1012 to 1014): which rows may load one, the cache's line, its
    /// bound and its cancellation, a failure kept and never asked again, and the made-up photos the screenshots draw.
    /// Every loader here is a stand-in; nothing reaches the network.
    @MainActor
    struct SuggestionThumbnailTests {
        static func request(_ id: String) -> SuggestionThumbnailRequest {
            SuggestionThumbnailRequest(
                productID: id, url: URL(string: "https://img.example.com/made-up/\(id).jpg")!, source: "made-up")
        }

        /// A loader whose every load waits until canceled.
        static func hanging() -> StandInThumbnailLoader {
            StandInThumbnailLoader { _ in
                try? await Task.sleep(for: .seconds(600))
                return nil
            }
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

        @Test func theMadeUpFeedAsksNoThumbnailInTheApp() async throws {
            let model = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(!state.candidates.isEmpty && state.thumbnails.isEmpty)
        }

        @Test func everyMadeUpRowMayLoadItsPhotoTheSizeUnknownOnesToo() async throws {
            let model = try await openGood()
            model.thumbnailsScripted = true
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
            let loader = StandInThumbnailLoader { SampleThumbnailImages.photo(for: $0) }
            model.makeThumbnailLoader = { loader }
            model.thumbnailsScripted = true
            model.openSuggestions()
            await model.waitForSuggestions()
            await model.prepareSuggestionThumbnails(rows: 3)
            let state = try #require(model.suggestionSheet)
            let shown = state.candidates.prefix(3).compactMap { state.thumbnails[$0.product.id] }
            #expect(!shown.isEmpty)
            #expect(shown.allSatisfy { model.suggestionThumbnails.image(for: $0) != nil })
            #expect(Set(loader.requests) == Set(shown))
            // Closing the sheet cancels what runs and waits; the decoded images stay for the session.
            model.suggestionThumbnails.setLoader(Self.hanging())
            model.suggestionThumbnails.want(Self.request("MU-9999"))
            #expect(model.suggestionThumbnails.inFlight == 1)
            model.closeSuggestions()
            #expect(model.suggestionThumbnails.inFlight == 0 && model.suggestionThumbnails.queued == 0)
            #expect(shown.allSatisfy { model.suggestionThumbnails.image(for: $0) != nil })
        }

        @Test func aFailureIsAskedAgainWhenTheSheetReopensOnly() async throws {
            let model = try await openGood()
            let loader = StandInThumbnailLoader { _ in nil }
            model.makeThumbnailLoader = { loader }
            model.thumbnailsScripted = true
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
            #expect(
                state.candidates.allSatisfy { candidate in
                    state.thumbnails[candidate.product.id].map { model.suggestionThumbnails.image(for: $0) == nil }
                        ?? true
                })
            #expect(model.suggestionThumbnails.inFlight == 0 && model.suggestionThumbnails.queued == 0)
        }

        // MARK: The cache

        @Test func atMostFourLoadAtOnceAndTheRestWaitInOrder() {
            let cache = SuggestionThumbnailCache()
            let loader = Self.hanging()
            cache.setLoader(loader)
            for index in 1...6 { cache.want(Self.request("MU-\(index)")) }
            cache.want(Self.request("MU-1"))
            #expect(cache.inFlight == SuggestionThumbnailCache.maximumInFlight && cache.queued == 2)
            // A row scrolled away gives up its load, and the next in line starts.
            cache.release(Self.request("MU-2"))
            #expect(cache.inFlight == 4 && cache.queued == 1)
            cache.release(Self.request("MU-6"))
            #expect(cache.inFlight == 4 && cache.queued == 0)
            cache.cancelAll()
            #expect(cache.inFlight == 0 && cache.queued == 0)
            // A canceled load is not a failure.
            #expect(cache.failed.isEmpty)
        }

        @Test func aFailureIsKeptAndNeverAskedAgain() async {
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
            let drawn = StandInThumbnailLoader { SampleThumbnailImages.photo(for: $0) }
            cache.setLoader(drawn)
            cache.want(Self.request("MU-1"))
            await cache.waitForLoads()
            #expect(cache.image(for: Self.request("MU-1")) != nil && cache.failed.isEmpty)
            #expect(drawn.requests == [Self.request("MU-1")])
        }

        @Test func theLeastRecentlyShownImageIsLetGoPastCapacity() async {
            let cache = SuggestionThumbnailCache(capacity: 2)
            cache.setLoader(StandInThumbnailLoader { SampleThumbnailImages.photo(for: $0) })
            for index in 1...3 {
                cache.want(Self.request("MU-\(index)"))
                await cache.waitForLoads()
            }
            #expect(cache.image(for: Self.request("MU-1")) == nil)
            #expect(cache.image(for: Self.request("MU-3")) != nil)
        }

        // MARK: Decoding and the made-up photos

        @Test func aThumbnailIsDecodedSmall() throws {
            let photo = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let image = try #require(SuggestionThumbnailCache.decode(photo))
            #expect(max(image.width, image.height) <= SuggestionThumbnailCache.maximumPixelSize)
            #expect(SuggestionThumbnailCache.decode(Data("not an image".utf8)) == nil)
            #expect(SuggestionThumbnailCache.decode(Data()) == nil)
        }

        @Test func theMadeUpPhotosAreOnlyForExampleHostsAndDifferByProduct() throws {
            let first = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let again = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0001").url))
            let other = try #require(SampleThumbnailImages.photo(for: Self.request("MU-0003").url))
            #expect(first == again && first != other)
            #expect(SampleThumbnailImages.photo(for: URL(string: "https://example.net/a.jpg")!) == nil)
            #expect(SampleThumbnailImages.photo(for: URL(string: "https://notexample.com/a.jpg")!) == nil)
        }

        /// The cache keeps thumbnails in memory alone (decision 1013).
        @Test func theCacheWritesNothingToDisk() throws {
            let text = try String(
                contentsOf: repoRoot.appending(path: "Sources/AtelierStudioUI/SuggestionThumbnailCache.swift"),
                encoding: .utf8)
            let words = ["write(" + "to", "download" + "(", "File" + "Manager", "URL" + "Cache", "Data" + "Directory"]
            #expect(words.filter { text.contains($0) } == [])
        }
    }
#endif
