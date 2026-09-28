import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import ImageIO

/// Draws a room's plan as a PNG for a model to look at. The plan renderer provides the real one; tests use fakes.
public protocol PlanImageProviding: Sendable {
    /// The plan of `room` with `layout`'s items drawn in, or the empty room when `layout` is nil; nil when it cannot
    /// be drawn.
    func png(room: Room, layout: Layout?) -> Data?
}

/// Asks a model for a complete layout with coordinates, converts it, and scores it with the design rules (spec
/// section 8, the direct path).
public struct DirectLayoutGenerator: Sendable {
    public var modelName: String
    public var model: any LanguageModel
    public var reasoning: ContextOptions.ReasoningLevel?
    /// Whether to attach the plan image when the model can see images and `planImages` is set.
    public var attachPlanImage: Bool
    /// Draws the plan image; nil attaches none.
    public var planImages: (any PlanImageProviding)?

    public init(
        modelName: String,
        model: any LanguageModel,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil
    ) {
        self.modelName = modelName
        self.model = model
        self.reasoning = reasoning
        self.attachPlanImage = attachPlanImage
        self.planImages = planImages
    }

    /// A generator for the model `descriptor` makes, named by the descriptor. Throws what making the model throws.
    public init(
        descriptor: ModelDescriptor,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil
    ) throws {
        self.init(
            modelName: descriptor.name, model: try descriptor.make(), reasoning: reasoning,
            attachPlanImage: attachPlanImage, planImages: planImages)
    }

    /// One layout for `brief` in `room`, which must already be validated. Never throws: a call that fails, an answer
    /// that does not decode, and a layout that fails validation each yield `layout == nil` with `record.failure` set,
    /// as a `transport` or an `answer` failure (see `failure(for:)`). `record.rawJSON` keeps the answer's text even
    /// when it does not decode. `record.latencySeconds` covers the model call only.
    ///
    /// The plan image, the empty room with the brief's kept items, is attached only when `attachPlanImage` is true,
    /// `planImages` is set and the model's capabilities include vision. The report is `RuleCatalog.standard`'s.
    public func generate(room: Room, brief: DesignBrief) async -> GeneratedLayout {
        let startedAt = Date()
        let (instructions, text) = DirectLayoutPrompt.build(room: room, brief: brief)
        let image = planImage(room: room, brief: brief)
        let prompt = Prompt {
            if let image {
                text + "\n\nThe attached image is the plan above, seen from above, with the same IDs."
                Attachment(image)
            } else {
                text
            }
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        var record = GenerationRecord(model: modelName, path: "direct", startedAt: startedAt, latencySeconds: 0)
        let clock = ContinuousClock()
        let start = clock.now
        let response: LanguageModelSession.Response<LayoutProposal>
        do {
            response = try await session.respond(
                to: prompt, generating: LayoutProposal.self,
                contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning))
        } catch {
            record.latencySeconds = seconds(clock.now - start)
            let (failure, raw) = Self.failure(for: error)
            record.failure = failure
            record.rawJSON = raw ?? Self.lastResponse(in: session) ?? ""
            return GeneratedLayout(layout: nil, report: nil, record: record)
        }
        record.latencySeconds = seconds(clock.now - start)
        record.inputTokens = response.usage.input.totalTokenCount
        record.cachedInputTokens = response.usage.input.cachedTokenCount
        record.outputTokens = response.usage.output.totalTokenCount
        record.reasoningTokens = response.usage.output.reasoningTokenCount
        record.rawJSON = response.rawContent.jsonString

        let converted = response.content.converted(
            for: room, brief: brief,
            provenance: LayoutProvenance(path: .direct, model: modelName, createdAt: startedAt))
        record.issues = converted.issues
        let layout: Layout
        do {
            layout = try converted.layout.validated(in: room)
        } catch {
            record.failure = GenerationRecord.Failure(
                kind: .answer, message: "The converted layout is invalid: \(error)")
            return GeneratedLayout(layout: nil, report: nil, record: record, droppedItemIDs: converted.droppedItemIDs)
        }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        return GeneratedLayout(
            layout: layout, report: report, record: record, droppedItemIDs: converted.droppedItemIDs)
    }

    /// How a failed call is classified, and the raw answer the error carries, if any.
    ///
    /// An answer that is not JSON or does not decode, a refusal and a guardrail violation are `answer` failures; an
    /// error that conforms to `GenerationFailureClassifying` says its own kind; everything else, cancellation
    /// included, is a `transport` failure.
    static func failure(for error: any Error) -> (GenerationRecord.Failure, raw: String?) {
        let message = String(describing: error)
        if let parsing = error as? GeneratedContent.ParsingError {
            return (GenerationRecord.Failure(kind: .answer, message: message), parsing.rawContent)
        }
        if let classified = error as? any GenerationFailureClassifying {
            return (GenerationRecord.Failure(kind: classified.failureKind, message: message), classified.rawAnswer)
        }
        if let generation = error as? LanguageModelSession.GenerationError {
            switch generation {
            case .decodingFailure, .refusal, .guardrailViolation:
                return (GenerationRecord.Failure(kind: .answer, message: message), nil)
            default:
                break
            }
        }
        return (GenerationRecord.Failure(kind: .transport, message: message), nil)
    }

    /// The text of the session's last response, which holds an answer that arrived but did not decode.
    private static func lastResponse(in session: LanguageModelSession) -> String? {
        for entry in session.transcript.reversed() {
            guard case .response(let response) = entry else { continue }
            let text = response.segments.compactMap { segment -> String? in
                switch segment {
                case .text(let text): text.content
                case .structure(let structure): structure.content.jsonString
                default: nil
                }
            }
            return text.joined(separator: "\n")
        }
        return nil
    }

    private func planImage(room: Room, brief: DesignBrief) -> CGImage? {
        guard attachPlanImage, let planImages, model.capabilities.contains(.vision) else { return nil }
        let kept = brief.keptItems.isEmpty ? nil : brief.keptItemsLayout(in: room)
        guard let data = planImages.png(room: room, layout: kept),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
