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

    /// `atelier suggestions index`'s chain of fallback kind models and its keyword table (decisions 1120 and 1121) over
    /// the made-up feed, whose two unmapped products are "Linden Row Two-Seat Settee" and "Quill Studio Curved Lounge
    /// Sofa": scripted models only, every name resolved to one in `run`, so no test runs a real CLI or reaches a
    /// network; a temporary data directory.
    struct SuggestionsKindFallbackCommandTests {
        static let refusal = LanguageModelError.guardrailViolation(
            .init(debugDescription: "May contain unsafe content"))

        /// A scripted model that refuses every kind request, or answers it with `kind`, and judges everything else.
        static func model(profiles: [String], kind: String?) -> ScriptedLanguageModel {
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "compatible"}"# }
                .joined(separator: ", ")
            let judgment =
                #"{"verdicts": [\#(verdicts)], "kind": "sofa", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            return ScriptedLanguageModel { request in
                guard request.instructions.contains("You name what one product") else { return .text(judgment) }
                return kind.map { .text(#"{"kind": "\#($0)"}"#) } ?? .failure(Self.refusal)
            }
        }

        static func kindRequests(_ model: ScriptedLanguageModel) -> Int {
            model.requests.filter { $0.instructions.contains("You name what one product") }.count
        }

        static let claude = SuggestionsCommand.otherVendorKindFallback

        /// Runs the command with `models` by name, each a scripted model; any other name is refused, as an unavailable
        /// model is.
        static func run(_ arguments: [String], data: URL, models: [String: ScriptedLanguageModel]) async throws
            -> CapturedConsole
        {
            // `ATELIER_DATA_DIR` is `data`, a temporary folder; every model is one of `models` or refused.
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model = models[name] else {
                        throw ArgumentParser.ValidationError("No model may be made here: \(name)")
                    }
                    let billing: Billing =
                        name == "on-device" ? .onDevice : name.contains(":") ? .subscription : .privateCloudCompute
                    return ModelDescriptor(name: name, billing: billing, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            try await SuggestionsCommand.$photoPause.withValue(.zero) {
                try await SuggestionsCommand.$transport.withValue(StandInTransport()) {
                    try await CommandEnvironment.$current.withValue(environment) {
                        try await SuggestionsCommand.execute(arguments, console: captured.console)
                    }
                }
            }
            return captured
        }

        @Test func anOnDeviceRefusalIsAskedOfTheJudgesModelAndCounted() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "loveseat")
            let claude = Self.model(profiles: profiles, kind: "sofa")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "6"], data: data,
                models: ["on-device": onDevice, "pcc": pcc, Self.claude: claude])
            let text = captured.outputText
            #expect(text.contains("2 kinds proposed (2 by pcc)"), "\(text) \(captured.errorText)")
            #expect(Self.kindRequests(onDevice) == 2)
            #expect(Self.kindRequests(pcc) == 2)
            #expect(claude.requests.isEmpty)
            let products = try SuggestionStore(dataDirectory: data).products()
            let settee = try #require(products.first { $0.name == "Linden Row Two-Seat Settee" })
            #expect(settee.kind == .loveseat)
            #expect(settee.kindProposedBy == .model)
            // The fallback's calls are pcc's, counted in the ledger with the judge's: 2 kinds and 2 judgments.
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 4)
            #expect(try await ledger.onDeviceCallsUsed == 2)
        }

        @Test func noKindFallbackGoesStraightToTheKeywords() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "loveseat")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "2", "--no-kind-fallback", "--no-judge-fallback"], data: data,
                models: ["on-device": onDevice, "pcc": pcc])
            let text = captured.outputText
            #expect(text.contains("1 kinds proposed (1 by keywords)"), "\(text) \(captured.errorText)")
            #expect(Self.kindRequests(pcc) == 0)
            let products = try SuggestionStore(dataDirectory: data).products()
            // "Two-Seat Settee" names no kind in the table; "Curved Lounge Sofa" names a sofa.
            #expect(products.first { $0.name == "Linden Row Two-Seat Settee" }?.kindReading == .unmapped)
            let sofa = try #require(products.first { $0.name == "Quill Studio Curved Lounge Sofa" })
            #expect(sofa.kind == .sofa)
            #expect(sofa.kindProposedBy == .keywords)
            let status = try await Self.run(["status"], data: data, models: [:])
            #expect(status.outputText.contains("Kinds read from keywords after the kind models refused: 1."))
            #expect(status.outputText.contains("1 kind proposed, 1 of them by keywords"), "\(status.outputText)")
        }

        @Test func aNamedFallbackModelIsAskedInsteadOfTheJudge() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "sofa")
            let other = Self.model(profiles: profiles, kind: "armchair")
            let captured = try await Self.run(
                [
                    "index", "made-up", "--limit", "4", "--kind-fallback-model", "made-up-fallback",
                    "--no-judge-fallback",
                ], data: data,
                models: ["on-device": onDevice, "pcc": pcc, "made-up-fallback": other])
            #expect(captured.outputText.contains("2 by made-up-fallback"), "\(captured.outputText)")
            #expect(Self.kindRequests(pcc) == 0)
            #expect(Self.kindRequests(other) == 2)
        }

        /// The default chain: pcc refuses too, and the other vendor's model answers, its calls counted under its own
        /// billing.
        @Test func pccRefusingTooIsAskedOfTheOtherVendor() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: nil)
            let claude = Self.model(profiles: profiles, kind: "loveseat")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "6"], data: data,
                models: ["on-device": onDevice, "pcc": pcc, Self.claude: claude])
            #expect(
                captured.outputText.contains("2 kinds proposed (2 by \(Self.claude))"),
                "\(captured.outputText) \(captured.errorText)")
            #expect(
                [Self.kindRequests(onDevice), Self.kindRequests(pcc), Self.kindRequests(claude)]
                    == [Int](repeating: 2, count: 3))
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.subscriptionCallsUsed == 2)
            #expect(try await ledger.privateCloudComputeCallsUsed == 2)
            let pass = try #require(SuggestionPassLog.all(in: SuggestionStore(dataDirectory: data)).last)
            #expect(try pass.info()?.kindFallbackModels == ["pcc", Self.claude])
        }

        @Test func theWholeChainRefusingLeavesItToTheKeywords() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let refusing = Self.model(profiles: profiles, kind: nil)
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "6"], data: data,
                models: ["on-device": refusing, "pcc": refusing, Self.claude: refusing])
            #expect(captured.outputText.contains("1 kinds proposed (1 by keywords)"), "\(captured.outputText)")
            #expect(Self.kindRequests(refusing) == 6)
            let sofa = try #require(
                try SuggestionStore(dataDirectory: data).products().first {
                    $0.name == "Quill Studio Curved Lounge Sofa"
                })
            #expect(sofa.kindProposedBy == .keywords)
        }

        @Test func aJudgeThatIsTheOtherVendorsModelIsListedOnce() async throws {
            #expect(
                SuggestionsCommand.kindFallbackChain(named: [], judge: Self.claude, kindModel: "on-device")
                    == [Self.claude])
            #expect(
                SuggestionsCommand.kindFallbackChain(named: [], judge: "pcc", kindModel: "on-device") == [
                    "pcc", Self.claude,
                ])
            #expect(
                SuggestionsCommand.kindFallbackChain(
                    named: ["pcc", "pcc", "on-device"], judge: "pcc", kindModel: "on-device")
                    == ["pcc"])
            #expect(
                SuggestionsCommand.kindFallbackChain(named: [], judge: "stand-in", kindModel: "on-device") == [
                    "stand-in"
                ])
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let claude = Self.model(profiles: profiles, kind: nil)
            _ = try await Self.run(
                ["index", "made-up", "--limit", "4", "--model", Self.claude], data: data,
                models: ["on-device": onDevice, Self.claude: claude])
            // Each refused product is asked of the judge's model once, not twice.
            #expect(Self.kindRequests(claude) == 2)
            let pass = try #require(SuggestionPassLog.all(in: SuggestionStore(dataDirectory: data)).last)
            #expect(try pass.info()?.kindFallbackModels == [Self.claude])
        }

        @Test func anUnavailableModelInTheChainIsAUsageErrorBeforeAnyCall() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let model = Self.model(profiles: profiles, kind: nil)
            // The default chain's other-vendor model does not resolve here.
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(["index", "made-up"], data: data, models: ["on-device": model, "pcc": model])
            }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    [
                        "index", "made-up", "--kind-fallback-model", "pcc", "--kind-fallback-model",
                        "codex:no-such-model", "--no-judge-fallback",
                    ],
                    data: data, models: ["on-device": model, "pcc": model])
            }
            #expect(model.requests.isEmpty)
            #expect(SuggestionPassLog.all(in: SuggestionStore(dataDirectory: data)).isEmpty)
        }

        @Test func aNamedFallbackAndNoFallbackContradict() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let model = Self.model(profiles: profiles, kind: "sofa")
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    ["index", "made-up", "--kind-fallback-model", "pcc", "--no-kind-fallback"], data: data,
                    models: ["on-device": model, "pcc": model])
            }
        }
    }
#endif
