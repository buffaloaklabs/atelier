#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// `atelier suggestions for` over the made-up feed normalized straight into the store, with no judgment and no
    /// model (decisions 870 and 871); `ATELIER_DATA_DIR` is a temporary folder.
    struct SuggestionsForCommandTests {
        /// A data directory holding the made-up feed's products, unjudged.
        static func dataDirectory() throws -> URL {
            let data = try temporaryDirectory()
            let feed = try Data(contentsOf: SuggestionsIndexCommandTests.feed)
            let records = MadeUpFeedReader.read(feed).records
            let products = SuggestionNormalizer.normalize(
                records, source: "made-up", into: [], seenAt: Date(timeIntervalSince1970: 1_797_120_000))
            try SuggestionStore(dataDirectory: data).write(products: products)
            return data
        }

        static func run(_ arguments: [String], data: URL) async throws -> CapturedConsole {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment) {
                try await SuggestionsCommand.execute(arguments, console: captured.console)
            }
            return captured
        }

        @Test func listsSofasNearTheItemsSizeWithTheirFit() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            let text = captured.outputText
            #expect(text.contains("Suggestions for sofa-1"), "\(text)")
            #expect(text.contains("1. "), "\(text)")
            #expect(text.contains("Low Linen Sofa"), "\(text)")
            #expect(!text.contains("Grand Lounge Sofa"), "the held-out sofa: \(text)")
            #expect(text.contains("Fits") || text.contains("fits"), "\(text)")
            #expect(text.contains("Hidden:"), "\(text)")
        }

        @Test func anAffiliateLinkIsPrintedBesideThePageLinkWhenAProductHasOne() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            var products = try store.products()
            let index = try #require(products.firstIndex { $0.name.contains("Low Linen Sofa") })
            products[index].affiliateURL = "https://track.example.com/click/low-linen"
            try store.write(products: products)
            let text = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data).outputText
            #expect(text.contains("Affiliate link: https://track.example.com/click/low-linen"), "\(text)")
            #expect(text.components(separatedBy: "Affiliate link:").count == 2, "only the one that has one: \(text)")
        }

        /// The daybed has no size in the feed and the grand lounge sofa's is held out: counted, and listed apart when
        /// asked (decision 980).
        @Test func sizeUnknownIsCountedAndListedApartWhenAsked() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let plain = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data).outputText
            #expect(plain.contains("2 size unknown"), "\(plain)")
            #expect(!plain.contains("Size unknown (2)"), "\(plain)")
            let asked = try await Self.run(
                ["for", "living-rect", "good", "sofa-1", "--include-size-unknown"], data: data
            ).outputText
            let block = try #require(asked.components(separatedBy: "Size unknown (2):").last, "\(asked)")
            #expect(asked.contains("Size unknown (2):"), "\(asked)")
            #expect(block.contains("Marrow & Co Daybed Sofa") && block.contains("Grand Lounge Sofa"), "\(asked)")
            #expect(!asked.contains("2 size unknown"), "\(asked)")
        }

        /// With only unsized sofas, the flag lists them, says so once and exits 0; without it the list is empty and
        /// exits 1 (decision 989).
        @Test func onlyUnsizedProductsAreAListWithTheFlag() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            try store.write(products: try store.products().filter { $0.kind != .sofa || $0.size?.isMatchable != true })
            let asked = try await Self.run(
                ["for", "living-rect", "good", "sofa-1", "--include-size-unknown"], data: data
            ).outputText
            #expect(asked.contains("No sofa of a known size."), "\(asked)")
            #expect(asked.contains("Size unknown (2):"), "\(asked)")
            #expect(!asked.contains("size unknown."), "counted once: \(asked)")
            await #expect(throws: ExitCode(1)) {
                _ = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            }
        }

        /// An unreadable page-size file is ignored with one warning, never a failed list (decision 989).
        @Test func anUnreadablePageSizeFileIsIgnoredWithAWarning() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            try Data("not json".utf8).write(to: store.pageSizesFile)
            let captured = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            #expect(captured.outputText.contains("1. "), "\(captured.outputText)")
            let warnings = captured.errorText.components(separatedBy: "Sizes read from pages are ignored").count - 1
            #expect(warnings == 1, "\(captured.errorText)")
        }

        /// A size read from the daybed's page makes it a sized suggestion, printed with where it came from (decision 984).
        @Test func aSizeReadFromThePageIsUsed() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            let daybed = try #require(try store.products().first { $0.name.contains("Daybed Sofa") })
            let ref = try #require(daybed.sources.first)
            try store.recordPageSize(
                PageSizeRecord(
                    source: ref.source, itemID: ref.itemID, productID: daybed.id, width: 2.2, depth: 0.95,
                    height: 0.8, pageURL: daybed.pageURL, readAt: Date(timeIntervalSince1970: 1_797_120_000)))
            let text = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data).outputText
            #expect(text.contains("Marrow & Co Daybed Sofa"), "\(text)")
            #expect(text.contains("Size read from its page"), "\(text)")
            #expect(text.contains("1 size unknown"), "only the held-out sofa is left: \(text)")
        }

        @Test func aBudgetHidesDearerAndUnpricedSofas() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = try await Self.run(
                ["for", "living-rect", "good", "sofa-1", "--max-price", "2000"], data: data)
            let text = captured.outputText
            #expect(text.contains("up to $2,000.00"), "\(text)")
            #expect(text.contains("Low Linen Sofa"), "\(text)")
            #expect(!text.contains("Track-Arm Sofa"), "\(text)")
            #expect(text.contains("over budget"), "\(text)")
        }

        @Test func aDismissedProductIsHidden() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let id = SuggestionNormalizer.productID(source: "made-up", itemID: "MU-0001")
            try SuggestionStore(dataDirectory: data).dismiss(productID: id, profileID: nil)
            let captured = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            #expect(!captured.outputText.contains("Low Linen Sofa"), "\(captured.outputText)")
            #expect(captured.outputText.contains("1 dismissed"), "\(captured.outputText)")
        }

        @Test func anUnknownItemExitsTwo() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) {
                _ = try await Self.run(["for", "living-rect", "good", "piano-1"], data: data)
            }
        }

        @Test func noIndexExitsTwo() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) {
                _ = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            }
        }

        @Test func anEmptyListExitsOneAndSaysWhy() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = CapturedConsole()
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
            await #expect(throws: ExitCode(1)) {
                try await CommandEnvironment.$current.withValue(environment) {
                    try await SuggestionsCommand.execute(
                        ["for", "living-rect", "good", "sofa-1", "--max-price", "1"], console: captured.console)
                }
            }
            #expect(captured.outputText.contains("No sofa suggestions: of 10 in the index"), "\(captured.outputText)")
        }
    }
#endif
