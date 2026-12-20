import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// `PieceExtractor`: one counted call that reads a pasted product description into a piece's fields, keeping a
/// dimension only when Core reads it again from the description (decision 309).
struct PieceExtractorTests {
    private struct Boom: Error {}

    /// Counts begun and settled calls, as the critique tests do.
    private final class Tally: Sendable {
        let state = Locked<(begun: Int, settled: [Bool?])>((0, []))
        var settled: [Bool?] { state.withLock { $0.settled } }
        var begun: Int { state.withLock { $0.begun } }
        var accounting: CallAccounting {
            CallAccounting { _, _ in
                self.state.withLock { $0.begun += 1 }
                return { succeeded in self.state.withLock { $0.settled.append(succeeded) } }
            }
        }
    }

    private static let loveseat =
        "Harbor Loveseat by Made-up Maker. Dimensions: 64\"W x 36\"D x 33\"H. "
        + "https://example.com/pieces/harbor-loveseat"

    private func extract(
        _ description: String, answer: String, tally: Tally = Tally()
    ) async -> (PieceExtraction, ScriptedLanguageModel) {
        let model = ScriptedLanguageModel([.text(answer)])
        let result = await PieceExtractor.extract(
            description: description, model: model, modelName: "scripted", billing: .subscription,
            accounting: tally.accounting)
        return (result, model)
    }

    /// An answer with only `width` given as quoted.
    private func widthOnly(_ quote: String, value: Double, unit: String) -> String {
        let escaped = quote.replacingOccurrences(of: "\"", with: "\\\"")
        return
            #"{"name": "Harbor Loveseat", "width": {"quote": "\#(escaped)", "value": \#(value), "unit": "\#(unit)"}}"#
    }

    @Test func aDescriptionBecomesAProposal() async throws {
        let tally = Tally()
        let (result, model) = await extract(
            Self.loveseat,
            answer: """
                {"name": "Harbor Loveseat", "maker": "Made-up Maker", "kind": "loveseat",
                 "width": {"quote": "64\\"W", "value": 64, "unit": "in"},
                 "depth": {"quote": "36\\"D", "value": 36, "unit": "in"},
                 "height": {"quote": "33\\"H", "value": 33, "unit": "in"},
                 "productURL": "https://example.com/pieces/harbor-loveseat"}
                """, tally: tally)
        let proposal = try #require(result.proposal)
        #expect(abs((proposal.width?.meters ?? 0) - 1.6256) < 1e-9)
        #expect(abs((proposal.depth?.meters ?? 0) - 0.9144) < 1e-9)
        #expect(abs((proposal.height?.meters ?? 0) - 0.8382) < 1e-9)
        #expect(proposal.kind == .loveseat)
        #expect(proposal.name == "Harbor Loveseat" && proposal.maker == "Made-up Maker")
        #expect(proposal.productURL == "https://example.com/pieces/harbor-loveseat")
        #expect(proposal.dropped.isEmpty)
        #expect(result.counted && tally.settled == [true])
        #expect(result.record.path == "piece-extraction")
        #expect(model.requests.count == 1)
        #expect(model.requests.first?.prompt.contains(Self.loveseat) == true)
    }

    @Test func aDimensionWhoseQuoteIsNotInTheDescriptionIsDropped() async throws {
        let (result, _) = await extract(Self.loveseat, answer: widthOnly("66\"W", value: 66, unit: "in"))
        let proposal = try #require(result.proposal)
        #expect(proposal.width == nil)
        #expect(proposal.dropped.count == 1 && proposal.dropped[0].contains("width"))
    }

    @Test func aQuoteThatDoesNotHoldTheValueIsDropped() async throws {
        let (result, _) = await extract(Self.loveseat, answer: widthOnly("64\"W", value: 46, unit: "in"))
        let proposal = try #require(result.proposal)
        #expect(proposal.width == nil && proposal.dropped.count == 1)
    }

    @Test func aUnitThatDisagreesWithTheQuoteIsDropped() async throws {
        let (result, _) = await extract(Self.loveseat, answer: widthOnly("64\"W", value: 64, unit: "cm"))
        let proposal = try #require(result.proposal)
        #expect(proposal.width == nil && proposal.dropped.count == 1)
    }

    @Test func aDimensionUnderTheWrongLetterIsDropped() async throws {
        let (result, _) = await extract(Self.loveseat, answer: widthOnly("36\"D", value: 36, unit: "in"))
        let proposal = try #require(result.proposal)
        #expect(proposal.width == nil)
        #expect(proposal.dropped.first?.contains("another dimension") == true)
    }

