#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// Expiry, purge and catalog sources through `atelier suggestions` (decisions 911 to 913), over made-up data in
    /// a temporary `ATELIER_DATA_DIR`, a scripted model and a stand-in transport; a fixed clock.
    struct SuggestionsExpiryTests {
        /// The clock every test binds.
        static let now = Date(timeIntervalSince1970: 1_797_120_000)
        static let day: TimeInterval = 86_400

        static func run(
            _ arguments: [String], data: URL, model: ScriptedLanguageModel? = nil
        ) async throws -> CapturedConsole {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model else { throw ArgumentParser.ValidationError("No model may be made here: \(name)") }
                    let billing: Billing = name == "on-device" ? .onDevice : .privateCloudCompute
                    return ModelDescriptor(name: name, billing: billing, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            try await SuggestionsCommand.$now.withValue(now) {
                try await SuggestionsCommand.$photoPause.withValue(.zero) {
                    try await SuggestionsCommand.$transport.withValue(StandInTransport()) {
                        try await CommandEnvironment.$current.withValue(environment) {
                            try await SuggestionsCommand.execute(arguments, console: captured.console)
                        }
                    }
                }
            }
            return captured
        }

        /// The made-up feed's products, the sofa MU-0001 with its entry expired a day ago.
        /// `daysAgo` is how long ago the sofa expired; the purge keeps it for a week of grace (decision 957).
        static func dataDirectoryWithAnExpiredSofa(daysAgo: Double = 1) throws -> URL {
            let data = try SuggestionsForCommandTests.dataDirectory()
            let store = SuggestionStore(dataDirectory: data)
            var products = try store.products()
            let id = SuggestionNormalizer.productID(source: "made-up", itemID: "MU-0001")
            let index = try #require(products.firstIndex { $0.id == id })
            products[index].sources[0].fetchedAt = now.addingTimeInterval(-(daysAgo + 7) * day)
            products[index].sources[0].expiresAt = now.addingTimeInterval(-daysAgo * day)
            try store.write(products: products)
            return data
        }

        static func header(
            source: String, complete: Bool = true, refreshDays: Int = 7, attribution: String? = nil,
            fetchedAt: String? = nil
        ) -> String {
            let fetched = fetchedAt.map { #""fetchedAt":"\#($0)","# } ?? ""
            let credit = attribution.map { #","attribution":"\#($0)""# } ?? ""
            return
                #"{"type":"header","formatVersion":1,"source":"\#(source)","termsVersion":"2026-12-01",\#(fetched)"complete":\#(complete),"terms":{"mayStoreProducts":true,"mayKeepPhotos":false,"mayKeepModels":false,"mayShowInApp":true,"refreshDays":\#(refreshDays),"automatedAccess":"feed"\#(credit)}}"#
        }

        static func sofa(_ id: String) -> String {
            #"{"type":"product","source":"example-furniture","itemID":"\#(id)","name":"Example Sofa \#(id)","pageURL":"https://shop.example.com/p/\#(id)","category":"Furniture > Living Room > Sofas","dimensions":{"width":"84 in","depth":"37 in","height":"34 in"},"photos":[{"url":"https://img.example.com/\#(id).jpg"}]}"#
        }

        static func writeCatalog(_ lines: [String], named name: String, source: String, data: URL) throws {
            let folder = data.appending(path: "suggestions/sources/\(source)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appending(path: name))
        }

        @Test func forHidesExpiredProductsUnlessAsked() async throws {
            let data = try Self.dataDirectoryWithAnExpiredSofa()
            defer { try? FileManager.default.removeItem(at: data) }
            let shown = try await Self.run(["for", "living-rect", "good", "sofa-1"], data: data)
            #expect(shown.outputText.contains("Track-Arm Sofa") || shown.outputText.contains("Suggestions for"))
            #expect(!shown.outputText.contains("Low Linen Sofa"), "\(shown.outputText)")
            #expect(!shown.outputText.contains("(expired)"), "\(shown.outputText)")

            let fresh = try Self.dataDirectoryWithAnExpiredSofa()
            defer { try? FileManager.default.removeItem(at: fresh) }
            let asked = try await Self.run(
                ["for", "living-rect", "good", "sofa-1", "--include-expired"], data: fresh)
            #expect(asked.outputText.contains("Low Linen Sofa"), "\(asked.outputText)")
            #expect(asked.outputText.contains("(expired)"), "\(asked.outputText)")
            #expect(!asked.outputText.contains("Dropped"), "\(asked.outputText)")
        }

        @Test func anExpiredProductInsideItsGraceSurvivesTheStartPurge() async throws {
            let data = try Self.dataDirectoryWithAnExpiredSofa(daysAgo: 6)
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            let before = try store.products().count
            let captured = try await Self.run(["status"], data: data)
            #expect(!captured.outputText.contains("Dropped"), "\(captured.outputText)")
            #expect(try store.products().count == before)
        }

        @Test func startPurgesExpiredProducts() async throws {
            let data = try Self.dataDirectoryWithAnExpiredSofa(daysAgo: 8)
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            let before = try store.products().count
            let captured = try await Self.run(["status"], data: data)
            #expect(captured.outputText.contains("Dropped 1 expired products"), "\(captured.outputText)")
            #expect(try store.products().count == before - 1)
            let again = try await Self.run(["status"], data: data)
            #expect(!again.outputText.contains("Dropped"), "\(again.outputText)")
        }

        @Test func statusNamesEachSourcesTermsAndProblems() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            try Self.writeCatalog(
                [Self.header(source: "example-furniture", attribution: "Products from Example Furniture")],
                named: "2026-12-01.catalog.jsonl", source: "example-furniture", data: data)
            try Self.writeCatalog(
                [Self.header(source: "example-b")], named: "2026-12-01.catalog.jsonl", source: "example-a", data: data)
            let text = try await Self.run(["status"], data: data).outputText
            #expect(text.contains("Source example-furniture: "), "\(text)")
            #expect(text.contains("attribution required"), "\(text)")
            #expect(text.contains("refreshed within 7 days"), "\(text)")
            #expect(text.contains("terms version 2026-12-01"), "\(text)")
            #expect(text.contains("not indexed yet"), "\(text)")
            #expect(text.contains("Source problem: example-a/"), "\(text)")
            #expect(text.contains("example-b"), "\(text)")
        }

        @Test func indexReadsACatalogSourceAndStampsIt() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            try Self.writeCatalog(
                [Self.header(source: "example-furniture"), Self.sofa("EX-1"), Self.sofa("EX-2")],
                named: "2026-12-01.catalog.jsonl", source: "example-furniture", data: data)
            let model = SuggestionsIndexCommandTests.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let captured = try await Self.run(
                ["index", "example-furniture", "--no-kind-model"], data: data, model: model)
            #expect(captured.outputText.contains("Status: finished"), "\(captured.outputText)")
            let store = SuggestionStore(dataDirectory: data)
            let products = try store.products()
            #expect(products.count == 2)
            for product in products {
                let entry = try #require(product.sources.first)
                #expect(entry.fetchedAt == Self.now)
                #expect(entry.expiresAt == Self.now.addingTimeInterval(7 * Self.day))
                #expect(entry.termsVersion == "2026-12-01")
            }
            // A newer, incomplete file drops nothing from the earlier pass.
            try Self.writeCatalog(
                [Self.header(source: "example-furniture", complete: false), Self.sofa("EX-1")],
                named: "2026-12-02.catalog.jsonl", source: "example-furniture", data: data)
            _ = try await Self.run(["index", "example-furniture", "--no-kind-model"], data: data, model: model)
            #expect(try store.products().count == 2)
            // A complete one that lists one drops the other.
            try Self.writeCatalog(
                [Self.header(source: "example-furniture"), Self.sofa("EX-1")],
                named: "2026-12-03.catalog.jsonl", source: "example-furniture", data: data)
            _ = try await Self.run(["index", "example-furniture", "--no-kind-model"], data: data, model: model)
            #expect(try store.products().count == 1)
        }

        @Test func indexStampsWithTheFilesFetchedAt() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            // The file was fetched three days before the pass (the pass's clock is `now`).
            let fetched = ISO8601DateFormatter().string(from: Self.now.addingTimeInterval(-3 * Self.day))
            try Self.writeCatalog(
                [Self.header(source: "example-furniture", fetchedAt: fetched), Self.sofa("EX-1")],
                named: "20261201-000000.catalog.jsonl", source: "example-furniture", data: data)
            let model = SuggestionsIndexCommandTests.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(["index", "example-furniture", "--no-kind-model"], data: data, model: model)
            let entry = try #require(try SuggestionStore(dataDirectory: data).products().first?.sources.first)
            #expect(entry.fetchedAt == Self.now.addingTimeInterval(-3 * Self.day))
            #expect(entry.expiresAt == Self.now.addingTimeInterval(4 * Self.day))
        }
    }
#endif
