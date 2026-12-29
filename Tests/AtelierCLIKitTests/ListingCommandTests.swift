import ArgumentParser
import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier listing`, with every service a stand-in: no real page, download, key or generation.
struct ListingCommandTests {
    static func page(_ name: String) throws -> ProductPage {
        let url = fixturesRoot.appending(path: "listings/pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    /// A saved page goes to the loader that blocks every request, and an address to the web's (decision 2075).
    @Test func aSavedPageIsNotReadAsAnAddress() async throws {
        let loader = ListingCommand.PagesAndFiles(
            web: StandInPageLoader(result: .failure(.blocked(site: "shop.example.com", status: 403))),
            file: StandInPageLoader(result: .success(try Self.page("jsonld-product-3dmodel"))))
        _ = try await loader.load(URL(fileURLWithPath: "/made-up/page.html")) { _ in }
        await #expect(throws: PageLoadError.blocked(site: "shop.example.com", status: 403)) {
            try await loader.load(#require(URL(string: "https://shop.example.com/p"))) { _ in }
        }
    }

    @Test func readsASavedPage() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = fixturesRoot.appending(path: "listings/jsonld-product-3dmodel.html")
        let loader = StandInPageLoader(result: .success(try Self.page("jsonld-product-3dmodel")))
        let captured = CapturedConsole()
        let datasets = RecordingDatasetLookup()
        try await ListingCommand.$pageLoader.withValue(loader) {
            try await ListingCommand.$datasets.withValue(datasets) {
                try await ListingCommand.Read.parse([html.path, "--output", folder.path])
                    .execute(console: captured.console)
            }
        }
        #expect(datasets.names == ["Made-Up Lounge Chair"])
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
        let loader = StandInPageLoader(result: .failure(.blocked(site: "shop.example.com", status: 403)))
        let captured = CapturedConsole()
        await #expect(throws: ExitCode(1)) {
            try await ListingCommand.$pageLoader.withValue(loader) {
                try await ListingCommand.$datasets.withValue(RecordingDatasetLookup()) {
                    try await ListingCommand.Read.parse([html.path, "--output", folder.path])
                        .execute(console: captured.console)
                }
            }
        }
        #expect(captured.errorText.contains("HTTP 403"))
    }

    #if os(macOS)
        @Test func modelFromFiles() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let small = folder.appending(path: "lod1.glb")
            let large = folder.appending(path: "lod2.glb")
            // 12 × 2² = 48 and 12 × 75² = 67,500 triangles.
            try SyntheticGLB.write([SyntheticPieceModel.chair[0]], subdivisions: 2, to: small)
            try SyntheticGLB.write([SyntheticPieceModel.chair[0]], subdivisions: 75, to: large)
            let output = folder.appending(path: "out")
            let captured = CapturedConsole()
            try await ListingCommand.$transport.withValue(StandInTransport()) {
                try await ListingCommand.Model.parse([small.path, large.path, "--output", output.path])
                    .execute(console: captured.console)
            }
            #expect(captured.outputText.contains("Working model: 48 triangles"))
            #expect(captured.outputText.contains("Full model: 67,500 triangles"))
            #expect(FileManager.default.fileExists(atPath: output.appending(path: "working.usdz").path))
            #expect(FileManager.default.fileExists(atPath: output.appending(path: "full.usdz").path))
        }

        @Test func modelWithNothingUsableExitsOne() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let text = folder.appending(path: "chair.usdz")
            try Data("made-up text".utf8).write(to: text)
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await ListingCommand.$transport.withValue(StandInTransport()) {
                    try await ListingCommand.Model.parse([text.path, "--output", folder.appending(path: "out").path])
                        .execute(console: captured.console)
                }
            }
            #expect(captured.errorText.contains("chair.usdz"))
        }
    #endif

    #if os(macOS)
        /// A data directory, a made-up photo and a made-up GLB for the generate tests.
        private struct GenerateSetup {
            let folder: URL
            let photo: URL
            let model: URL
            let environment: CommandEnvironment

            init() throws {
                folder = try temporaryDirectory()
                photo = folder.appending(path: "photo.png")
                try SyntheticGLB.png(red: 250, green: 250, blue: 250).write(to: photo)
                model = folder.appending(path: "made-up.glb")
                try SyntheticGLB.write(SyntheticPieceModel.chair, frontAlongX: true, to: model)
                environment = CommandEnvironment(
                    variables: ["ATELIER_DATA_DIR": folder.appending(path: "data").path], knownModels: [],
                    resolveModel: { name in throw ArgumentParser.ValidationError("No model here: \(name)") })
            }
        }

        @Test func refusesWithoutConsent() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let generator = StandInGenerator(.done(model: setup.model))
            let spending = StandInSpending()
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await ListingCommand.$generator.withValue(generator) {
                        try await ListingCommand.$spending.withValue(spending) {
                            try await ListingCommand.$confirm.withValue({ _ in nil }) {
                                try await ListingCommand.Generate.parse([
                                    setup.photo.path, "--output", setup.folder.appending(path: "out").path,
                                ]).execute(console: captured.console)
                            }
                        }
                    }
                }
            }
            #expect(generator.callCount == 0)
            #expect(spending.reservations == 0)
            #expect(captured.errorText.contains("--yes"))
        }

        /// With no key saved, a generation is refused before the price is asked about (decision 447).
        @Test func refusesWithoutAKey() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let generator = StandInGenerator(.done(model: setup.model))
            let spending = StandInSpending()
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await ListingCommand.$secrets.withValue(InMemorySecretStore()) {
                        try await ListingCommand.$generator.withValue(generator) {
                            try await ListingCommand.$spending.withValue(spending) {
                                try await ListingCommand.Generate.parse([
                                    setup.photo.path, "--output", setup.folder.appending(path: "out").path, "--yes",
                                ]).execute(console: captured.console)
                            }
                        }
                    }
                }
            }
            #expect(spending.reservations == 0 && generator.submitCount == 0)
            #expect(captured.errorText.contains("No Tripo API key is saved. Enter one in Drawing Room's Settings."))
            #expect(!captured.outputText.contains("costs"))
        }

        @Test func capRefusesBeforeUpload() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let generator = StandInGenerator(.done(model: setup.model))
            let spending = StandInSpending(capUSD: 10, spentUSD: Decimal(string: "9.80")!)
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(3)) {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await ListingCommand.$generator.withValue(generator) {
                        try await ListingCommand.$spending.withValue(spending) {
                            try await ListingCommand.Generate.parse([
                                setup.photo.path, "--output", setup.folder.appending(path: "out").path, "--yes",
                            ]).execute(console: captured.console)
                        }
                    }
                }
            }
            #expect(generator.callCount == 0)
            #expect(captured.errorText.contains("$9.80 of the $10.00 cap"))
        }

        @Test func generatesWithYes() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let generator = StandInGenerator(.done(model: setup.model))
            let spending = StandInSpending()
            let output = setup.folder.appending(path: "out")
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(setup.environment) {
                try await ListingCommand.$generator.withValue(generator) {
                    try await ListingCommand.$spending.withValue(spending) {
                        try await ListingCommand.Generate.parse([setup.photo.path, "--output", output.path, "--yes"])
                            .execute(console: captured.console)
                    }
                }
            }
            #expect(generator.submitCount == 1 && generator.waitCount == 1)
            #expect(spending.settled.map(\.words) == ["$0.30"])
            for name in ["tripo.glb", "working.usdz"] {
                #expect(FileManager.default.fileExists(atPath: output.appending(path: name).path), "\(name)")
            }
            let catalog = LocalProductCatalog(url: setup.folder.appending(path: "data/catalog"))
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
            #expect(captured.outputText.contains("This generation costs $0.30"))
        }

        @Test func aFailedGenerationIsReleased() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let generator = StandInGenerator(.failing)
            let spending = StandInSpending()
            await #expect(throws: ExitCode(1)) {
                try await CommandEnvironment.$current.withValue(setup.environment) {
                    try await ListingCommand.$generator.withValue(generator) {
                        try await ListingCommand.$spending.withValue(spending) {
                            try await ListingCommand.Generate.parse([
                                setup.photo.path, "--output", setup.folder.appending(path: "out").path, "--yes",
                            ]).execute(console: CapturedConsole().console)
                        }
                    }
                }
            }
            #expect(spending.released == 1 && spending.settled.isEmpty)
            let catalog = LocalProductCatalog(url: setup.folder.appending(path: "data/catalog"))
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
        }

        /// A page whose generation is pending is not paid for again: the command names the `--resume` that finishes it,
        /// or says the answer was lost (decision 1902).
        @Test(arguments: [StandInGenerator.Mode.timingOut, .losingAnswer])
        func aPendingGenerationIsNotPaidForAgain(first: StandInGenerator.Mode) async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let arguments = [setup.photo.path, "--product-url", "https://shop.example.com/p/made-up-chair"]
            let spending = StandInSpending()
            await #expect(throws: ExitCode(1)) {
                try await generate(arguments, setup: setup, generator: StandInGenerator(first), spending: spending)
            }
            let catalog = LocalProductCatalog(url: setup.folder.appending(path: "data/catalog"))
            let pending = try #require(catalog.pendingGenerations(now: Date()).first)
            let again = StandInGenerator(.done(model: setup.model))
            let console = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await generate(arguments, setup: setup, generator: again, spending: spending, console: console)
            }
            #expect(again.submitCount == 0)
            #expect(spending.reservations == 1)
            #expect(!console.outputText.contains("costs"))
            #expect(
                console.errorText.contains(
                    pending.isConfirmed ? "--resume \(pending.taskID)" : "counted as charged"))
        }

        private func generate(
            _ arguments: [String], setup: GenerateSetup, generator: StandInGenerator, spending: StandInSpending,
            console: CapturedConsole = CapturedConsole()
        ) async throws {
            try await CommandEnvironment.$current.withValue(setup.environment) {
                try await ListingCommand.$generator.withValue(generator) {
                    try await ListingCommand.$spending.withValue(spending) {
                        try await ListingCommand.Generate.parse(
                            arguments + ["--output", setup.folder.appending(path: "out").path, "--yes"]
                        ).execute(console: console.console)
                    }
                }
            }
        }

        /// A lost answer to the create request keeps the reservation and an unconfirmed record (decision 453).
        @Test func aLostAnswerIsKeptAsCharged() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let spending = StandInSpending()
            await #expect(throws: ExitCode(1)) {
                try await generate(
                    [setup.photo.path, "--product-url", "https://shop.example.com/p/made-up-chair"], setup: setup,
                    generator: StandInGenerator(.losingAnswer), spending: spending)
            }
            #expect(spending.released == 0 && spending.settled.isEmpty)
            let catalog = LocalProductCatalog(url: setup.folder.appending(path: "data/catalog"))
            let pending = try #require(catalog.pendingGenerations(now: Date()).first)
            #expect(!pending.isConfirmed)
            #expect(pending.identifiers == ["url:https://shop.example.com/p/made-up-chair"])
        }

        /// A timed-out generation stays pending and `--resume` finishes it without paying again (decision 453).
        @Test func aTimedOutGenerationIsResumed() async throws {
            let setup = try GenerateSetup()
            defer { try? FileManager.default.removeItem(at: setup.folder) }
            let spending = StandInSpending()
            let console = CapturedConsole()
            await #expect(throws: ExitCode(1)) {
                try await generate(
                    [setup.photo.path], setup: setup, generator: StandInGenerator(.timingOut), spending: spending,
                    console: console)
            }
            #expect(spending.released == 0 && spending.settled.isEmpty)
            let catalog = LocalProductCatalog(url: setup.folder.appending(path: "data/catalog"))
            let pending = try #require(catalog.pendingGenerations(now: Date()).first)
            #expect(console.errorText.contains("--resume \(pending.taskID)"))
            let generator = StandInGenerator(.done(model: setup.model))
            try await generate(["--resume", pending.taskID], setup: setup, generator: generator, spending: spending)
            #expect(generator.submitCount == 0 && generator.waitCount == 1)
            #expect(spending.settled.map(\.words) == ["$0.30"])
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
        }
    #endif
}
