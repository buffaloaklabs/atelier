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

    /// `atelier suggestions index` and `status` over the made-up feed, a scripted model and a stand-in transport
    /// (decisions 867 to 869): no real model, no network, a temporary data directory.
    struct SuggestionsIndexCommandTests {
        static let feed = BakeoffCommandSupport.playbookRoot.deletingLastPathComponent()
            .appending(path: "Fixtures/suggestions/made-up-feed.csv")

        /// A data directory with the made-up feed under `suggestions/sources/made-up/`.
        static func dataDirectory() throws -> URL {
            let data = try temporaryDirectory()
            let folder = data.appending(path: "suggestions/sources/made-up")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: feed, to: folder.appending(path: "feed-2026-12-13.csv"))
            return data
        }

        /// A scripted model answering the judge for every loaded profile and the kind proposer with `sofa`.
        static func model(profiles: [String]) -> ScriptedLanguageModel {
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "compatible"}"# }
                .joined(separator: ", ")
            let judgment =
                #"{"verdicts": [\#(verdicts)], "kind": "sofa", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            return ScriptedLanguageModel { request in
                request.instructions.contains("You name what one product")
                    ? .text(#"{"kind": "sofa"}"#)
                    : .text(judgment)
            }
        }

        static func run(
            _ arguments: [String], data: URL, model: ScriptedLanguageModel? = nil,
            transport: StandInTransport? = StandInTransport()
        ) async throws -> CapturedConsole {
            // `ATELIER_DATA_DIR` is `data`, a temporary folder; every model is `model` or refused.
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model else { throw ArgumentParser.ValidationError("No model may be made here: \(name)") }
                    let billing: Billing = name == "on-device" ? .onDevice : .privateCloudCompute
                    return ModelDescriptor(name: name, billing: billing, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            try await SuggestionsCommand.$photoPause.withValue(.zero) {
                try await SuggestionsCommand.$transport.withValue(transport) {
                    try await CommandEnvironment.$current.withValue(environment) {
                        try await SuggestionsCommand.execute(arguments, console: captured.console)
                    }
                }
            }
            return captured
        }

        /// A sent-pages plugin's products are judged from their text: terms with no automated access fetch no photo
        /// (decision 1001). Over a stand-in network that records every request.
        @Test func aSourceWithNoAutomatedAccessFetchesNoPhoto() async throws {
            let data = try temporaryDirectory()
            defer {
                try? PluginStore(dataDirectory: data).remove("example-user-pages")
                try? FileManager.default.removeItem(at: data)
            }
            let fixture = BakeoffCommandSupport.playbookRoot.deletingLastPathComponent()
                .appending(path: "Fixtures/plugins/example-user-pages")
            let installed = Date(timeIntervalSince1970: 1_797_315_300)
            let installer = PluginInstaller(
                store: PluginStore(dataDirectory: data), fetcher: StandInSourceFetcher(), now: { installed })
            _ = try installer.accept(try await installer.prepare(.folder(fixture)))
            let html = try String(contentsOf: fixture.appending(path: "tests/basic/page.html"), encoding: .utf8)
            let block = html.components(separatedBy: "<script type=\"application/ld+json\">")[1]
                .components(separatedBy: "</script>")[0]
            let page = ProductPage(finalURL: "https://pages.example.com/p/up-7", jsonLD: [block])
            let notes = SentPageRouter.route(
                [SentPage(id: UUID(), page: page, sentAt: installed.addingTimeInterval(60))], dataDirectory: data,
                now: installed.addingTimeInterval(120))
            #expect(notes.values.first == "Added to Example User Pages's catalog.")
            let transport = StandInTransport()
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let captured = try await Self.run(
                ["index", "example-user-pages"], data: data, model: model, transport: transport)
            #expect(captured.outputText.contains("no photo is fetched"), "\(captured.outputText) \(captured.errorText)")
            #expect(captured.outputText.contains("Status: finished"), "\(captured.outputText)")
            #expect(transport.requests.isEmpty)
        }

        /// Passes started together find the same crashed pass, and one of them counts it (decision 1480).
        @Test func aCrashedPassIsCountedOnceByPassesStartedTogether() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            let ledgerFile = data.appending(path: "evals/ledger.json")
            let crashed = 12
            for _ in 0..<crashed {
                let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Date())
                try log.write(
                    SuggestionPassInfo(
                        source: "made-up", judgeModel: "pcc", kindModel: nil, promptHash: "h", startedAt: Date()))
                try log.append(
                    SuggestionCallLine(
                        id: UUID(), phase: .started, productID: "p", role: .judge, model: "pcc", startedAt: Date()))
            }
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    ModelDescriptor(name: name, billing: .privateCloudCompute, concurrency: 1) {
                        ScriptedLanguageModel { _ in .text("") }
                    }
                })
            try await CommandEnvironment.$current.withValue(environment) {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<4 {
                        group.addTask {
                            try await SuggestionsCommand.summarizeCrashedPasses(
                                store, ledger: BudgetLedger(url: ledgerFile, cap: nil),
                                console: CapturedConsole().console)
                        }
                    }
                    try await group.waitForAll()
                }
            }
            #expect(try await BudgetLedger(url: ledgerFile, cap: nil).privateCloudComputeCallsUsed == crashed)
            #expect(SuggestionPassLog.unsummarized(in: store).isEmpty)
        }

        @Test func indexJudgesTheMadeUpFeed() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let captured = try await Self.run(["index", "made-up"], data: data, model: model)
            #expect(captured.outputText.contains("Status: finished"), "\(captured.outputText)")
            #expect(captured.outputText.contains("2 kinds proposed"), "\(captured.outputText)")
            #expect(captured.outputText.contains("0 left to judge"), "\(captured.outputText)")
            let store = SuggestionStore(dataDirectory: data)
            let products = try store.products()
            #expect(products.count == 45)
            let furniture = products.filter { $0.kind != nil }.count
            #expect(try store.judgments().count == furniture)
            #expect(captured.outputText.contains("photos did not download"))
        }

        @Test func indexDownloadsPhotosThroughTheTransport() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let transport = StandInTransport(["https://img.example.com/made-up/MU-0001.jpg": .body(Data([1, 2, 3]))])
            _ = try await Self.run(
                ["index", "made-up", "--limit", "3", "--no-kind-model"], data: data, model: model,
                transport: transport)
            #expect(transport.requests.first?.url.absoluteString == "https://img.example.com/made-up/MU-0001.jpg")
            #expect(transport.requests.count == 3)
        }

        /// With no transport bound, a real judge's pass refuses rather than judge every product from its text alone
        /// (decision 2050).
        @Test func aPassWithNoTransportRefusesBeforeAnyCall() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            await #expect(throws: ExitCode(1)) {
                _ = try await Self.run(["index", "made-up"], data: data, model: model, transport: nil)
            }
            #expect(model.requests.isEmpty)
        }

        /// A judgments file torn by two writers (decision 1350): the pass and `status` read past it, say on standard
        /// error how many lines they skipped, and the pass judges the skipped product again.
        @Test func aTornJudgmentLineIsSkippedAndTold() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(
                ["index", "made-up", "--limit", "3", "--no-kind-model", "--model", "stand-in"], data: data,
                model: model)
            let store = SuggestionStore(dataDirectory: data)
            let judged = Set(try store.judgments().keys)
            #expect(judged.count == 3)
            var text = try String(contentsOf: store.judgmentsFile, encoding: .utf8)
            let first = try #require(text.firstIndex(of: "\n"))
            text.replaceSubrange(text.startIndex..<text.index(first, offsetBy: -40), with: "")
            try Data(text.utf8).write(to: store.judgmentsFile)
            #expect(try store.readJudgments().skippedLines.map(\.number) == [1])

            let status = try await Self.run(["status"], data: data, model: model)
            #expect(
                status.errorText.contains("Skipped 1 unreadable line in judgments.jsonl: line 1 (not valid JSON)."),
                "\(status.outputText) \(status.errorText)")
            let again = try await Self.run(
                ["index", "made-up", "--limit", "3", "--no-kind-model", "--model", "stand-in"], data: data,
                model: model)
            #expect(
                again.errorText.contains("Skipped 1 unreadable line in judgments.jsonl: line 1 (not valid JSON)."),
                "\(again.outputText) \(again.errorText)")
            #expect(judged.isSubset(of: try store.judgments().keys), "\(again.outputText)")
        }

        /// Lines skipped for one reason are told together, at most ten of them by number (decision 1522).
        @Test func skippedLinesAreToldByReason() {
            func lines(_ numbers: [Int], _ reason: String) -> [UnreadableLine] {
                numbers.map { UnreadableLine(number: $0, reason: reason) }
            }
            let mixed = lines([4], "not valid JSON") + lines([7], "no 'judgment'") + lines([9], "not valid JSON")
            #expect(
                SuggestionsCommand.places(of: mixed) == "lines 4 and 9 (not valid JSON); line 7 (no 'judgment')")
            #expect(
                SuggestionsCommand.places(of: lines(Array(1...12), "not valid JSON"))
                    == "lines 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 and 2 more (not valid JSON)")
        }

        /// The stand-in judges from names alone, so its pass fetches no photo (decision 1007).
        @Test func aStandInPassFetchesNoPhoto() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let transport = StandInTransport(["https://img.example.com/made-up/MU-0001.jpg": .body(Data([1, 2, 3]))])
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "3", "--no-kind-model", "--model", "stand-in"], data: data,
                model: model, transport: transport)
            #expect(captured.outputText.contains("none is fetched"), "\(captured.outputText) \(captured.errorText)")
            #expect(try SuggestionStore(dataDirectory: data).judgments().count == 3, "\(captured.outputText)")
            #expect(transport.requests.isEmpty)
        }

        @Test func aPluginsPhotosAreFetchedUnderItsManifestPolicy() async throws {
            // The plugin declares feeds.example.com and img.example.com; a photo on another host is refused before any
            // request, and one on a declared host goes through.
            let world = try PluginsCommandTests.World()
            defer { world.clean() }
            _ = try await world.run(["install", try world.plugin().path, "--yes"])
            let header =
                #"{"type":"header","formatVersion":1,"source":"example-feed","termsVersion":"2026-12-01","complete":true,"terms":{"mayStoreProducts":true,"mayKeepPhotos":true,"mayKeepModels":false,"mayShowInApp":true,"refreshDays":7,"automatedAccess":"feed"}}"#
            func sofa(_ id: String, _ photo: String) -> String {
                #"{"type":"product","source":"example-feed","itemID":"\#(id)","name":"Example Sofa \#(id)","pageURL":"https://shop.example.com/p/\#(id)","category":"Furniture > Living Room > Sofas","photos":[{"url":"\#(photo)"}]}"#
            }
            let folder = world.data.appending(path: "suggestions/sources/example-feed")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let lines = [
                header, sofa("A1", "https://cdn.example.net/1.jpg"), sofa("A2", "https://img.example.com/2.jpg"),
            ]
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(
                to: folder.appending(path: "2026-12-01.catalog.jsonl"))
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: world.data))
            let transport = StandInTransport([
                "https://cdn.example.net/1.jpg": .body(Data([1, 2, 3])),
                "https://img.example.com/2.jpg": .body(Data([4, 5, 6])),
            ])
            let result = try await Self.run(
                ["index", "example-feed", "--no-kind-model"], data: world.data, model: model, transport: transport)
            #expect(result.outputText.contains("Status: finished"), "\(result.outputText)")
            #expect(transport.requests.map(\.url.absoluteString) == ["https://img.example.com/2.jpg"])
            #expect(result.outputText.contains("1 photos did not download"), "\(result.outputText)")
        }

        @Test func indexCountsOnePassEntryPerModel() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(["index", "made-up", "--limit", "5"], data: data, model: model)
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 3)
            #expect(try await ledger.onDeviceCallsUsed == 2)
            #expect(model.requests.count == 5)
            // Run again: the first pass is not counted twice.
            _ = try await Self.run(["index", "made-up", "--limit", "1", "--no-kind-model"], data: data, model: model)
            #expect(try await ledger.privateCloudComputeCallsUsed == 4)
        }

        @Test func aCrashedPassIsCountedOnTheNextRun() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let store = SuggestionStore(dataDirectory: data)
            let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Date())
            try log.write(
                SuggestionPassInfo(
                    source: "made-up", judgeModel: "pcc", kindModel: nil, promptHash: "h", startedAt: Date()))
            try log.append(
                SuggestionCallLine(
                    id: UUID(), phase: .started, productID: "p", role: .judge, model: "pcc", startedAt: Date()))
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "1", "--no-kind-model"], data: data, model: model)
            #expect(captured.outputText.contains("counted"), "\(captured.outputText)")
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 2)
        }

        @Test func indexRefusesAnUnknownSource() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) { _ = try await Self.run(["index", "some-network"], data: data) }
        }

        @Test func indexWithoutAFeedSaysWhereToPutOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ExitCode(2)) { _ = try await Self.run(["index", "made-up"], data: data) }
        }

        @Test func statusWithoutAnIndexSaysHowToBuildOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let captured = try await Self.run(["status"], data: data)
            #expect(captured.outputText.contains("No suggestion index yet"))
        }

        @Test func statusCountsKindsAndSizes() async throws {
            let data = try Self.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(["index", "made-up", "--no-kind-model"], data: data, model: model)
            let captured = try await Self.run(["status"], data: data)
            let text = captured.outputText
            #expect(text.contains("Suggestion index: 45 products from made-up."), "\(text)")
            #expect(text.contains("Source made-up: products kept, photos kept, shown in the app"), "\(text)")
            #expect(text.contains("sofa: 10 (8 sized, 1 size unknown, 1 held out)"), "\(text)")
            #expect(text.contains("Not furniture: 2. Kind unmapped: 2."), "\(text)")
            #expect(text.contains("Judged under prompt version 2: 41 of 41"), "\(text)")
        }
    }
#endif
