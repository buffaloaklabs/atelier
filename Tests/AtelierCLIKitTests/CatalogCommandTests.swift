import ArgumentParser
import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier catalog`, over a temporary data directory.
struct CatalogCommandTests {
    private func environment(data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
    }

    @Test func listPrintsEntries() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = data.appending(path: "model.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: model)
        let catalog = LocalProductCatalog(url: data.appending(path: "catalog"))
        let entry = try catalog.add(
            CatalogEntryDraft(
                identifiers: [ProductIdentifier.canonicalURL("https://shop.example.com/p/made-up-ottoman")!],
                name: "Made-Up Ottoman", maker: "Northwind Home",
                dimensions: ItemSize(width: 0.6, depth: 0.6, height: 0.45),
                price: PriceSighting(
                    price: Money(amount: 120, currency: "USD"), seenAt: Date(timeIntervalSince1970: 1_796_000_000),
                    pageURL: "https://shop.example.com/p/made-up-ottoman"),
                productURL: "https://shop.example.com/p/made-up-ottoman",
                provenance: .pageModel(url: "https://models.example.com/ottoman.usdz")),
            workingModel: model, fullModel: nil, photos: [])
        let captured = CapturedConsole()
        try CommandEnvironment.$current.withValue(environment(data: data)) {
            try CatalogCommand.List.parse([]).execute(console: captured.console)
        }
        #expect(captured.outputText.contains(entry.id))
        #expect(captured.outputText.contains("Northwind Home  Made-Up Ottoman  page"))
        #expect(captured.outputText.contains("$120.00"))
        let shown = CapturedConsole()
        try CommandEnvironment.$current.withValue(environment(data: data)) {
            try CatalogCommand.Show.parse([entry.id]).execute(console: shown.console)
        }
        #expect(shown.outputText.contains("\"name\" : \"Made-Up Ottoman\""))
    }

    @Test func emptyCatalogSaysSo() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        try CommandEnvironment.$current.withValue(environment(data: data)) {
            try CatalogCommand.List.parse([]).execute(console: captured.console)
        }
        #expect(captured.outputText == "The catalog is empty.\n")
    }

    @Test func settingsWritesTheCap() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await CatalogCommand.Settings.parse([
                "--monthly-cap", "12.50",
            ]).execute(console: captured.console)
        }
        let settings = try GenerationSettings.read(dataDirectory: data)
        #expect(settings.monthlyCapUSD == Decimal(string: "12.5"))
        #expect(captured.outputText.contains("Monthly cap: $12.50"))
        #expect(captured.outputText.contains("Spent this month: $0.00"))
        #expect(!captured.outputText.contains("op://"))
    }

    /// No key is taken on the command line: the keys are entered in Drawing Room's Settings (decision 447).
    @Test func settingsTakesNoKey() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        await #expect(throws: (any Error).self) {
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await CatalogCommand.Settings.parse(["--tripo-key", "tsk_made-up"])
                    .execute(console: CapturedConsole().console)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: GenerationSettings.url(dataDirectory: data).path))
    }
}

/// `atelier catalog datasets`, over made-up metadata in a temporary data directory (decision 452).
struct CatalogDatasetsCommandTests {
    private func environment(data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
    }

    #if os(macOS)
        @Test func indexesMadeUpListingsAndReportsLookups() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let folder = data.appending(path: "datasets/abo/unpacked/listings/metadata")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let plain = folder.appending(path: "listings_0.json")
            let line =
                #"{"item_id": "B0MADEUP01", "brand": [{"language_tag": "en_US", "value": "Northwind Home"}], "#
                + #""item_name": [{"language_tag": "en_US", "value": "Northwind Home Made-Up Ottoman"}]}"#
            try Data((line + "\n").utf8).write(to: plain)
            let gzip = Process()
            gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gzip.arguments = ["--force", plain.path]
            // USD may be starting in another test, and its start writes the environment a launch reads (decision 651).
            USDEnvironment.prepare()
            try gzip.run()
            gzip.waitUntilExit()
            let indexed = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await CatalogCommand.Datasets.Index.parse([]).execute(console: indexed.console)
            }
            #expect(indexed.outputText.contains("1 files, 1 listings, 1 products indexed"))
            #expect(indexed.outputText.contains("0 with a model"))
            await LocalDatasetLookup(dataDirectory: data).lookUp(
                ProductListing(
                    name: "Made-Up Ottoman", maker: "Northwind Home", productURL: "https://shop.example.com/p/o"),
                at: Date(timeIntervalSince1970: 1_796_000_000))
            let reported = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await CatalogCommand.Datasets.Report.parse([]).execute(console: reported.console)
            }
            #expect(reported.outputText.contains("abo: 1 of 1 imports matched (100.0%)"))
            #expect(reported.outputText.contains("0 matched a record with a model (0.0%)"))
        }

        @Test func indexWithNoMetadataExitsTwo() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(environment(data: data)) {
                    try await CatalogCommand.Datasets.Index.parse([]).execute(console: captured.console)
                }
            }
            #expect(captured.errorText.contains("No listings_*.json.gz files"))
        }
    #endif
}
