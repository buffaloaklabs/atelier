import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The edit parser's one counted call (decision 1204), against `ScriptedLanguageModel` and a counting accounting. Every
/// request here is made up.
struct EditParserTests {
    private struct Spent: Error {}

    /// Counts begun and settled calls by model name; refuses every call when `refuses`.
    private final class Tally: Sendable {
        let state = Locked<(begun: [String], settled: [Bool?])>(([], []))
        let refuses: Bool
        init(refuses: Bool = false) { self.refuses = refuses }
        var begun: [String] { state.withLock { $0.begun } }
        var settled: [Bool?] { state.withLock { $0.settled } }
        var accounting: CallAccounting {
            CallAccounting { model, _ in
                if self.refuses { throw Spent() }
                self.state.withLock { $0.begun.append(model) }
                return { succeeded in self.state.withLock { $0.settled.append(succeeded) } }
            }
        }
    }

    private let input: EditParserInput

    init() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        input = EditParserInput(
            room: try catalog.room("living-rect"), layout: try catalog.layout(room: "living-rect", variant: "good"),
            selectedItemID: "sofa-1", profiles: EditParserPromptTests.profiles, housePieces: [], turns: [],
            words: "Move the made-up sofa a foot toward wall-2")
    }

    private static let moveAnswer =
        #"{"edits": [{"type": "move", "itemID": "sofa-1", "direction": "towardWall", "targetID": "wall-2", "#
        + #""distance": "a foot"}]}"#

    private func parse(_ model: ScriptedLanguageModel, tally: Tally = Tally()) async -> EditParseCallOutcome {
        await EditParser.parse(
            input, model: model, modelName: "made-up-model", billing: .subscription, accounting: tally.accounting)
    }

    @Test func oneCallIsCountedUnderItsModel() async throws {
        let tally = Tally()
        let model = ScriptedLanguageModel(responses: [Self.moveAnswer])
        let outcome = await parse(model, tally: tally)
        #expect(
            outcome.parsed
                == .edits(
                    [.move(itemID: "sofa-1", direction: .towardWall(wallID: "wall-2"), distance: 0.3048)], dropped: []))
        #expect(outcome.counted)
        #expect(outcome.refusal == nil)
        #expect(!outcome.refused)
        #expect(!outcome.hitUsageLimit)
        #expect(outcome.record.model == "made-up-model")
        #expect(outcome.record.path == EditParser.path)
        #expect(EditParser.path == "edit-parser")
        #expect(tally.begun == ["made-up-model"])
        #expect(tally.settled == [true])
        #expect(model.requests.count == 1)
        let request = try #require(model.requests.first)
        #expect(request.instructions == EditParserPrompt.instructions)
        #expect(request.prompt.contains(EditParserPrompt.request(input)))
    }

    @Test func noImageIsAttached() async throws {
        let model = ScriptedLanguageModel(responses: [Self.moveAnswer])
        _ = await parse(model)
        #expect(try #require(model.requests.first).imageCount == 0)
    }

    @Test func anUnreadableAnswerIsAnAnswerFailure() async {
        let tally = Tally()
        let outcome = await parse(ScriptedLanguageModel(responses: ["Made-up prose, not an answer"]), tally: tally)
        #expect(outcome.parsed == nil)
        #expect(outcome.record.failure?.kind == .answer)
        #expect(!outcome.refused)
        // The model did its work, so the call is counted.
        #expect(outcome.counted)
        #expect(tally.settled == [true])
    }

    @Test func anAnswerWithUnknownNamesBecomesAQuestion() async {
        let answer = #"{"edits": [{"type": "remove", "itemID": "made-up-piano-9"}]}"#
        let outcome = await parse(ScriptedLanguageModel(responses: [answer]))
        #expect(
            outcome.parsed
                == .question("I could not find 'made-up-piano-9' in this layout. Which item did you mean?"))
        #expect(outcome.record.failure == nil)
    }

    @Test func aRefusalIsMarkedRefused() async {
        let outcome = await parse(
            ScriptedLanguageModel([
                .failure(LanguageModelError.guardrailViolation(.init(debugDescription: "May contain unsafe content")))
            ]))
        #expect(outcome.parsed == nil)
        #expect(outcome.refused)
        #expect(!outcome.hitUsageLimit)
        #expect(outcome.refusal == nil)
    }

    @Test func aUsageLimitIsMarked() async {
        struct UsageLimit: GenerationFailureClassifying {
            var failureKind: GenerationRecord.Failure.Kind { .limit }
            var rawAnswer: String? { nil }
        }
        let tally = Tally()
        let outcome = await parse(ScriptedLanguageModel([.failure(UsageLimit())]), tally: tally)
        #expect(outcome.parsed == nil)
        #expect(outcome.hitUsageLimit)
        #expect(!outcome.refused)
        // A usage limit releases the reservation (decision 153).
        #expect(!outcome.counted)
        #expect(tally.settled == [nil])
    }

    @Test func aSpentBudgetMakesNoCall() async {
        let model = ScriptedLanguageModel(responses: [Self.moveAnswer])
        let outcome = await parse(model, tally: Tally(refuses: true))
        #expect(outcome.parsed == nil)
        #expect(outcome.refusal?.isEmpty == false)
        #expect(!outcome.counted)
        #expect(model.requests.isEmpty)
    }
}
