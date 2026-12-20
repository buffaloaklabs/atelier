#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import Synchronization
    import Testing

    @testable import AtelierCLIKit

    /// `atelier suggestions index`'s chain of fallback judges (decision 1180) over the made-up feed: scripted models
    /// only, every name resolved to one in `run`, so no test runs a real CLI or reaches a network; a temporary data
    /// directory, and throttle waits that return at once.
    struct SuggestionsJudgeFallbackCommandTests {
        static let claude = SuggestionsCommand.otherVendorKindFallback
        static let quota = PrivateCloudComputeLanguageModel.Error.quotaLimitReached(
            .init(debugDescription: "Usage quota reached (userDeviceRateLimit)"))

        static func isKindRequest(_ request: ScriptedRequest) -> Bool {
            request.instructions.contains("You name what one product")
        }

        /// A scripted model that answers kind requests "sofa" and judges its first `judging` products, then answers
        /// every judging request with Private Cloud Compute's usage quota; `nil` judges everything.
        static func model(profiles: [String], judging: Int? = nil) -> ScriptedLanguageModel {
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "compatible"}"# }
                .joined(separator: ", ")
            let judgment =
                #"{"verdicts": [\#(verdicts)], "kind": "sofa", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            let judged = Mutex(0)
            return ScriptedLanguageModel { request in
                if Self.isKindRequest(request) { return .text(#"{"kind": "sofa"}"#) }
                let allowed = judged.withLock { count in
                    count += 1
                    return judging.map { count <= $0 } ?? true
                }
                return allowed ? .text(judgment) : .failure(Self.quota)
            }
        }

        static func judgeRequests(_ model: ScriptedLanguageModel) -> Int {
            model.requests.filter { !isKindRequest($0) }.count
        }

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
                try await SuggestionsCommand.$throttleSleep.withValue({ _ in }) {
                    try await SuggestionsCommand.$transport.withValue(StandInTransport()) {
                        try await CommandEnvironment.$current.withValue(environment) {
                            try await SuggestionsCommand.execute(arguments, console: captured.console)
                        }
                    }
                }
            }
            return captured
        }

        @Test func pccsUsageLimitHandsTheRestToClaudeAndTheLedgerCountsEach() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles)
            let pcc = Self.model(profiles: profiles, judging: 3)
            let claude = Self.model(profiles: profiles)
            // 2 kind calls, then 4 to pcc (the fourth meets its quota) and 4 to Claude.
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "10"], data: data,
                models: ["on-device": onDevice, "pcc": pcc, Self.claude: claude])
            let text = captured.outputText
            #expect(text.contains("7 judged (3 by pcc, 4 by \(Self.claude))"), "\(text) \(captured.errorText)")
            #expect(text.contains("pcc reached its usage limit"), "\(text)")
            #expect(Self.judgeRequests(pcc) == 4)
            #expect(Self.judgeRequests(claude) == 4)
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 4)
            #expect(try await ledger.subscriptionCallsUsed == 4)
            #expect(try await ledger.onDeviceCallsUsed == 2)
            let pass = try #require(SuggestionPassLog.all(in: SuggestionStore(dataDirectory: data)).last)
            let info = try #require(try pass.info())
            #expect(info.judgeFallbackModels == [Self.claude])
            #expect(info.judgedBy == ["pcc": 3, Self.claude: 4])
            #expect(info.limitReached == ["pcc"])

            let status = try await Self.run(["status"], data: data, models: [:])
            #expect(status.outputText.contains("Judged by model: \(Self.claude) 4, pcc 3."), "\(status.outputText)")
            #expect(status.outputText.contains("Judged in it: 4 by \(Self.claude), 3 by pcc."), "\(status.outputText)")

            // The next pass, pcc's quota back: Claude's judgments stand, and pcc judges only what is left.
            let fresh = Self.model(profiles: profiles)
            let again = try await Self.run(
                ["index", "made-up", "--limit", "2"], data: data,
                models: ["on-device": onDevice, "pcc": fresh, Self.claude: claude])
            #expect(again.outputText.contains("2 judged,"), "\(again.outputText)")
            let judgments = try SuggestionStore(dataDirectory: data).judgments()
            #expect(judgments.values.filter { $0.model == Self.claude }.count == 4)
            #expect(judgments.values.filter { $0.model == "pcc" }.count == 5)
        }

        @Test func aSpentChainExitsThrottled() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles)
            let pcc = Self.model(profiles: profiles, judging: 0)
            let claude = Self.model(profiles: profiles, judging: 1)
            await #expect(throws: ExitCode(3)) {
                _ = try await Self.run(
                    ["index", "made-up"], data: data,
                    models: ["on-device": onDevice, "pcc": pcc, Self.claude: claude])
            }
            #expect(Self.judgeRequests(pcc) == 1)
            // One judgment, then the backoff's seven tries, the last stopping the pass.
            #expect(Self.judgeRequests(claude) == 8)
            let judgments = try SuggestionStore(dataDirectory: data).judgments()
            #expect(judgments.values.map(\.model) == [Self.claude])
        }

        @Test func noJudgeFallbackAsksNoOtherJudge() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles)
            let pcc = Self.model(profiles: profiles, judging: 0)
            await #expect(throws: ExitCode(3)) {
                _ = try await Self.run(
                    ["index", "made-up", "--no-judge-fallback", "--no-kind-fallback"], data: data,
                    models: ["on-device": onDevice, "pcc": pcc])
            }
            #expect(Self.judgeRequests(pcc) == 7)
        }

        @Test func theChainIsResolvedBeforeAnyCall() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let model = Self.model(profiles: profiles)
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    ["index", "made-up", "--no-kind-fallback", "--judge-fallback-model", "codex:no-such-model"],
                    data: data, models: ["on-device": model, "pcc": model])
            }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    ["index", "made-up", "--judge-fallback-model", "pcc", "--no-judge-fallback"], data: data,
                    models: ["on-device": model, "pcc": model])
            }
            #expect(model.requests.isEmpty)
            #expect(SuggestionPassLog.all(in: SuggestionStore(dataDirectory: data)).isEmpty)
        }

        @Test func theDefaultChainIsClaudeListedOnceAndNeverTheJudge() {
            #expect(SuggestionsCommand.judgeFallbackChain(named: [], judge: "pcc") == [Self.claude])
            #expect(SuggestionsCommand.judgeFallbackChain(named: [], judge: Self.claude).isEmpty)
            #expect(SuggestionsCommand.judgeFallbackChain(named: [], judge: "stand-in").isEmpty)
            #expect(
                SuggestionsCommand.judgeFallbackChain(named: ["a", "pcc", "b", "a"], judge: "pcc") == ["a", "b"])
        }
    }
#endif
