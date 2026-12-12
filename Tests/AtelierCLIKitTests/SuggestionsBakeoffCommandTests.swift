#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierEvals
    import AtelierListing
    import Foundation
    import Testing

    @testable import AtelierCLIKit

    /// Shared by the `atelier suggestions bakeoff` tests: a temporary data directory holding a made-up ABO folder
    /// (`SyntheticABOFolder`), and an environment whose models are refused unless a test binds its own.
    enum BakeoffCommandSupport {
        /// Made-up listings: eight kinds of 32 each, with styles, photos and sizes; then a few that cannot be sampled.
        static func listings() -> [SyntheticABOFolder.Listing] {
            let kinds: [(type: String, name: String)] = [
                ("SOFA", "Sofa"), ("RUG", "Area Rug"), ("BED", "Platform Bed"), ("CHAIR", "Dining Chair"),
                ("CHAIR", "Accent Chair"), ("TABLE", "Coffee Table"), ("TABLE", "End Table"),
                ("LAMP", "Floor Lamp"),
            ]
            let styles = ["Mid-Century Modern", "Bohemian", "Japandi", "Traditional", "Modern"]
            var listings: [SyntheticABOFolder.Listing] = []
            for (kindIndex, kind) in kinds.enumerated() {
                for index in 0..<32 {
                    listings.append(
                        .init(
                            itemID: String(format: "B0MADE%02d%02d", kindIndex, index),
                            name: "Made-Up \(kind.name) No. \(index)", productType: kind.type,
                            styles: index % 3 == 0 ? [] : [styles[(index / 3) % styles.count]]))
                }
            }
            listings.append(
                .init(itemID: "B0MADENOPIC", name: "Made-Up Sofa Unseen", productType: "SOFA", photo: .noRow))
            listings.append(.init(itemID: "B0MADESHOE", name: "Made-Up Sneaker", productType: "SHOES"))
            listings.append(
                .init(itemID: "B0MADEDE", name: "Made-Up Sofa Abroad", productType: "SOFA", domain: "amazon.de"))
            return listings
        }

        /// A data directory with the made-up ABO folder at `datasets/abo/`.
        static func dataDirectory(withABO: Bool = true) throws -> URL {
            let data = try temporaryDirectory()
            if withABO { try SyntheticABOFolder.write(listings(), to: data.appending(path: "datasets/abo")) }
            return data
        }

        static func environment(
            data: URL,
            resolveModel: @escaping @Sendable (String) throws -> ModelDescriptor = { name in
                throw ArgumentParser.ValidationError("No model may be made here: \(name)")
            }
        ) -> CommandEnvironment {
            CommandEnvironment(
                variables: ["ATELIER_DATA_DIR": data.path, "ATELIER_PLAYBOOK_DIR": playbookRoot.path],
                knownModels: [], resolveModel: resolveModel)
        }

        /// The repo's shipped playbook, so the profiles are the four shipped ones.
        static let playbookRoot = fixturesRoot.deletingLastPathComponent().appending(path: "Playbook")

        /// Runs `atelier suggestions bakeoff <arguments>` and returns what it printed.
        static func run(_ arguments: [String], data: URL) async throws -> CapturedConsole {
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await SuggestionsCommand.Bakeoff.execute(arguments, console: captured.console)
            }
            return captured
        }
    }

    /// `atelier suggestions bakeoff count` and `sample`, over a made-up ABO folder (decision 782).
    struct SuggestionsBakeoffCommandTests {
        @Test func countPrintsCountsOnly() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = try await BakeoffCommandSupport.run(["count"], data: data)
            let text = captured.outputText
            #expect(text.contains("sofa"), "\(text)")
            #expect(text.contains("258 amazon.com listings"), "\(text)")
            #expect(!text.contains("Made-Up"), "\(text)")
            #expect(!text.contains("B0MADE"), "\(text)")
            let folder = BakeoffFolder(dataDirectory: data)
            let counts = try ContractCoding.decoder.decode(BakeoffCounts.self, from: Data(contentsOf: folder.counts))
            #expect(counts.kinds.first { $0.name == "sofa" }?.eligible == 32)
        }

        @Test func sampleWritesTheSampleAndCopiesPhotos() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = try await BakeoffCommandSupport.run(["sample", "--seed", "4"], data: data)
            #expect(!captured.outputText.contains("Made-Up"), "\(captured.outputText)")
            let folder = BakeoffFolder(dataDirectory: data)
            let sample = try BakeoffSample.load(folder)
            #expect(sample.seed == 4)
            #expect(sample.products.count == 240)
            let throughput = try BakeoffSample.loadThroughput(folder)
            #expect(throughput.count == 16)
            for listing in sample.products.map(\.listing) + throughput {
                #expect(FileManager.default.fileExists(atPath: folder.photo(of: listing).path))
            }
        }

        @Test func sampleRefusesToOverwrite() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            _ = try await BakeoffCommandSupport.run(["sample", "--seed", "1"], data: data)
            let folder = BakeoffFolder(dataDirectory: data)
            let before = try Data(contentsOf: folder.sample)
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(["sample", "--seed", "2"], data: data)
            }
            #expect(try Data(contentsOf: folder.sample) == before)
            _ = try await BakeoffCommandSupport.run(["sample", "--seed", "2", "--replace"], data: data)
            #expect(try BakeoffSample.load(folder).seed == 2)
        }

        @Test func sampleWithoutABOExits2() async throws {
            let data = try BakeoffCommandSupport.dataDirectory(withABO: false)
            defer { try? FileManager.default.removeItem(at: data) }
            for command in ["sample", "count"] {
                let captured = CapturedConsole()
                await #expect(throws: ExitCode(2)) {
                    try await CommandEnvironment.$current.withValue(BakeoffCommandSupport.environment(data: data)) {
                        try await SuggestionsCommand.Bakeoff.execute([command], console: captured.console)
                    }
                }
                #expect(captured.errorText.contains("datasets/abo"), "\(captured.errorText)")
            }
        }
    }
#endif
