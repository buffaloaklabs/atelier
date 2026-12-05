import AtelierCore
import Foundation
import FoundationModels

/// What one extraction produced.
public struct PieceExtraction: Sendable {
    /// The checked proposal; `nil` when no call was made or the call failed.
    public var proposal: PieceProposal?
    /// The call's record; its failure says why there is no proposal.
    public var record: GenerationRecord
    /// Why no call was made (a spent budget, a description too long or empty); `nil` when it was made.
    public var refusal: String?
    /// Whether the call was counted: it reached the model, or may have.
    public var counted: Bool
}

/// The piece extraction: one counted call that reads a pasted product description into a piece's fields, keeping a
/// dimension only when Core reads it again from the description (decision 309).
///
/// The call goes through `CallAccounting.call` on the path `piece-extraction`, so it is reserved, released and settled
/// by the rule every counted call shares (decisions 69, 70, 72 and 153). A description longer than
/// `maximumDescriptionLength`, or empty once trimmed, makes no call.
public enum PieceExtractor {
    /// The path a piece extraction's record is on.
    public static let path = "piece-extraction"
    /// The longest description sent: 20,000 characters.
    public static let maximumDescriptionLength = 20_000

    /// Reads `description` with `model`. Never throws: a refusal or failure is in the result.
    public static func extract(
        description: String, model: any LanguageModel, modelName: String, billing: Billing,
        accounting: CallAccounting,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
    ) async -> PieceExtraction {
        let empty = GenerationRecord(model: modelName, path: path, startedAt: Date(), latencySeconds: 0)
        if description.count > maximumDescriptionLength {
            return PieceExtraction(
                proposal: nil, record: empty,
                refusal: "The description is \(description.count) characters long; the most sent is "
                    + "\(maximumDescriptionLength).", counted: false)
        }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PieceExtraction(proposal: nil, record: empty, refusal: "The description is empty.", counted: false)
        }
        let call = await accounting.call(
            PieceProposalWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: classifyFailure, path: path, instructions: PiecePrompt.instructions,
            text: PiecePrompt.request(description: description), images: [])
        return PieceExtraction(
            proposal: call.answer?.converted(description: description), record: call.record, refusal: call.refusal,
            counted: call.counted)
    }
}
