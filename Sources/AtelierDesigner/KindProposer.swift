import AtelierCore
import Foundation
import FoundationModels
import Synchronization

/// A product's kind as the proposer answered it: a furniture kind, or not furniture.
public enum ProposedKind: Sendable, Equatable {
    case kind(FurnitureKind)
    case notFurniture
}

/// One proposal's result.
public struct KindProposal: Sendable {
    public var kind: ProposedKind?
    public var record: GenerationRecord
    public var errorKind: JudgeErrorKind?
    /// The failure's message when the call failed (decision 1110).
    public var errorMessage: String?
    /// Whether the model declined to answer, a refusal or a guardrail violation (`JudgeErrorKind.isRefusal`): the
    /// pass then asks its next fallback kind model, else the keyword table (decisions 1120 and 1121).
    public var refused: Bool = false
}

/// Proposes a kind for a product whose category the source's table does not map (the suggestions design, 5.2;
/// decision 869): one uncounted call, on the on-device model by default, answering `KindProposalWire`. The name,
/// category and the description cut to `maximumTextLength` characters are sent; the answer is a word from a closed
/// list, never a number, and it is stored as proposed. A pass counts its calls as one ledger entry (decision 781).
public enum KindProposer {
    public static let path = "kind-proposal"
    public static let maximumTextLength = 600

    public static let instructions = """
        You name what one product from a home store's feed is, for a room planning app. Answer with exactly one of \
        the listed furniture kinds, the one a shopper would file it under, or notFurniture when it is not furniture, \
        lighting, a rug or a plant. Answer in the requested structure only. Write in American English.
        """

    /// The request for one product.
    public static func request(name: String, category: String?, text: String) -> String {
        [
            "Kinds: \(FurnitureKind.allCases.map(\.rawValue).joined(separator: ", ")), or notFurniture.",
            "",
            "Product:",
            "Name: \(name)",
            "Category: \(category ?? "none given")",
            "Description: \(String(text.prefix(maximumTextLength)))",
        ].joined(separator: "\n")
    }

    /// Never throws: a failure is in the result's record and `errorKind`.
    public static func propose(
        name: String, category: String?, text: String, model: any LanguageModel, modelName: String, billing: Billing
    ) async -> KindProposal {
        let caught = Mutex<JudgeErrorKind?>(nil)
        let refused = Mutex(false)
        let call = await CallAccounting.uncounted.call(
            KindProposalWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: { error in
                caught.withLock { $0 = JudgeErrorKind.of(error) }
                refused.withLock { $0 = JudgeErrorKind.isRefusal(error) }
                return nil
            },
            path: path, instructions: instructions, text: request(name: name, category: category, text: text),
            images: [],
            validate: { wire in
                wire.kind == StyleJudgment.notFurnitureWord || FurnitureKind(rawValue: wire.kind) != nil
                    ? nil : "The answer's kind is \(wire.kind), which is not one of the listed words."
            })
        guard let wire = call.answer else {
            let kind: JudgeErrorKind =
                call.record.failure.map { $0.kind == .answer ? .answer : caught.withLock { $0 } ?? .other } ?? .other
            return KindProposal(
                kind: nil, record: call.record, errorKind: kind, errorMessage: call.record.failure?.message,
                refused: refused.withLock { $0 })
        }
        if wire.kind == StyleJudgment.notFurnitureWord {
            return KindProposal(kind: .notFurniture, record: call.record, errorKind: nil)
        }
        guard let kind = FurnitureKind(rawValue: wire.kind) else {
            return KindProposal(
                kind: nil, record: call.record, errorKind: .answer,
                errorMessage: "The answer's kind is \(wire.kind), which is not a furniture kind.")
        }
        return KindProposal(kind: .kind(kind), record: call.record, errorKind: nil)
    }
}
