#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import AtelierTestSupport
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierStudioModels

    /// `StudioEditParser` (decision 1212): the on-device model, then the owner's chosen one, each call counted in a
    /// ledger under a temporary data directory. Every model is scripted and every request made up.
    final class StudioEditParserTests {
        private struct Unknown: Error {}
        private struct UsageLimit: GenerationFailureClassifying {
            var failureKind: GenerationRecord.Failure.Kind { .limit }
            var rawAnswer: String? { nil }
        }

        private static let chosen = "claude-code:made-up"
        private static let answer = #"{"edits": [{"type": "lock", "itemID": "sofa-1"}]}"#
        private static let read = ParsedRequest.edits([.lock(itemID: "sofa-1")], dropped: [])
        private static let refusal = ScriptedLanguageModel.Reply.failure(
            LanguageModelError.guardrailViolation(.init(debugDescription: "Made-up refusal")))

        private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// A parser whose on-device model and chosen model are scripted; a `pcc` is there to be left out.
        private func parser(
            onDevice: ScriptedLanguageModel, chosen: ScriptedLanguageModel = ScriptedLanguageModel(responses: []),
            cap: Int = 100, onDeviceIsAvailable: Bool = true
        ) -> StudioEditParser {
            StudioEditParser(
                budget: StudioCallBudget(
                    ledgerURL: ledgerURL, launchCap: cap,
                    descriptor: { name in
                        switch name {
                        case "on-device":
                            ModelDescriptor(
                                name: name, billing: .onDevice, concurrency: 1, make: { onDevice },
                                isAvailable: { onDeviceIsAvailable })
                        case Self.chosen:
                            ModelDescriptor(name: name, billing: .subscription, concurrency: 1, make: { chosen })
                        case "pcc":
                            ModelDescriptor(
                                name: name, billing: .privateCloudCompute, concurrency: 1,
                                make: { ScriptedLanguageModel(responses: []) })
                        default: throw Unknown()
                        }
                    },
                    modelNames: ["pcc", Self.chosen]))
        }

        private func request(
            turns: [ConversationTurn] = [], words: String = "Lock the made-up sofa"
        ) throws -> EditParseRequest {
            let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
            return EditParseRequest(
                room: try PreparedRoom(catalog.room("living-rect")),
                layout: try catalog.layout(room: "living-rect", variant: "good"), selectedItemID: "sofa-1",
                profiles: [], housePieces: [], turns: turns, words: words)
        }

        private func counted() async throws -> [String] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries.map(\.model)
        }

        @Test func onDeviceIsAskedFirst() async throws {
            let onDevice = ScriptedLanguageModel(responses: [Self.answer])
            let chosen = ScriptedLanguageModel(responses: [Self.answer])
            let parser = parser(onDevice: onDevice, chosen: chosen)
            #expect(parser.chain(chosen: Self.chosen) == ["on-device", Self.chosen])
            let turn = ConversationTurn(
                words: "Move the made-up lamp", answer: .question("Which made-up lamp?"), modelName: nil)
            let result = await parser.parse(try request(turns: [turn]), chosen: Self.chosen)
            #expect(result.parsed == Self.read)
            #expect(result.modelName == "on-device")
            #expect(result.attempts == [EditParseAttempt(modelName: "on-device", outcome: "read the request")])
            #expect(result.failure == nil)
            #expect(chosen.requests.isEmpty)
            let prompt = try #require(onDevice.requests.first?.prompt)
            #expect(prompt.contains(#"- Owner: "Move the made-up lamp" Answer: "Which made-up lamp?""#))
        }

        /// "Do the same" after a question reaches the conversion with the turns' words (decision 1203).
        @Test func anAnswerIsReadWithTheRequestAskedAbout() async throws {
            let move = #"{"edits": [{"type": "move", "itemID": "sofa-1", "direction": "left", "distance": "2 feet"}]}"#
            let asked = ConversationTurn(
                words: "Move the made-up sofa 2 feet left", answer: .question("Which made-up sofa?"), modelName: nil)
            func read(_ turns: [ConversationTurn]) async throws -> ParsedRequest? {
                await parser(onDevice: ScriptedLanguageModel(responses: [move]))
                    .parse(try request(turns: turns, words: "sofa-1"), chosen: nil).parsed
            }
            let far = ParsedRequest.edits(
                [.move(itemID: "sofa-1", direction: .left, distance: 2 * Length.metersPerFoot)], dropped: [])
            #expect(try await read([asked]) == far)
            #expect(try await read([]) != far)
        }

        @Test func aRefusalMovesToTheChosenModel() async throws {
            let parser = parser(
                onDevice: ScriptedLanguageModel([Self.refusal]), chosen: ScriptedLanguageModel(responses: [Self.answer])
            )
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.parsed == Self.read)
            #expect(result.modelName == Self.chosen)
            #expect(result.attempts.map(\.outcome) == ["declined to answer", "read the request"])
        }

        @Test func anInvalidAnswerMovesToTheChosenModel() async throws {
            let parser = parser(
                onDevice: ScriptedLanguageModel(responses: ["Made-up prose"]),
                chosen: ScriptedLanguageModel(responses: [Self.answer]))
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.parsed == Self.read)
            #expect(result.attempts.map(\.outcome) == ["gave an answer that could not be read", "read the request"])
        }

        /// An answer that decodes but names nothing Core knows is no reading (decision 1212).
        @Test(arguments: [
            #"{"edits": [{"type": "dance"}]}"#, #"{"edits": []}"#,
            #"{"edits": [{"type": "remove", "itemID": "made-up-9"}]}"#,
        ])
        func anAnswerThatNamesNothingMovesToTheChosenModel(answer: String) async throws {
            let parser = parser(
                onDevice: ScriptedLanguageModel(responses: [answer]),
                chosen: ScriptedLanguageModel(responses: [Self.answer]))
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.parsed == Self.read)
            #expect(result.modelName == Self.chosen)
            #expect(result.attempts.map(\.outcome) == ["could not tell what to change", "read the request"])
            #expect(try await counted() == ["on-device", Self.chosen])
        }

        /// The first such question is the answer when no later model reads the request, whatever became of them: a
        /// refusal, another such question, a spent cap, or no model chosen.
        @Test func theFirstFallbackQuestionIsKept() async throws {
            let invented = #"{"edits": [{"type": "remove", "itemID": "made-up-9"}]}"#
            let question = ParsedRequest.question(
                "I could not find 'made-up-9' in this layout. Which item did you mean?")
            let cases: [(chosen: String?, reply: ScriptedLanguageModel.Reply, cap: Int)] = [
                (Self.chosen, Self.refusal, 100), (Self.chosen, .text(#"{"edits": []}"#), 100),
                (Self.chosen, .text(Self.answer), 1), (nil, .text(Self.answer), 100),
            ]
            for item in cases {
                let parser = parser(
                    onDevice: ScriptedLanguageModel(responses: [invented]), chosen: ScriptedLanguageModel([item.reply]),
                    cap: item.cap)
                let result = await parser.parse(try request(), chosen: item.chosen)
                #expect(result.parsed == question)
                #expect(result.modelName == "on-device")
                #expect(result.failure == nil)
                // Core's fallback question with no model chosen offers the choice (decision 1214).
                #expect(result.offersModelChoice == (item.chosen == nil))
            }
        }

        /// A question the owner has to answer stops the chain: the model's own, and Core's about a real item.
        @Test(arguments: [
            #"{"edits": [], "question": "Which made-up lamp?"}"#,
            #"{"edits": [{"type": "move", "itemID": "sofa-1", "direction": "left", "distance": "made-up"}]}"#,
        ])
        func aRealQuestionStopsTheChain(answer: String) async throws {
            // With no model chosen it offers no choice either: another model would not answer it (decision 1214).
            let unchosen = await parser(onDevice: ScriptedLanguageModel(responses: [answer]))
                .parse(try request(), chosen: nil)
            #expect(unchosen.parsed != nil && !unchosen.offersModelChoice)
            let chosen = ScriptedLanguageModel(responses: [Self.answer])
            let parser = parser(onDevice: ScriptedLanguageModel(responses: [answer]), chosen: chosen)
            let result = await parser.parse(try request(), chosen: Self.chosen)
            guard case .question = result.parsed else {
                Issue.record("Expected a question, got \(String(describing: result.parsed))")
                return
            }
            #expect(result.modelName == "on-device")
            #expect(chosen.requests.isEmpty)
        }

        /// With Apple Intelligence off nothing is asked of the on-device model and nothing counted for it.
        @Test func anUnavailableOnDeviceModelIsNotCalled() async throws {
            let onDevice = ScriptedLanguageModel(responses: [Self.answer])
            let parser = parser(
                onDevice: onDevice, chosen: ScriptedLanguageModel(responses: [Self.answer]), onDeviceIsAvailable: false)
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.modelName == Self.chosen)
            #expect(result.attempts.map(\.outcome) == ["is not available", "read the request"])
            #expect(onDevice.requests.isEmpty)
            #expect(try await counted() == [Self.chosen])
        }

        /// The on-device model's context is small: a prompt too long for it is an ordinary failure.
        @Test func aPromptTooLongForOnDeviceMovesToTheChosenModel() async throws {
            let tooLong = LanguageModelError.contextSizeExceeded(
                .init(contextSize: 4096, tokenCount: 9000, debugDescription: "Made-up overflow"))
            let parser = parser(
                onDevice: ScriptedLanguageModel([.failure(tooLong)]),
                chosen: ScriptedLanguageModel(responses: [Self.answer]))
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.modelName == Self.chosen)
            #expect(result.attempts.first?.outcome == "could not take this request")
        }

        @Test func eachCallIsCountedUnderItsOwnModel() async throws {
            let parser = parser(
                onDevice: ScriptedLanguageModel([Self.refusal]), chosen: ScriptedLanguageModel(responses: [Self.answer])
            )
            _ = await parser.parse(try request(), chosen: Self.chosen)
            #expect(try await counted() == ["on-device", Self.chosen])
        }

        @Test func aSpentBudgetStopsTheChain() async throws {
            let chosen = ScriptedLanguageModel(responses: [Self.answer])
            let parser = parser(onDevice: ScriptedLanguageModel([Self.refusal]), chosen: chosen, cap: 1)
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(result.parsed == nil)
            #expect(result.failure?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(chosen.requests.isEmpty)
            #expect(try await counted() == ["on-device"])
        }

        @Test func noChoiceAndAFailedOnDeviceAsksForAChoice() async throws {
            let parser = parser(onDevice: ScriptedLanguageModel([Self.refusal]))
            #expect(parser.chain(chosen: nil) == ["on-device"])
            let result = await parser.parse(try request(), chosen: nil)
            #expect(result.parsed == nil)
            #expect(result.failure == "Choose a model for the designer in Settings to read this request.")
            #expect(result.offersModelChoice)
        }

        @Test func aFailedChainNamesEachModel() async throws {
            let parser = parser(
                onDevice: ScriptedLanguageModel([Self.refusal]),
                chosen: ScriptedLanguageModel([.failure(UsageLimit())]))
            let result = await parser.parse(try request(), chosen: Self.chosen)
            #expect(
                result.failure
                    == "No model could read this request: on-device declined to answer; claude-code:made-up has "
                    + "reached its usage limit. Try again, or choose another model in Settings.")
        }

        @Test func pccIsNeverInTheStudiosChain() async throws {
            let parser = parser(onDevice: ScriptedLanguageModel([Self.refusal]))
            #expect(parser.choices == [Self.chosen])
            #expect(parser.chain(chosen: "pcc") == ["on-device"])
            let result = await parser.parse(try request(), chosen: "pcc")
            #expect(result.attempts.map(\.modelName) == ["on-device"])
            #expect(result.failure == "Choose a model for the designer in Settings to read this request.")
        }

        /// Canceling mid-call ends it and asks no other model.
        @Test func aCanceledCallStopsTheChain() async throws {
            let onDevice = ScriptedLanguageModel { _ in
                do { try await Task.sleep(for: .seconds(600)) } catch { return .failure(error) }
                return .text(Self.answer)
            }
            let chosen = ScriptedLanguageModel(responses: [Self.answer])
            let parser = parser(onDevice: onDevice, chosen: chosen)
            let request = try request()
            let call = Task { await parser.parse(request, chosen: Self.chosen) }
            try await Wait.until("the on-device model to be asked") { !onDevice.requests.isEmpty }
            call.cancel()
            let result = try await Wait.value(of: call, "the canceled request to end")
            #expect(result.parsed == nil)
            #expect(result.failure == ConversationText.canceled)
            #expect(chosen.requests.isEmpty)
        }

        /// `AtelierStudio` cannot see the prompt's constants, so its own are held equal here.
        @Test func theStudiosCapsAreThePrompts() {
            #expect(Conversation.maximumRecentTurns == EditParserPrompt.maximumTurns)
            #expect(Conversation.maximumWords == EditParserPrompt.maximumTextLength)
        }
    }
#endif
