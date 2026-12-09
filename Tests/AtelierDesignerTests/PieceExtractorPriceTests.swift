import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// The extraction's price, read again by Core from its quote (decision 435).
struct PieceExtractorPriceTests {
    private static let description = "Made-Up Lounge Chair by Harbor & Pine. Now $1,899.00, was $2,199."

    private func extract(_ answer: String) async -> PieceExtraction {
        let model = ScriptedLanguageModel([.text(answer)])
        return await PieceExtractor.extract(
            description: Self.description, model: model, modelName: "scripted", billing: .subscription,
            accounting: CallAccounting { _, _ in { _ in } })
    }

    @Test func priceIsReadAgainFromItsQuote() async throws {
        let result = await extract(
            #"{"name": "Made-Up Lounge Chair", "price": {"quote": "$1,899.00", "amount": 1899, "currency": "USD"}}"#)
        let price = try #require(result.proposal?.price)
        #expect(price.money == Money(amount: 1899, currency: "USD"))
        #expect(price.quote == "$1,899.00")
    }

    @Test func priceNotInTheTextIsDropped() async throws {
        let result = await extract(
            #"{"name": "Made-Up Lounge Chair", "price": {"quote": "$1,499.00", "amount": 1499, "currency": "USD"}}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.price == nil)
        #expect(proposal.dropped.contains("The price it gave, $1,499.00, is not in the description."))
    }

    @Test func priceThatDisagreesIsDropped() async throws {
        let result = await extract(
            #"{"name": "Made-Up Lounge Chair", "price": {"quote": "$1,899.00", "amount": 1499, "currency": "USD"}}"#)
        let proposal = try #require(result.proposal)
        #expect(proposal.price == nil)
        #expect(proposal.dropped.contains("The price it gave, $1,899.00, does not hold the amount it gave."))
    }
}
