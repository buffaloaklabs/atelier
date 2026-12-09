import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier listing`, with every service a stand-in: no real page, download, key or generation.
struct ListingCommandTests {
    static func page(_ name: String) throws -> ProductPage {
        let url = fixturesRoot.appending(path: "listings/pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    @Test func readsASavedPage() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = fixturesRoot.appending(path: "listings/jsonld-product-3dmodel.html")
        let loader = StandInPageLoader(result: .success(try Self.page("jsonld-product-3dmodel")))
        let captured = CapturedConsole()
        try await ListingCommand.$pageLoader.withValue(loader) {
            try await ListingCommand.Read.parse([html.path, "--output", folder.path])
                .execute(console: captured.console)
        }
        let data = try Data(contentsOf: folder.appending(path: "listing.json"))
        let listing = try JSONDecoder().decode(ProductListing.self, from: data)
        #expect(listing.name == "Made-Up Lounge Chair")
        #expect(listing.identifiers.map(\.key).contains("mpn:harborpine:HP1234A"))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "page.json").path))
        #expect(captured.outputText.contains("Price: $80.00 (80.00 USD)"))
    }

    @Test func aPageThatDoesNotLoadExitsOne() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = fixturesRoot.appending(path: "listings/blocked.html")
        let loader = StandInPageLoader(result: .failure(.blocked(status: 403)))
        let captured = CapturedConsole()
        await #expect(throws: ExitCode(1)) {
            try await ListingCommand.$pageLoader.withValue(loader) {
                try await ListingCommand.Read.parse([html.path, "--output", folder.path])
                    .execute(console: captured.console)
            }
        }
        #expect(captured.errorText.contains("HTTP 403"))
    }
}
