import ArgumentParser
import AtelierCore
import AtelierStudio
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
}
