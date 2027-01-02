#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierStudioModels

    /// `StudioInterviewer` (decision 2154) over a scripted model and a ledger in a temporary folder.
    final class StudioInterviewerTests {
        private struct Boom: Error {}
        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "ledger.json") }

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private static func answer(_ question: String) -> String {
            """
            {"action": "ask", "question": "\(question)", "form": "open", "options": [], "styles": [], \
            "furniture": "", "layouts": "", "brief": "", "lasting": "", "suitedStyles": []}
            """
        }

        private func next(_ model: ScriptedLanguageModel, named name: String = "scripted") async throws
            -> InterviewReply
        {
            let interviewer = StudioInterviewer(
                budget: StudioCallBudget(
                    ledgerURL: ledgerURL, launchCap: 10,
                    descriptor: { name in
                        guard name == "scripted" else { throw Boom() }
                        return ModelDescriptor(name: name, billing: .subscription, concurrency: 1, make: { model })
                    }, modelNames: ["scripted"]))
            let room = try FixtureCatalog().room("living-rect")
            return await interviewer.next(InterviewInput(room: room, profiles: []), modelName: name)
        }

        @Test func aStepIsOneCountedCall() async throws {
            let reply = try await next(ScriptedLanguageModel(responses: [Self.answer("Who reads here?")]))
            #expect(reply == .step(.question(InterviewQuestion(text: "Who reads here?", form: .open))))
            #expect(try await BudgetLedger(url: ledgerURL, cap: nil).entries.count == 1)
        }

        @Test func anAnswerThatCannotBeUsedIsAskedForOnceMore() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer(" "), Self.answer("Who reads here?")])
            #expect(
                try await next(model) == .step(.question(InterviewQuestion(text: "Who reads here?", form: .open))))
            #expect(try await BudgetLedger(url: ledgerURL, cap: nil).entries.count == 2)
            let bad = ScriptedLanguageModel(responses: [Self.answer(" "), Self.answer(" "), Self.answer("Late?")])
            guard case .failed = try await next(bad) else {
                Issue.record("Two answers that cannot be used end the step.")
                return
            }
            #expect(bad.requests.count == 2)
        }

        @Test func aModelThatIsGoneSaysSo() async throws {
            let model = ScriptedLanguageModel(responses: [])
            guard case .failed = try await next(model, named: "gone") else {
                Issue.record("A model that cannot be made gives no step.")
                return
            }
            #expect(model.requests.isEmpty)
        }
    }
#endif
