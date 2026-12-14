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
