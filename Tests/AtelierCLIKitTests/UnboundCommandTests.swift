import ArgumentParser
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierCLIKit

/// Commands run with no service bound, as a test that forgot its stand-in runs them: each refuses and says so (decision
/// 2050). A temporary data directory is bound where a command would write to one.
struct UnboundCommandTests {
    private static func environment(data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { name in throw ArgumentParser.ValidationError("No model here: \(name)") })
    }

    @Test func nothingIsBoundByDefault() {
        #expect(ListingCommand.pageLoader == nil && ListingCommand.transport == nil)
        #expect(ListingCommand.generator == nil && ListingCommand.editor == nil && ListingCommand.secrets == nil)
        #expect(ListingCommand.subjectFinder == nil)
        #expect(SuggestionsCommand.transport == nil && PiecesCommand.processor == nil)
    }

    @Test func theUnboundEnvironmentHasNoModelAndNoDataDirectory() throws {
        let environment = CommandEnvironment.current
        #expect(environment.knownModels.isEmpty)
        #expect(throws: ArgumentParser.ValidationError.self) { try environment.resolveModel("pcc") }
        let data = try #require(environment.variables["ATELIER_DATA_DIR"])
        #expect(!FileManager.default.fileExists(atPath: data))
        #expect(throws: (any Error).self) {
            try FileManager.default.createDirectory(atPath: data, withIntermediateDirectories: true)
        }
    }

    #if os(macOS)
        @Test func generateWithNothingBoundRefuses() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let photo = folder.appending(path: "photo.png")
            try SyntheticGLB.png(red: 250, green: 250, blue: 250).write(to: photo)
            let data = folder.appending(path: "data")
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(Self.environment(data: data)) {
                    try await ListingCommand.Generate.parse([
                        photo.path, "--output", folder.appending(path: "out").path, "--yes",
                    ]).execute(console: captured.console)
                }
            }
            #expect(captured.errorText.contains("No model generator is available") && captured.outputText.isEmpty)
            // Nothing was reserved or recorded as pending.
            #expect(!FileManager.default.fileExists(atPath: data.path))
        }

        @Test func editPhotoWithNothingBoundRefuses() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let photo = folder.appending(path: "photo.png")
            try SyntheticGLB.png(red: 250, green: 250, blue: 250).write(to: photo)
            let data = folder.appending(path: "data")
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(Self.environment(data: data)) {
                    try await ListingCommand.EditPhoto.parse([
                        photo.path, "--instruction", "Remove the books.", "--output",
                        folder.appending(path: "out").path, "--yes",
                    ]).execute(console: captured.console)
                }
            }
            #expect(captured.errorText.contains("No photo editor is available") && captured.outputText.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: data.path))
        }
    #endif

    @Test func readModelAndIsolateWithNothingBoundRefuse() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "out").path
        let html = fixturesRoot.appending(path: "listings/jsonld-product-3dmodel.html").path
        let photo = folder.appending(path: "photo.jpg")
        try Data("made-up photo".utf8).write(to: photo)
        try await CommandEnvironment.$current.withValue(Self.environment(data: folder.appending(path: "data"))) {
            let console = CapturedConsole().console
            await #expect(throws: ArgumentParser.ValidationError.self) {
                try await ListingCommand.Read.parse([html, "--output", output]).execute(console: console)
            }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                try await ListingCommand.Isolate.parse([photo.path, "--output", output + ".png"])
                    .execute(console: console)
            }
            #if os(macOS)
                await #expect(throws: ArgumentParser.ValidationError.self) {
                    try await ListingCommand.Model.parse([
                        "https://models.example.com/made-up.glb", "--output", output,
                    ]).execute(console: console)
                }
            #endif
        }
    }
}
