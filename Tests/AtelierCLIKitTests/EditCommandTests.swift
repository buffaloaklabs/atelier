#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierCLIKit

    /// `atelier edit` (decision 1215) over a fixture room, scripted models and a temporary data directory
    /// (`ATELIER_DATA_DIR`): no real model, and every request made up.
    struct EditCommandTests {
        private struct Unknown: Error {}

        static let fallback = "claude-code:claude-sonnet-5-6"
        private static let move =
            #"{"edits": [{"type": "move", "itemID": "armchair-1", "direction": "towardItem", "#
            + #""targetID": "coffee-table-1", "distance": "six inches"}]}"#
        private static let refusal = ScriptedLanguageModel.Reply.failure(
            LanguageModelError.guardrailViolation(.init(debugDescription: "Made-up refusal")))

        /// Runs the command; the exit code is `nil` when it returned.
        private static func run(
            _ arguments: [String], data: URL, models: [String: ScriptedLanguageModel],
            layout: String = "good"
        ) async throws -> (console: CapturedConsole, code: Int32?) {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model = models[name] else { throw Unknown() }
                    return ModelDescriptor(
                        name: name, billing: name == "pcc" ? .privateCloudCompute : .subscription, concurrency: 1
                    ) { model }
                })
            let captured = CapturedConsole()
            let code: Int32? = try await CommandEnvironment.$current.withValue(environment) {
                let command = try EditCommand.parse(["living-rect", layout] + arguments)
                do {
                    try await command.execute(console: captured.console)
                    return nil
                } catch let exit as ExitCode {
                    return exit.rawValue
                }
            }
            return (captured, code)
        }

        private static func counted(_ data: URL) async throws -> [String] {
            try await BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil).entries.map(\.model)
        }

        @Test func aParsedMovePrintsTheProposalAndWritesIt() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let output = data.appending(path: "made-up/moved.layout.json")
            let (console, code) = try await Self.run(
                [
                    "--request", "Move the lounge chair six inches toward the coffee table", "--no-fallback",
                    "--output", output.path,
                ], data: data, models: ["pcc": ScriptedLanguageModel(responses: [Self.move])])
            let text = console.outputText
            #expect(code == nil, "\(console.errorText)")
            #expect(text.contains("Read by pcc:"), "\(text)")
            #expect(text.contains(#""distance":0.15"#), "\(text)")
            #expect(text.contains("1. Move armchair-1"), "\(text)")
            #expect(text.contains(#""type":"move""#), "\(text)")
            #expect(text.contains("Score "), "\(text)")
            #expect(text.contains("Wrote \(output.path)"), "\(text)")

            let loader = InputLoader()
            let room = try loader.room("living-rect")
            let before = try loader.layout("good", roomArgument: "living-rect", room: room)
            let after = try loader.layout(output.path, roomArgument: "living-rect", room: room)
            let from = try #require(before.item("armchair-1")).position
            let moved = try #require(after.item("armchair-1")).position
            let distance = hypot(moved.x - from.x, moved.z - from.z)
            #expect(abs(distance - 0.1524) < 0.005, "\(distance)")
            #expect(before.items.filter { $0.id != "armchair-1" } == after.items.filter { $0.id != "armchair-1" })
        }

        @Test func aQuestionExitsOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let output = data.appending(path: "none.layout.json")
            let (console, code) = try await Self.run(
                ["--request", "Move the made-up lamp", "--output", output.path], data: data,
                models: [
                    "pcc": ScriptedLanguageModel(responses: [#"{"edits": [], "question": "Which made-up lamp?"}"#]),
                    Self.fallback: ScriptedLanguageModel(responses: []),
                ])
            #expect(code == 1)
            #expect(console.outputText.contains("Question: Which made-up lamp?"))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }

        /// The default chain is `pcc`, then Claude through its subscription.
        @Test func aRefusingPccFallsBackToTheChain() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let (console, code) = try await Self.run(
                ["--request", "Move the lounge chair"], data: data,
                models: [
                    "pcc": ScriptedLanguageModel([Self.refusal]),
                    Self.fallback: ScriptedLanguageModel(responses: [Self.move]),
                ])
            #expect(code == nil)
            #expect(console.errorText.contains("pcc declined to answer."))
            #expect(console.outputText.contains("Read by \(Self.fallback):"))
        }

        @Test func anUnknownFallbackIsAUsageErrorBeforeAnyCall() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let pcc = ScriptedLanguageModel(responses: [Self.move])
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    ["--request", "Move the lounge chair", "--fallback-model", "made-up"], data: data,
                    models: ["pcc": pcc])
            }
            #expect(pcc.requests.isEmpty)
            #expect(try await Self.counted(data).isEmpty)
        }

        /// A model named twice is asked once.
        @Test func eachCallIsCountedUnderItsModel() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let (_, code) = try await Self.run(
                [
                    "--request", "Move the lounge chair", "--fallback-model", "pcc", "--fallback-model", "made-up:one",
                    "--fallback-model", "made-up:one", "--fallback-model", "made-up:two",
                ], data: data,
                models: [
                    "pcc": ScriptedLanguageModel([Self.refusal]), "made-up:one": ScriptedLanguageModel([Self.refusal]),
                    "made-up:two": ScriptedLanguageModel(responses: [Self.move]),
                ])
            #expect(code == nil)
            #expect(try await Self.counted(data) == ["pcc", "made-up:one", "made-up:two"])
        }

        /// A spent cap exits 3, also when an earlier model left Core's fallback question to print.
        @Test(arguments: [refusal, .text(#"{"edits": []}"#)])
        func aSpentCapExitsThree(reply: ScriptedLanguageModel.Reply) async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let claude = ScriptedLanguageModel(responses: [Self.move])
            let (console, code) = try await Self.run(
                ["--request", "Move the lounge chair", "--cap", "0"], data: data,
                models: ["pcc": ScriptedLanguageModel([reply]), Self.fallback: claude])
            #expect(code == 3)
            #expect(console.errorText.contains("budget is spent"))
            #expect(claude.requests.isEmpty)
        }

        @Test(arguments: [
            ["--request", " "], ["--request", String(repeating: "a", count: 501)],
            ["--request", "Move it", "--choose", "0"],
            ["--request", "Move it", "--no-fallback", "--fallback-model", "made-up"],
        ])
        func aBadOptionIsRefusedBeforeAnyCall(arguments: [String]) {
            #expect(throws: (any Error).self) { try EditCommand.parse(["living-rect", "good"] + arguments) }
        }

        /// Exit 2 with no call: a layout, a selected item or a pieces folder that is not there.
        @Test(arguments: [
            ("made-up", [String]()), ("good", ["--selected", "made-up-9"]), ("good", ["--pieces", "/made-up/pieces"]),
        ])
        func aLoadErrorMakesNoCall(layout: String, arguments: [String]) async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let pcc = ScriptedLanguageModel(responses: [Self.move])
            let (console, code) = try await Self.run(
                ["--request", "Move the lounge chair", "--no-fallback"] + arguments, data: data, models: ["pcc": pcc],
                layout: layout)
            #expect(code == 2)
            #expect(!console.errorText.isEmpty)
            #expect(pcc.requests.isEmpty)
        }

        @Test func aChoiceBeyondTheProposalsWritesNothing() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let output = data.appending(path: "none.layout.json")
            let (_, code) = try await Self.run(
                [
                    "--request", "Move the lounge chair", "--no-fallback", "--choose", "2", "--output", output.path,
                ], data: data, models: ["pcc": ScriptedLanguageModel(responses: [Self.move])])
            #expect(code == 1)
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }

        private static let swap = #"{"edits": [{"type": "swap", "itemID": "sofa-1"}]}"#

        @Test func aRefusalExitsOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let output = data.appending(path: "none.layout.json")
            let (console, code) = try await Self.run(
                ["--request", "Swap the sofa", "--no-fallback", "--output", output.path], data: data,
                models: ["pcc": ScriptedLanguageModel(responses: [Self.swap])])
            #expect(code == 1)
            #expect(
                console.outputText.contains("Refused: No unused sofa in the house fits here."), "\(console.outputText)")
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }

        /// A swap to a piece of the folder `--pieces` names, which the written layout then holds.
        @Test func aSwapUsesTheHousesPieces() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let folder = data.appending(path: "house/pieces")
            let piece = try PieceCatalog(url: folder).add(
                PieceDraft(
                    name: "Made-up Settee", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.95, height: 0.85),
                    status: .owned))
            let output = data.appending(path: "swapped.layout.json")
            let (console, code) = try await Self.run(
                [
                    "--request", "Swap the sofa", "--no-fallback", "--pieces", folder.path, "--output", output.path,
                ], data: data, models: ["pcc": ScriptedLanguageModel(responses: [Self.swap])])
            #expect(code == nil, "\(console.outputText)\(console.errorText)")
            #expect(console.outputText.contains("Made-up Settee"), "\(console.outputText)")
            let loader = InputLoader()
            let written = try loader.layout(
                output.path, roomArgument: "living-rect", room: try loader.room("living-rect"))
            #expect(written.item("sofa-1")?.pieceID == piece.id)
        }

        /// An index that cannot be read is said on standard error, and the request goes on without it.
        @Test func anUnreadableIndexDoesNotStopTheRequest() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let index = SuggestionStore(dataDirectory: data).productsFile
            try FileManager.default.createDirectory(
                at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("made-up, not JSON".utf8).write(to: index)
            let moved = try await Self.run(
                ["--request", "Move the lounge chair", "--no-fallback"], data: data,
                models: ["pcc": ScriptedLanguageModel(responses: [Self.move])])
            #expect(moved.code == nil)
            #expect(
                moved.console.errorText.contains("The suggestion index could not be read"),
                "\(moved.console.errorText)")
            #expect(moved.console.outputText.contains("1. Move armchair-1"))

            let swapped = try await Self.run(
                ["--request", "Swap the sofa", "--no-fallback"], data: data,
                models: ["pcc": ScriptedLanguageModel(responses: [Self.swap])])
            #expect(swapped.code == 1)
            #expect(
                swapped.console.outputText.contains(ConversationText.suggestionsUnreadable),
                "\(swapped.console.outputText)")
        }

        /// A swap over the made-up index in the data directory offers an import, which writes no layout.
        @Test func anImportIsLeftToTheStudio() async throws {
            let data = try SuggestionsForCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let output = data.appending(path: "none.layout.json")
            let (console, code) = try await Self.run(
                [
                    "--request", "Swap this for another", "--selected", "sofa-1", "--no-fallback", "--output",
                    output.path,
                ], data: data,
                models: [
                    "pcc": ScriptedLanguageModel(responses: [#"{"edits": [{"type": "swap", "itemID": "sofa-1"}]}"#])
                ])
            #expect(code == nil, "\(console.outputText)")
            #expect(console.outputText.contains(" in the studio"), "\(console.outputText)")
            #expect(console.errorText.contains("nothing was written"))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }

        /// A credit is printed as the studio shows it: only for a source whose products may be shown (decision 951).
        @Test func anImportsCreditIsTheStudios() async throws {
            let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appending(path: "Fixtures")
            func credits(mayShow: Bool) throws -> [String] {
                let data = try temporaryDirectory()
                defer { try? FileManager.default.removeItem(at: data) }
                let store = SuggestionStore(dataDirectory: data)
                let text = try String(
                    contentsOf: fixtures.appending(path: "suggestions/made-up-loft-sofas.catalog.jsonl"),
                    encoding: .utf8
                ).replacingOccurrences(of: "\"mayShowInApp\":true", with: "\"mayShowInApp\":\(mayShow)")
                let folder = store.sourceFolder("example-loft")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: folder.appending(path: "2026-12-15T060000.catalog.jsonl"))
                let registry = SourceRegistry.loadInstalled(store: store)
                _ = try CatalogIndexer.index("example-loft", store: store, registry: registry, now: Date())
                let product = try #require(try store.products().first)
                let room = try PreparedRoom(FixtureCatalog(root: fixtures).room("living-rect"))
                let layout = try FixtureCatalog(root: fixtures).layout(room: "living-rect", variant: "good")
                let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
                let item = try #require(layout.item("sofa-1"))
                let candidate = try #require(
                    SuggestionMatcher.candidates(
                        SuggestionQuery(
                            item: item, profile: nil, budget: nil, dismissed: [], tastePieces: []),
                        products: [product], judgments: [:], pageSizes: SuggestionPageSizes()
                    ).candidates.first)
                let proposal = EditProposal(
                    title: "Import", stepName: "Swap", notes: [], baseLayout: layout, layout: layout, report: report,
                    delta: ReportDelta(before: report, after: report),
                    action: .importSuggestion(
                        productID: product.id,
                        target: SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1")),
                    requested: .swap(itemID: "sofa-1", constraint: "another"), suggestion: candidate)
                return try EditCommand.lines(proposal, number: 1, registry: registry)
                    .filter { $0.contains("Products from") }
            }
            #expect(try credits(mayShow: true) == ["   Products from Example Loft"])
            #expect(try credits(mayShow: false).isEmpty)
        }

        /// Where the layout ignores a finding, the score line says how many and what the layout would be without them,
        /// in `atelier check`'s words; with none it says nothing of them.
        @Test func anIgnoredFindingIsCountedAsCheckCountsIt() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let loader = InputLoader()
            let room = try PreparedRoom(try loader.room("living-rect"))
            var layout = try loader.layout("chair-in-door-swing", roomArgument: "living-rect", room: room.room)
            let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            let index = try #require(plain.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.canBeIgnored })
            let identity = try #require(plain.findingIdentities[index])
            layout.ignoredFindings = [
                try #require(
                    IgnoredFinding(
                        plain.findings[index], identity: identity,
                        note: "made-up private note", at: Date(timeIntervalSince1970: 1_797_883_200)))
            ]
            let path = data.appending(path: "ignored.layout.json")
            try ContractCoding.encoder.encode(layout.validated(in: room.room)).write(to: path)
            func score(_ distance: String, _ direction: String, layout: String) async throws -> (
                line: String, text: String
            ) {
                let move =
                    #"{"edits": [{"type": "move", "itemID": "armchair-1", "direction": "\#(direction)", "distance": "\#(distance)"}]}"#
                let (console, _) = try await Self.run(
                    ["--request", "Move the made-up chair \(distance) \(direction)", "--no-fallback"], data: data,
                    models: ["pcc": ScriptedLanguageModel(responses: [move])], layout: layout)
                let line = console.outputText.split(separator: "\n").first { $0.contains("Score ") }
                return (String(try #require(line, "\(console.outputText)")), console.outputText)
            }

            let kept = try await score("3 inches", "right", layout: path.path)
            #expect(kept.line.contains(" · 1 ignored, soft score "), "\(kept.line)")
            #expect(kept.line.hasSuffix(" and INVALID without them"), "\(kept.line)")
            #expect(!kept.line.contains("fails a hard rule"), "\(kept.line)")
            let worse = try await score("3 inches", "left", layout: path.path)
            #expect(worse.line.contains(", fails a hard rule · 0 ignored, soft score "), "\(worse.line)")
            #expect(worse.line.hasSuffix(" and INVALID without them"), "\(worse.line)")
            #expect(worse.text.contains("New hard failure: "), "\(worse.text)")
            #expect(worse.text.contains("Worse than when you ignored it"), "\(worse.text)")
            #expect(!worse.text.contains("private note"))

            let without = try await score("3 inches", "left", layout: "chair-in-door-swing")
            #expect(!without.text.lowercased().contains("ignored"), "\(without.text)")
        }
    }
#endif
