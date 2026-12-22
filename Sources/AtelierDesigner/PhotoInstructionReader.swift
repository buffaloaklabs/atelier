import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import Synchronization

/// What the reader returns: the instruction, the objects to keep and whether a cut-out can carry the instruction out.
public struct PhotoInstructionAnswer: Sendable, Equatable {
    /// The owner's instruction as given, cleaned; else the one the model wrote, cleaned. One line, never empty.
    public var instruction: String
    /// The model's numbers that are among the request's, in ascending order; empty when it named none of them.
    public var keep: [Int]
    /// Whether the instruction asks to remove something on or in front of the product, which a cut-out cannot do.
    public var needsEdit: Bool

    public init(instruction: String, keep: [Int], needsEdit: Bool) {
        self.instruction = instruction
        self.keep = keep
        self.needsEdit = needsEdit
    }
}

/// One reading's result, shaped as `StyleJudgeOutcome` is: the answer, the call's record, and the failure's kind.
public struct PhotoInstructionOutcome: Sendable {
    public var answer: PhotoInstructionAnswer?
    public var record: GenerationRecord
    public var errorKind: JudgeErrorKind?
    /// The failure's message when the call failed.
    public var errorMessage: String?
    /// Why no call was made: the accounting refused it, or the model cannot see.
    public var refusal: String?
    /// Whether the accounting counted the call.
    public var counted: Bool = false
}

/// Reads the owner's instruction for a product photo, or writes one, and names the objects to keep (decision 1333):
/// one call, the photo and the photo marked with each object's number attached, answering `PhotoReadingWire`.
/// Counted by `accounting`, as `StyleJudge` is; the studio counts each call against the launch's budget.
public enum PhotoInstructionReader {
    public static let path = "photo-instruction"

    /// Never throws: a failure is in the outcome's record and `errorKind`. `productName` and `selectionLines` are
    /// cleaned by the caller (decision 1071); `instruction` is the owner's, `nil` or empty for the model to write one.
    public static func read(
        productName: String, kind: String?, selectionLines: [String], numbers: [Int], instruction: String?,
        photo: CGImage, markedPhoto: CGImage, model: any LanguageModel, modelName: String, billing: Billing,
        accounting: CallAccounting = .uncounted,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
    ) async -> PhotoInstructionOutcome {
        // A model that cannot see is never sent an image (decision 1073): refused before any call.
        guard model.capabilities.contains(.vision) else {
            return PhotoInstructionOutcome(
                answer: nil,
                record: GenerationRecord(model: modelName, path: path, startedAt: Date(), latencySeconds: 0),
                errorKind: .setup, refusal: "\(modelName) cannot read images, so it cannot read a photo's instruction.")
        }
        let given = instruction.map(GenerationInput.cleanedInstruction).flatMap { $0.isEmpty ? nil : $0 }
        let caught = Mutex<JudgeErrorKind?>(nil)
        let call = await accounting.call(
            PhotoReadingWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: { error in
                caught.withLock { $0 = JudgeErrorKind.of(error) }
                return classifyFailure?(error)
            },
            path: path, instructions: PhotoInstructionPrompt.instructions,
            text: PhotoInstructionPrompt.text(
                productName: productName, kind: kind, selectionLines: selectionLines, numbers: numbers,
                instruction: given),
            images: [photo, markedPhoto],
            validate: { wire in
                if given == nil, GenerationInput.cleanedInstruction(wire.instruction).isEmpty {
                    return "The answer wrote no instruction."
                }
                return nil
            })
        if let refusal = call.refusal {
            return PhotoInstructionOutcome(
                answer: nil, record: call.record, errorKind: .setup, refusal: refusal, counted: false)
        }
        guard let wire = call.answer else {
            let kind: JudgeErrorKind? = call.record.failure.map { failure in
                if failure.kind == .answer { return .answer }
                if call.hitUsageLimit { return .quotaLimitReached }
                return caught.withLock { $0 } ?? .other
            }
            return PhotoInstructionOutcome(
                answer: nil, record: call.record, errorKind: kind ?? .other,
                errorMessage: call.record.failure?.message, counted: call.counted)
        }
        // Models never measure: the answer's numbers are kept only where Vision gave them.
        let keep = Set(wire.keep).intersection(numbers).sorted()
        return PhotoInstructionOutcome(
            answer: PhotoInstructionAnswer(
                instruction: given ?? GenerationInput.cleanedInstruction(wire.instruction), keep: keep,
                needsEdit: wire.needsEdit),
            record: call.record, errorKind: nil, counted: call.counted)
    }
}
