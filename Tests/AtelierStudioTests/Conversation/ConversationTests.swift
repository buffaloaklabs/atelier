import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The conversation's transcript, its one request at a time and its seeds (decision 1213). Every request here is made
/// up.
struct ConversationTests {
    private func turn(_ words: String, _ answer: ConversationTurn.Answer = .question("Made-up question?"))
        -> ConversationTurn
    {
        ConversationTurn(words: words, answer: answer, modelName: "made-up-model")
    }

    /// Review Focus 5: a request over the cap is refused in words that give its length.
    @Test func aLongRequestMakesNoCall() async throws {
        #expect(Conversation.maximumWords == 500)
        let refusal = try #require(Conversation.refusalBeforeCall(String(repeating: "a", count: 5000)))
        #expect(refusal == "That request is 5000 characters long; ask in 500 or fewer.")
        #expect(Conversation.refusalBeforeCall(String(repeating: "a", count: 500)) == nil)
        #expect(Conversation.refusalBeforeCall(String(repeating: "a", count: 501)) != nil)
        // Whitespace is counted as it is sent, folded.
        #expect(Conversation.refusalBeforeCall("move" + String(repeating: "\n ", count: 400) + "sofa-1") == nil)

        let parser = StandInParser(.edits([.lock(itemID: "sofa-1")], dropped: []))
        let turn = try await parser.run(String(repeating: "a", count: 5000))
        #expect(turn.answer == .refusal(refusal))
        #expect(parser.requests.isEmpty)
    }

    @Test func anEmptyRequestMakesNoCall() async throws {
        #expect(Conversation.refusalBeforeCall("") == Conversation.refusalBeforeCall(" \n\t"))
        let parser = StandInParser(.edits([.lock(itemID: "sofa-1")], dropped: []))
        let turn = try await parser.run(" \n ")
        #expect(turn.answer == .refusal("Type what to change in this layout."))
        #expect(parser.requests.isEmpty)
    }

    @Test func oneRequestAtATime() {
        var conversation = Conversation()
        #expect(!conversation.isBusy)
        let first = conversation.begin()
        #expect(first)
        #expect(conversation.isBusy)
        let second = conversation.begin()
        #expect(!second)
        let turn = turn("Move the made-up sofa")
        conversation.finish(turn)
        #expect(conversation.turns == [turn])
        #expect(!conversation.isBusy)
        let next = conversation.begin()
        #expect(next)
    }

    @Test func seedsAdvancePerScope() {
        var conversation = Conversation()
        let scopes: [AlternativeScope] = [
            .room, .room, .zone(id: "reading"), .item(id: "reading"), .room, .zone(id: "reading"),
        ]
        var seeds: [UInt64] = []
        for scope in scopes { seeds.append(conversation.seed(for: scope)) }
        #expect(seeds == [1, 2, 1, 1, 3, 2])
    }

    @Test func onlySixTurnsAreRecent() {
        var conversation = Conversation()
        for number in 1...8 {
            _ = conversation.begin()
            conversation.finish(turn("Made-up request \(number)"))
        }
        #expect(conversation.turns.count == 8)
        #expect(conversation.recentTurns().map(\.words) == (3...8).map { "Made-up request \($0)" })
    }

    @Test func aSummaryIsOneLine() {
        #expect(turn("a", .question("Which\nchair?")).summary == "Which chair?")
        #expect(turn("a", .refusal("sofa-1 is locked.")).summary == "sofa-1 is locked.")
        #expect(turn("a", .failed("Canceled.")).summary == "Not answered: Canceled.")
    }
}
