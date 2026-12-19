import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The kind proposer (decision 869), against `ScriptedLanguageModel` and a made-up product.
struct KindProposerTests {
    static func propose(_ model: ScriptedLanguageModel, text: String = "A made-up two-seat settee.") async
        -> KindProposal
    {
        await KindProposer.propose(
            name: "Made-Up Settee", category: "Furniture > Statement Seating", text: text, model: model,
            modelName: "on-device", billing: .onDevice)
    }

    @Test func answerIsAKind() async {
        let proposal = await Self.propose(ScriptedLanguageModel(responses: [#"{"kind": "loveseat"}"#]))
        #expect(proposal.kind == .kind(.loveseat))
        #expect(proposal.errorKind == nil)
    }

    @Test func answerMayBeNotFurniture() async {
        let proposal = await Self.propose(ScriptedLanguageModel(responses: [#"{"kind": "notFurniture"}"#]))
        #expect(proposal.kind == .notFurniture)
    }

    @Test func unknownWordIsAnAnswerFailure() async {
        let proposal = await Self.propose(ScriptedLanguageModel(responses: [#"{"kind": "settee"}"#]))
        #expect(proposal.kind == nil)
        #expect(proposal.errorKind == .answer)
    }

    @Test func aGuardrailViolationIsARefusal() async {
        let proposal = await Self.propose(
            ScriptedLanguageModel([
                .failure(LanguageModelError.guardrailViolation(.init(debugDescription: "May contain unsafe content")))
            ]))
        #expect(proposal.kind == nil)
        #expect(proposal.errorKind == .answer)
        #expect(proposal.refused)
    }

    @Test func aRefusalIsARefusal() async {
        let proposal = await Self.propose(
            ScriptedLanguageModel([
                .failure(LanguageModelError.refusal(.init(explanation: "No.", debugDescription: "refused")))
            ]))
        #expect(proposal.errorKind == .answer)
        #expect(proposal.refused)
    }

    @Test func anInvalidWordOrAThrottleIsNoRefusal() async {
        let word = await Self.propose(ScriptedLanguageModel(responses: [#"{"kind": "settee"}"#]))
        #expect(word.errorKind == .answer)
        #expect(!word.refused)
        let throttle = await Self.propose(
            ScriptedLanguageModel([
                .failure(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "")))
            ]))
        #expect(throttle.errorKind == .rateLimited)
        #expect(!throttle.refused)
    }

    @Test func promptPinsAmericanEnglishAndCutsText() async throws {
        let model = ScriptedLanguageModel(responses: [#"{"kind": "sofa"}"#])
        _ = await Self.propose(model, text: String(repeating: "a", count: 2000))
        #expect(KindProposer.instructions.contains("Write in American English."))
        let request = try #require(model.requests.first)
        #expect(request.prompt.contains(String(repeating: "a", count: 600)))
        #expect(!request.prompt.contains(String(repeating: "a", count: 601)))
        #expect(request.prompt.contains("Category: Furniture > Statement Seating"))
    }
}
