import AtelierCore
import Foundation
import Synchronization

/// A made-up generator for tests and screenshots (decision 443): no service is reached.
public final class StandInGenerator: ModelGenerating {
    public enum Mode: Sendable {
        /// Every generation finishes with a copy of `model`, a GLB.
        case done(model: URL)
        /// Every generation runs and never finishes, until the task is canceled.
        case running
        /// Every generation ends without a model.
        case failing
        /// The service refuses every request.
        case rejecting
        /// The service is busy with another task and refuses every request (decision 1341).
        case busy
        /// Every create request's answer is lost, so whether it was accepted is unknown (decision 453).
        case losingAnswer
        /// Every task is accepted and waiting for it times out, so it stays pending (decision 453).
        case timingOut
    }

    public let service = "tripo"
    public let mode: Mode
    private let counts = Mutex((submits: 0, waits: 0))

    public init(_ mode: Mode) {
        self.mode = mode
    }

    public var submitCount: Int { counts.withLock { $0.submits } }
    public var waitCount: Int { counts.withLock { $0.waits } }
    /// Submits and waits together.
    public var callCount: Int { counts.withLock { $0.submits + $0.waits } }

    public func estimate(_ options: GenerationOptions) -> Money {
        Money(
            amount: options.textureQuality == .detailed ? Decimal(string: "0.40")! : Decimal(string: "0.30")!,
            currency: "USD")
    }

    public func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
        counts.withLock { $0.submits += 1 }
        if case .rejecting = mode { throw .rejected(code: 2010, message: "made-up refusal") }
        if case .busy = mode { throw .busy }
        if case .losingAnswer = mode { throw .outcomeUnknown("made-up dropped connection") }
        return SubmittedGeneration(
            taskID: "made-up-task-\(UUID().uuidString.prefix(8).lowercased())", submittedAt: Date())
    }

    public func wait(
        for task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel {
        counts.withLock { $0.waits += 1 }
        switch mode {
        case .done(let model):
            progress(GenerationProgress(fraction: 0.4, status: "running"))
            let file = folder.appending(path: "tripo.glb")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: model, to: file)
            } catch {
                throw .downloadFailed(error.localizedDescription)
            }
            progress(GenerationProgress(fraction: 1, status: "success"))
            return GeneratedModel(
                file: file, taskID: task.taskID, cost: estimate(GenerationOptions()), frontTurnDegrees: 270)
        case .running:
            progress(GenerationProgress(fraction: 0.4, status: "running"))
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
            throw .canceled
        case .failing: throw .ended(status: "failed")
        case .busy: throw .busy
        case .rejecting: throw .rejected(code: 2010, message: "made-up refusal")
        case .losingAnswer: throw .outcomeUnknown("made-up dropped connection")
        case .timingOut: throw .timedOut
        }
    }
}
