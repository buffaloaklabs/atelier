#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// `atelier suggestions plan` over the made-up feed normalized straight into the store, with no judgment and no
    /// model (decision 1230); `ATELIER_DATA_DIR` is a temporary folder.
    struct SuggestionsPlanCommandTests {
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

        @Test func printsAProposalForTheSofaAndTheTotal() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let text = try await Self.run(["plan", "living-rect", "good"], data: data).outputText
            let sofaLine = try #require(text.split(separator: "\n").first { $0.hasPrefix("sofa-1") }, "\(text)")
            #expect(sofaLine.contains("Sofa"), "\(text)")
            #expect(!sofaLine.contains("Grand Lounge Sofa"), "the held-out sofa: \(text)")
            #expect(text.contains("Products: "), "\(text)")
        }

        @Test func theArmchairsArePrintedAsOneGroup() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let text = try await Self.run(["plan", "living-rect", "good"], data: data).outputText
            #expect(text.contains("armchair-1, reading-chair-1"), "\(text)")
            #expect(!text.contains("\nreading-chair-1"), "not a row of its own: \(text)")
        }

        @Test func theItemsNoCatalogSellsAreNamed() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let text = try await Self.run(["plan", "living-rect", "good"], data: data).outputText
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("Not covered") }, "\(text)")
            #expect(line.contains("tv-1"), "\(text)")
        }

        @Test func outputWritesMarkdownAndCSV() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let markdown = data.appending(path: "lists/living.md")
            let captured = try await Self.run(
                ["plan", "living-rect", "good", "--output", markdown.path], data: data)
            let written = try String(contentsOf: markdown, encoding: .utf8)
            let csv = try String(contentsOf: data.appending(path: "lists/living.csv"), encoding: .utf8)
            #expect(written.contains("**Total: "), "\(written)")
            #expect(written.contains("sofa-1"), "\(written)")
            #expect(csv.hasPrefix("section,items,kind,product,"), "\(csv)")
            #expect(csv.contains("proposed,sofa-1,sofa,"), "\(csv)")
            #expect(captured.outputText.contains(markdown.path), "\(captured.outputText)")
        }

        @Test func noIndexExitsTwo() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) {
                _ = try await Self.run(["plan", "living-rect", "good"], data: data)
            }
        }

        @Test func anIndexWithNothingMatchingExitsOne() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            try SuggestionStore(dataDirectory: data).write(products: [])
            let captured = CapturedConsole()
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
            await #expect(throws: ExitCode(1)) {
                try await CommandEnvironment.$current.withValue(environment) {
                    try await SuggestionsCommand.execute(["plan", "living-rect", "good"], console: captured.console)
                }
            }
            #expect(captured.outputText.contains("Products: 0 of "), "\(captured.outputText)")
        }

        @Test func aDismissedProductIsNotProposed() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let before = try await Self.run(["plan", "living-rect", "good"], data: data).outputText
            let sofaLine = try #require(before.split(separator: "\n").first { $0.hasPrefix("sofa-1: ") }, "\(before)")
            let store = SuggestionStore(dataDirectory: data)
            let proposed = try #require(
                try store.products().first { $0.kind == .sofa && sofaLine.contains($0.name) }, "\(before)")
            try store.dismiss(productID: proposed.id, profileID: nil)
            let after = try await Self.run(["plan", "living-rect", "good"], data: data).outputText
            let afterLine = try #require(after.split(separator: "\n").first { $0.hasPrefix("sofa-1: ") }, "\(after)")
            #expect(!afterLine.contains(proposed.name), "\(after)")
        }

        @Test func anUnknownProfileExitsTwo() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) {
                _ = try await Self.run(["plan", "living-rect", "good", "--profile", "no-such-profile"], data: data)
            }
        }
    }
#endif
