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

    /// One layout for `brief` in `room`, which must already be validated. Never throws: a failed call, an answer that
    /// does not decode, or a layout that fails validation yields `layout == nil` and `record.error` set.
    ///
    /// The plan image, the empty room with the brief's kept items, is attached only when `attachPlanImage` is true,
    /// `planImages` is set and the model's capabilities include vision. The report is `RuleCatalog.standard`'s.
    public func generate(room: Room, brief: DesignBrief) async -> GeneratedLayout {
        let startedAt = Date()
        let clock = ContinuousClock()
        let start = clock.now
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
        let response: LanguageModelSession.Response<LayoutProposal>
        do {
            response = try await session.respond(
                to: prompt, generating: LayoutProposal.self,
                contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning))
        } catch {
            record.latencySeconds = seconds(clock.now - start)
            record.error = String(describing: error)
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
            record.error = "The converted layout is invalid: \(error)"
            return GeneratedLayout(layout: nil, report: nil, record: record, droppedItemIDs: converted.droppedItemIDs)
        }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        return GeneratedLayout(
            layout: layout, report: report, record: record, droppedItemIDs: converted.droppedItemIDs)
    }

    private func planImage(room: Room, brief: DesignBrief) -> CGImage? {
        guard attachPlanImage, let planImages, model.capabilities.contains(.vision) else { return nil }
        let kept =
            brief.keptItems.isEmpty
            ? nil
            : Layout(
                id: "kept", roomID: room.id, name: "Kept items",
                items: brief.keptItems.map { item in
                    var kept = item
                    kept.zoneID = nil
                    return kept
                }, zones: [],
                provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0)))
        guard let data = planImages.png(room: room, layout: kept),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
