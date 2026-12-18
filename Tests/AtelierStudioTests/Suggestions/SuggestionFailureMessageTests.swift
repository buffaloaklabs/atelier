import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A failed call's message in the pass log and the pass summary (decision 1110): stand-in seams, no model.
struct SuggestionFailureMessageTests {
    @Test func aFailedKindCallKeepsItsMessageAndASuccessKeepsNone() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let proposer = StandInKindProposer { _, _ in
            KindProposalOutcome(reading: nil, errorKind: .answer, errorMessage: "The answer's kind is rug.")
        }
        let (summary, log) = try await SuggestionIndexPassTests.run(
            SuggestionIndexPassTests.pass(store, judge: SuggestionIndexPassTests.Recorder().judge(), proposer: proposer)
        )
        let ended = try log.calls().filter { $0.phase == .ended }
        let failed = try #require(ended.first { $0.role == .kind })
        #expect(failed.errorKind == .answer)
        #expect(failed.errorMessage == "The answer's kind is rug.")
        #expect(ended.filter { $0.role == .judge }.allSatisfy { $0.errorMessage == nil })
        #expect(summary.failureMessages == ["The answer's kind is rug.": 1])
        #expect(try log.failureMessages() == ["The answer's kind is rug.": 1])
    }

    @Test func aLineWrittenBeforeTheFieldStillReads() throws {
        let json = """
            {"schemaVersion":1,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","phase":"ended","productID":"p","role":"kind",\
            "model":"m","startedAt":"2026-12-18T10:00:00.000Z","errorKind":"answer"}
            """
        let line = try ContractCoding.decoder.decode(SuggestionCallLine.self, from: Data(json.utf8))
        #expect(line.errorKind == .answer)
        #expect(line.errorMessage == nil)
    }

    @Test func aMessageIsCutAndNeverHoldsAKey() {
        let long = String(repeating: "word ", count: 300)
        #expect(SuggestionCallLine.cleaned(long)?.count == SuggestionCallLine.maximumMessageLength)
        let blob = String(repeating: "A", count: 40)
        let dirty = "Request failed: Authorization: Bearer abcdefgh12345678 api_key=sk-live-ABCDEFGH12345 \(blob)"
        let clean = SuggestionCallLine.cleaned(dirty) ?? ""
        #expect(!clean.contains("abcdefgh12345678"))
        #expect(!clean.contains("ABCDEFGH12345"))
        #expect(!clean.contains(String(repeating: "A", count: 40)))
        #expect(clean.contains("Request failed"))
        #expect(SuggestionCallLine.cleaned("  \n ") == nil)
    }

    @Test func topMessagesAreByCountThenText() {
        let top = SuggestionPassLog.topMessages(["b": 2, "a": 2, "c": 5, "d": 1], limit: 3)
        #expect(top.map(\.message) == ["c", "a", "b"])
        #expect(top.map(\.count) == [5, 2, 2])
    }
}