    /// A page that labels each length in parentheses, with "L" for a bed's depth (decision 1171).
    @Test func lettersInParenthesesAndLForLengthAreRead() async throws {
        let description = "Made-up Platform Bed. Dimensions: 63.9″ (W) x 84.3″ (L) x 12.3″ (H)."
        let (result, _) = await extract(
            description,
            answer: """
                {"width": {"quote": "63.9″ (W)", "value": 63.9, "unit": "in"},
                 "depth": {"quote": "84.3″ (L)", "value": 84.3, "unit": "in"},
                 "height": {"quote": "12.3″ (H)", "value": 12.3, "unit": "in"}}
                """)
        let proposal = try #require(result.proposal)
        #expect(abs((proposal.width?.meters ?? 0) - 1.62306) < 1e-9)
        #expect(abs((proposal.depth?.meters ?? 0) - 2.14122) < 1e-9)
        #expect(abs((proposal.height?.meters ?? 0) - 0.31242) < 1e-9)
        #expect(proposal.dropped.isEmpty, "\(proposal.dropped)")
        // "L" confirms a width too, as a sofa's length, but never a height.
        let (sofa, _) = await extract(
            "Made-up Sofa, 84\" L.", answer: widthOnly("84\" L", value: 84, unit: "in"))
        #expect(abs((try #require(sofa.proposal).width?.meters ?? 0) - 2.1336) < 1e-9)
        let (tall, _) = await extract(
            "Made-up Sofa, 84\" L.", answer: #"{"height": {"quote": "84\" L", "value": 84, "unit": "in"}}"#)
        #expect(try #require(tall.proposal).height == nil)
    }

    @Test func aQuoteInsideALongerNumberIsDropped() async throws {
        let description = "Harbor Sofa, SKU 8412. Width 2.13 m."
        let (result, _) = await extract(description, answer: widthOnly("84", value: 84, unit: "in"))
        let proposal = try #require(result.proposal)
        #expect(proposal.width == nil && proposal.dropped.count == 1)
    }

    @Test func aRunOfDimensionsTakesItsTrailingUnit() async throws {
        let description = "Harbor Sofa. Overall: 84 x 37 x 33 in."
        let (result, _) = await extract(description, answer: widthOnly("84", value: 84, unit: "in"))
        let proposal = try #require(result.proposal)
        #expect(abs((proposal.width?.meters ?? 0) - 2.1336) < 1e-9)
        // The run states inches, so centimeters are not taken.
        let (other, _) = await extract(description, answer: widthOnly("84", value: 84, unit: "cm"))
        #expect(try #require(other.proposal).width == nil)
    }

    @Test func centimetersAreRead() async throws {
        let (result, _) = await extract(
            "Harbor Loveseat, width 163 cm, depth 91,4 cm.",
            answer: """
                {"width": {"quote": "163 cm", "value": 163, "unit": "cm"},
                 "depth": {"quote": "91,4 cm", "value": 91.4, "unit": "cm"}}
                """)
        let proposal = try #require(result.proposal)
        #expect(abs((proposal.width?.meters ?? 0) - 1.63) < 1e-9)
        #expect(abs((proposal.depth?.meters ?? 0) - 0.914) < 1e-9)
    }

    @Test func aFractionIsLeftToTheOwner() async throws {
        let (result, _) = await extract(
            "Harbor Loveseat, 33 1/2\"H.", answer: #"{"height": {"quote": "33 1/2\"H", "value": 33.5, "unit": "in"}}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.height == nil && proposal.dropped.first?.contains("fraction") == true)
    }

    @Test func anUnknownKindIsDropped() async throws {
        let (result, _) = await extract(Self.loveseat, answer: #"{"name": "Harbor Loveseat", "kind": "settee"}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.kind == nil && proposal.dropped.count == 1)
    }

    @Test func aURLNotInTheDescriptionIsDropped() async throws {
        let (result, _) = await extract(
            Self.loveseat, answer: #"{"productURL": "https://example.com/pieces/other"}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.productURL == nil && proposal.dropped.count == 1)
    }

    @Test func aTooLongDescriptionMakesNoCall() async throws {
        let tally = Tally()
        let (result, model) = await extract(String(repeating: "a", count: 20_001), answer: "{}", tally: tally)
        #expect(result.proposal == nil && result.refusal != nil && !result.counted)
        #expect(model.requests.isEmpty && tally.begun == 0)
        let (empty, emptyModel) = await extract("  \n ", answer: "{}", tally: tally)
        #expect(empty.refusal != nil && emptyModel.requests.isEmpty && tally.begun == 0)
    }

    @Test func aFailedCallIsCountedAsFailed() async throws {
        let tally = Tally()
        let model = ScriptedLanguageModel([.failure(Boom())])
        let result = await PieceExtractor.extract(
            description: Self.loveseat, model: model, modelName: "scripted", billing: .subscription,
            accounting: tally.accounting, classifyFailure: { _ in .transport })
        #expect(result.proposal == nil && result.counted)
        #expect(tally.settled == [false])
        #expect(result.record.failure?.kind == .transport)
    }

    @Test func theInstructionsAskForAmericanEnglishAndExactQuotes() async throws {
        let (_, model) = await extract(Self.loveseat, answer: "{}")
        let instructions = try #require(model.requests.first).instructions
        #expect(instructions.contains("American English"))
        #expect(instructions.contains("exactly as the description writes it"))
    }

    /// Notes holding a number are left out, since no number on screen comes from a model (the review's M7).
    @Test func notesWithANumberAreDropped() async throws {
        let (result, _) = await extract(
            Self.loveseat, answer: #"{"name": "Harbor Loveseat", "notes": "Seat height 18 inches."}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.notes == nil && proposal.dropped.count == 1)
        let (plain, _) = await extract(
            Self.loveseat, answer: #"{"name": "Harbor Loveseat", "notes": "Performance fabric in oat."}"#)
        #expect(try #require(plain.proposal).notes == "Performance fabric in oat.")
    }
}
