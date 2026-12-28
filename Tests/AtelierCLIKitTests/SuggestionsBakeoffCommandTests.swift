#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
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
        static func dataDirectory(withABO: Bool = true, extra: [SyntheticABOFolder.Listing] = []) throws -> URL {
            let data = try temporaryDirectory()
            if withABO { try SyntheticABOFolder.write(listings() + extra, to: data.appending(path: "datasets/abo")) }
            return data
        }

        static func environment(
            data: URL, playbook: URL = playbookRoot,
            resolveModel: @escaping @Sendable (String) throws -> ModelDescriptor = { name in
                throw ArgumentParser.ValidationError("No model may be made here: \(name)")
            }
        ) -> CommandEnvironment {
            CommandEnvironment(
                variables: ["ATELIER_DATA_DIR": data.path, "ATELIER_PLAYBOOK_DIR": playbook.path],
                knownModels: [], resolveModel: resolveModel)
        }

        /// The repo's shipped playbook, so the profiles are the four shipped ones.
        static let playbookRoot = fixturesRoot.deletingLastPathComponent().appending(path: "Playbook")

        /// The loaded profiles' IDs, as the commands load them.
        static func profileIDs(data: URL) throws -> [String] {
            try CommandEnvironment.$current.withValue(environment(data: data)) {
                try SuggestionsCommand.Bakeoff.profiles(console: CapturedConsole().console).map(\.id)
            }
        }

        /// Runs `atelier suggestions bakeoff <arguments>` and returns what it printed.
        static func run(_ arguments: [String], data: URL, playbook: URL = playbookRoot) async throws -> CapturedConsole
        {
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment(data: data, playbook: playbook)) {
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

        /// The bake-off's vocabulary is the playbook's style profiles by title, then the personal one (decision 830):
        /// a made-up fifth profile in a temporary playbook reaches the page, the judge's prompt and the report.
        @Test func theVocabularyComesFromThePlaybook() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let playbook = data.appending(path: "made-up-playbook")
            try FileManager.default.copyItem(at: BakeoffCommandSupport.playbookRoot, to: playbook)
            let japandi = try String(contentsOf: playbook.appending(path: "profiles/japandi.md"), encoding: .utf8)
            let fifth = japandi.replacingOccurrences(of: "id: japandi\n", with: "id: made-up-fifth\n")
                .replacingOccurrences(of: "title: Japandi\n", with: "title: A Made-Up Fifth\n")
            try fifth.write(
                to: playbook.appending(path: "profiles/made-up-fifth.md"), atomically: true, encoding: .utf8)
            let environment = BakeoffCommandSupport.environment(data: data, playbook: playbook)
            let profiles = try CommandEnvironment.$current.withValue(environment) {
                try SuggestionsCommand.Bakeoff.profiles(console: CapturedConsole().console)
            }
            let shipped = try FileManager.default.contentsOfDirectory(
                at: BakeoffCommandSupport.playbookRoot.appending(path: "profiles"), includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "md" }.count
            #expect(profiles.count == shipped + 1)
            #expect(profiles.first?.id == "made-up-fifth")
            let titles = profiles.map { $0.title.lowercased() }
            #expect(titles == titles.sorted())
            // The page offers it as a best fit and an also fits.
            _ = try await BakeoffCommandSupport.run(["sample"], data: data, playbook: playbook)
            _ = try await BakeoffCommandSupport.run(["page", "--set", "pilot"], data: data, playbook: playbook)
            let folder = BakeoffFolder(dataDirectory: data)
            let html = try String(contentsOf: folder.page("pilot"), encoding: .utf8)
            #expect(html.contains("value=\"made-up-fifth\"> <span>A Made-Up Fifth</span>"))
            #expect(html.contains("<dt>A Made-Up Fifth</dt>"))
            #expect(html.contains("type=\"checkbox\" name=\"also-"))
            // The judge is asked about it, and the report holds it among the style profiles.
            let product = JudgeProduct(itemID: "B0MADEUP", name: "Made-Up Sofa", brand: "", bulletText: "", photo: nil)
            let request = StyleJudgePrompt.request(product: product, profiles: profiles, withPhoto: false)
            #expect(request.contains("- made-up-fifth: A Made-Up Fifth."))
            let results = try BakeoffResults.compute(folder: folder, profiles: profiles)
            #expect(results.styleProfiles.contains("made-up-fifth"))
            #expect(results.styleProfiles.count == shipped + 1)
        }

        /// The owner's pilot as the commands run it: sample, the pilot page, labels exported and imported, then the
        /// rest's page (decision 783).
        @Test func pilotPageAndImportRoundTrip() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            _ = try await BakeoffCommandSupport.run(["sample"], data: data)
            let folder = BakeoffFolder(dataDirectory: data)
            let page = try await BakeoffCommandSupport.run(["page", "--set", "pilot"], data: data)
            #expect(page.outputText.contains("label-pilot.html"), "\(page.outputText)")
            let html = try String(contentsOf: folder.page("pilot"), encoding: .utf8)
            #expect(html.contains("Japandi"))
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(["page", "--set", "rest"], data: data)
            }
            let sample = try BakeoffSample.load(folder)
            let export = sample.products.filter { $0.labelOrder < 20 }.map {
                LabelExport(
                    itemID: $0.listing.itemID, bestFit: "japandi", taste: .neutral, notes: "",
                    labeledAt: Date(timeIntervalSince1970: 1_796_000_000))
            }
            let file = data.appending(path: "labels.json")
            try ContractCoding.encoder.encode(export).write(to: file)
            let imported = try await BakeoffCommandSupport.run(["import-labels", file.path], data: data)
            #expect(imported.outputText.contains("20 added, 0 replaced, 0 unchanged"), "\(imported.outputText)")
            #expect(imported.outputText.contains("20 of 20 in the pilot"), "\(imported.outputText)")
            _ = try await BakeoffCommandSupport.run(["page", "--set", "rest"], data: data)
            #expect(FileManager.default.fileExists(atPath: folder.page("rest").path))
        }

        /// The top-up as the commands run it (decision 856): drawn outside the sample with its photos, refused again
        /// without --replace, its own page, and its labels imported beside the sample's.
        @Test func topUpDrawsAPageAndImports() async throws {
            // Made-up rustic dressers, a kind the sample does not draw, for the top-up to find.
            let dressers = (0..<8).map {
                SyntheticABOFolder.Listing(
                    itemID: String(format: "B0MADEDR%02d", $0), name: "Made-Up Dresser No. \($0)",
                    productType: "DRESSER", styles: ["Rustic"])
            }
            let data = try BakeoffCommandSupport.dataDirectory(extra: dressers)
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(["topup"], data: data)
            }
            _ = try await BakeoffCommandSupport.run(["sample"], data: data)
            let folder = BakeoffFolder(dataDirectory: data)
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(["page", "--set", "topup"], data: data)
            }
            let sampleBefore = try Data(contentsOf: folder.sample)
            let drawn = try await BakeoffCommandSupport.run(["topup", "--seed", "3"], data: data)
            #expect(!drawn.outputText.contains("Made-Up"), "\(drawn.outputText)")
            #expect(!drawn.outputText.contains("B0MADE"), "\(drawn.outputText)")
            #expect(drawn.outputText.contains("japandi: "), "\(drawn.outputText)")
            let topUp = try BakeoffTopUp.load(folder)
            #expect(topUp.seed == 3)
            #expect(topUp.products.filter { $0.profileID == "rustic" }.count == 6)
            #expect(try Data(contentsOf: folder.sample) == sampleBefore)
            let sampled = Set(try BakeoffSample.load(folder).products.map(\.listing.itemID))
            for product in topUp.products {
                #expect(!sampled.contains(product.listing.itemID))
                #expect(FileManager.default.fileExists(atPath: folder.photo(of: product.listing).path))
            }
            let topUpBefore = try Data(contentsOf: folder.topUp)
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(["topup", "--seed", "4"], data: data)
            }
            #expect(try Data(contentsOf: folder.topUp) == topUpBefore)
            _ = try await BakeoffCommandSupport.run(["page", "--set", "topup"], data: data)
            let html = try String(contentsOf: folder.page("topup"), encoding: .utf8)
            #expect(html.contains("Label the top-up set"))
            let export = topUp.products.map {
                LabelExport(
                    itemID: $0.listing.itemID, bestFit: "japandi", taste: .neutral, notes: "",
                    labeledAt: Date(timeIntervalSince1970: 1_796_000_000))
            }
            let file = data.appending(path: "labels.json")
            try ContractCoding.encoder.encode(export).write(to: file)
            let imported = try await BakeoffCommandSupport.run(["import-labels", file.path], data: data)
            #expect(
                imported.outputText.contains("\(topUp.products.count) added, 0 replaced"), "\(imported.outputText)")
        }

        /// `bakeoff judge` against a scripted `pcc`, then the attribute check's page over its run (decision 786).
        @Test func judgeRunsAPassAndCountsItOnce() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            _ = try await BakeoffCommandSupport.run(["sample"], data: data)
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "typical"}"# }.joined(separator: ", ")
            let answer =
                #"{"verdicts": [\#(verdicts)], "kind": "sofa", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            let model = ScriptedLanguageModel { _ in .text(answer) }
            let environment = BakeoffCommandSupport.environment(data: data) { name in
                ModelDescriptor(name: name, billing: .privateCloudCompute, concurrency: 2) { model }
            }
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment) {
                try await SuggestionsCommand.Bakeoff.execute(
                    [
                        "judge", "--arm", "photo-and-text", "--model", "pcc", "--set", "sample", "--name", "arm1-c2",
                        "--concurrency", "2", "--limit", "30",
                    ], console: captured.console)
            }
            #expect(captured.outputText.contains("arm1-c2: 30 calls, 30 judged"), "\(captured.outputText)")
            #expect(captured.outputText.contains("Status: stoppedAtLimit"), "\(captured.outputText)")
            #expect(model.requests.count == 30)
            #expect(model.requests.allSatisfy { $0.imageCount == 1 })
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 30)
            let page = try await BakeoffCommandSupport.run(
                ["page", "--set", "attributes", "--run", "arm1-c2"], data: data)
            #expect(page.outputText.contains("label-attributes.html"), "\(page.outputText)")
        }

        @Test func judgeRefusesTheWrongModelForAnArm() async throws {
            let data = try BakeoffCommandSupport.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            _ = try await BakeoffCommandSupport.run(["sample"], data: data)
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await BakeoffCommandSupport.run(
                    ["judge", "--arm", "on-device", "--model", "pcc", "--set", "sample", "--name", "arm3"], data: data)
            }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await BakeoffCommandSupport.run(
                    ["judge", "--arm", "photo-and-text", "--model", "on-device", "--set", "sample", "--name", "x"],
                    data: data)
            }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await BakeoffCommandSupport.run(
                    ["judge", "--arm", "claude", "--model", "pcc", "--set", "sample", "--name", "arm6"], data: data)
            }
            await #expect(throws: ExitCode(2)) {
                _ = try await BakeoffCommandSupport.run(
                    ["page", "--set", "attributes", "--run", "missing"], data: data)
            }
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
