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
    /// The provider's own failure classifier, consulted before the general rules.
    public var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?
    /// The design playbook whose selection and profile go into the prompt (`PlaybookSection`); `nil` sends the prompt
    /// as it was before the playbook existed.
    public var playbook: Playbook?
    /// Whether to ask the model for window coverings (`CoveringsPromptSection`).
    public var coverings: Bool
    /// Whether to ask the model for wall and floor finishes, in `AppearancePromptSection.proposalSection(room:selection:)`
    /// (decision 1267). The prompt then carries the room's appearance too, from `appearance` or, without it, made from
    /// the room (decision 1268).
    public var finishes: Bool
    /// By kept item ID, its piece's style in words, which the prompt lists (decision 1065); empty by default.
    public var keptPieces: [String: KeptPieceStyle] = [:]
    /// The room's appearance in words, which the prompt carries (decision 1265); `nil`, the default, adds nothing
    /// unless `finishes` is asked for.
    public var appearance: AppearanceNotes?

    public init(
        modelName: String,
        model: any LanguageModel,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        playbook: Playbook? = nil,
        coverings askForCoverings: Bool = false,
        finishes askForFinishes: Bool = false
    ) {
        self.modelName = modelName
        self.model = model
        self.reasoning = reasoning
        self.attachPlanImage = attachPlanImage
        self.planImages = planImages
        self.playbook = playbook
        coverings = askForCoverings
        finishes = askForFinishes
    }

    /// A generator for the model `descriptor` makes, named by the descriptor. Throws what making the model throws.
    public init(
        descriptor: ModelDescriptor,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        playbook: Playbook? = nil,
        coverings: Bool = false,
        finishes askForFinishes: Bool = false
    ) throws {
        self.init(
            modelName: descriptor.name, model: try descriptor.make(), reasoning: reasoning,
            attachPlanImage: attachPlanImage, planImages: planImages, playbook: playbook, coverings: coverings,
            finishes: askForFinishes)
        classifyFailure = descriptor.classifyFailure
    }

    /// One layout for `brief` in `room`, which must already be validated. Never throws: a call that fails, an answer
    /// that does not decode or places no items of its own, and a layout that fails validation each yield
    /// `layout == nil` with `record.failure` set, as an `answer`, `setup` or `transport` failure (see `failure(for:)`
    /// and the descriptor's `classifyFailure`). `record.rawJSON` keeps the answer's text even
    /// when it does not decode. `record.latencySeconds` covers the model call only.
    ///
    /// The plan image, the empty room with the brief's kept items, is attached only when `attachPlanImage` is true,
    /// `planImages` is set and the model's capabilities include vision. The report is `RuleCatalog.standard`'s.
    ///
    /// With a `playbook`, the prompt carries its selection for the brief's room type and the profile `brief.profileID`
    /// names; the layout's provenance names that profile and its report is evaluated under it, so it carries the
    /// profile's deferrals. A `profileID` that names no profile of the playbook, or any `profileID` with no playbook, is a
    /// `setup` failure made before any call (`Failure.beforeModelCall`).
    public func generate(room: Room, brief: DesignBrief) async -> GeneratedLayout {
        let startedAt = Date()
        var record = GenerationRecord(model: modelName, path: "direct", startedAt: startedAt, latencySeconds: 0)
        let (profile, refusal) = Self.profile(for: brief, playbook: playbook)
        if let refusal {
            record.failure = refusal
            return GeneratedLayout(layout: nil, report: nil, record: record)
        }
        let (instructions, text) = DirectLayoutPrompt.build(
            room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
            keptPieces: keptPieces, appearance: appearance)
        let image = planImage(room: room, brief: brief)
        let prompt = Prompt {
            if let image {
                text + "\n\n" + DirectLayoutPrompt.imageNote
                Attachment(image)
            } else {
                text
            }
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        let provenance = LayoutProvenance(
            path: .direct, model: modelName, createdAt: startedAt, profileID: profile?.id)
        func converted<Answer: LayoutAnswer>(_ type: Answer.Type) async -> ConvertedLayout? {
            await respond(type, to: prompt, in: session, record: &record)?.content
                .convertedLayout(for: room, brief: brief, provenance: provenance)
        }
        guard
            let converted = await converted(DirectLayoutPrompt.answerType(coverings: coverings, finishes: finishes))
        else {
            return GeneratedLayout(layout: nil, report: nil, record: record)
        }
        record.issues = converted.issues
        guard converted.layout.items.contains(where: { $0.placedBy != .user }) else {
            record.failure = GenerationRecord.Failure(
                kind: .answer, message: "The answer placed no items of its own that could be used.")
            return GeneratedLayout(layout: nil, report: nil, record: record, droppedItemIDs: converted.droppedItemIDs)
        }
        let layout: Layout
        do {
            layout = try converted.layout.validated(in: room)
        } catch {
            record.failure = GenerationRecord.Failure(
                kind: .answer, message: "The converted layout is invalid: \(error)")
            return GeneratedLayout(layout: nil, report: nil, record: record, droppedItemIDs: converted.droppedItemIDs)
        }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile)
        return GeneratedLayout(
            layout: layout, report: report, record: record, droppedItemIDs: converted.droppedItemIDs)
    }

    /// The profile `brief.profileID` names in `playbook`, `nil` when it names none, or a `setup` failure made before
    /// any call when it names one that `playbook` does not hold, or there is no playbook to find it in.
    static func profile(
        for brief: DesignBrief, playbook: Playbook?
    ) -> (profile: DesignProfile?, failure: GenerationRecord.Failure?) {
        guard let id = brief.profileID else { return (nil, nil) }
        guard let playbook else {
            return (
                nil,
                GenerationRecord.Failure(
                    kind: .setup, message: "The brief names profile '\(id)', but no playbook was given to find it in.",
                    beforeModelCall: true)
            )
        }
        if let found = playbook.profile(id: id) { return (found, nil) }
        let known = playbook.profiles.map(\.id).joined(separator: ", ")
        return (
            nil,
            GenerationRecord.Failure(
                kind: .setup,
                message:
                    "The brief names profile '\(id)', which the playbook does not hold; its profiles are \(known).",
                beforeModelCall: true)
        )
    }

    /// How a failed call is classified (see `GenerationRecord.Failure.Kind`), and the raw answer the error carries, if
    /// any. Every case of `LanguageModelError`, `PrivateCloudComputeLanguageModel.Error`, `LanguageModelSession.Error`,
    /// `SystemLanguageModel.Error` and the deprecated `LanguageModelSession.GenerationError` is handled by name; an error conforming to `GenerationFailureClassifying`
    /// says its own kind; anything else, cancellation included, is `transport`.
    public static func failure(for error: any Error) -> (GenerationRecord.Failure, raw: String?) {
        let message = String(describing: error)
        func failure(_ kind: GenerationRecord.Failure.Kind, raw: String? = nil) -> (GenerationRecord.Failure, String?) {
            (GenerationRecord.Failure(kind: kind, message: message), raw)
        }
        switch error {
        case let parsing as GeneratedContent.ParsingError:
            return failure(.answer, raw: parsing.rawContent)
        case let classified as any GenerationFailureClassifying:
            return (
                GenerationRecord.Failure(
                    kind: classified.failureKind, message: message, beforeModelCall: classified.precedesModelCall),
                classified.rawAnswer
            )
        case let current as LanguageModelError:
            return failure(kind(of: current))
        case let privateCloud as PrivateCloudComputeLanguageModel.Error:
            switch privateCloud {
            case .networkFailure, .quotaLimitReached, .serviceUnavailable: return failure(.transport)
            @unknown default: return failure(.transport)
            }
        case let session as LanguageModelSession.Error:
            switch session {
            case .concurrentRequests: return failure(.transport)
            // The harness changed the transcript mid-response: a bug that will recur.
            case .transcriptMutationWhileResponding: return failure(.setup)
            @unknown default: return failure(.transport)
            }
        case let system as SystemLanguageModel.Error:
            switch system {
            case .assetsUnavailable: return failure(.transport)
            @unknown default: return failure(.transport)
            }
        default:
            return failure(deprecatedKind(of: error) ?? .transport)
        }
    }

    private static func kind(of error: LanguageModelError) -> GenerationRecord.Failure.Kind {
        switch error {
        case .refusal, .guardrailViolation: .answer
        case .contextSizeExceeded, .unsupportedCapability, .unsupportedTranscriptContent, .unsupportedGenerationGuide,
            .unsupportedLanguageOrLocale:
            .setup
        case .rateLimited, .timeout: .transport
        @unknown default: .transport
        }
    }

    /// The kind of an error of the deprecated `LanguageModelSession.GenerationError`, or nil for any other error.
    ///
    /// macOS 27 deprecates the type in favor of `LanguageModelError`, but models built against the macOS 26 SDK, and any
    /// executor that still throws it, keep throwing it, so it is still matched case by case. Matching a deprecated type
    /// is deliberate here, so this one function ignores the deprecation warnings.
    @diagnose(DeprecatedDeclaration, as: ignored)
    private static func deprecatedKind(of error: any Error) -> GenerationRecord.Failure.Kind? {
        guard let error = error as? LanguageModelSession.GenerationError else { return nil }
        switch error {
        case .decodingFailure, .refusal, .guardrailViolation: return .answer
        case .exceededContextWindowSize, .unsupportedGuide, .unsupportedLanguageOrLocale: return .setup
        case .rateLimited, .concurrentRequests, .assetsUnavailable: return .transport
        @unknown default: return .transport
        }
    }

    /// The text of the session's last response, which holds an answer that arrived but did not decode.
    static func lastResponse(in session: LanguageModelSession) -> String? {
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
        Self.planImage(
            room: room, brief: brief, attach: attachPlanImage, planImages: planImages,
            canSee: model.capabilities.contains(.vision))
    }

    /// The plan of the empty room with the brief's kept items, when `attach` is true, `planImages` is set and the model
    /// `canSee`.
    static func planImage(
        room: Room, brief: DesignBrief, attach: Bool, planImages: (any PlanImageProviding)?, canSee: Bool
    ) -> CGImage? {
        guard attach, let planImages, canSee else { return nil }
        let kept = brief.keptItems.isEmpty ? nil : brief.keptItemsLayout(in: room)
        guard let data = planImages.png(room: room, layout: kept),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func respond<Answer: Generable>(
        _ type: Answer.Type, to prompt: Prompt, in session: LanguageModelSession, record: inout GenerationRecord
    ) async -> LanguageModelSession.Response<Answer>? {
        let clock = ContinuousClock()
        let start = clock.now
        let response: LanguageModelSession.Response<Answer>
        do {
            response = try await session.respond(
                to: prompt, generating: Answer.self,
                contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning))
        } catch {
            record.latencySeconds = seconds(clock.now - start)
            var (failure, raw) = Self.failure(for: error)
            if let kind = classifyFailure?(error) { failure.kind = kind }
            record.failure = failure
            record.rawJSON = raw ?? Self.lastResponse(in: session) ?? ""
            return nil
        }
        record.latencySeconds = seconds(clock.now - start)
        record.inputTokens = response.usage.input.totalTokenCount
        record.cachedInputTokens = response.usage.input.cachedTokenCount
        record.outputTokens = response.usage.output.totalTokenCount
        record.reasoningTokens = response.usage.output.reasoningTokenCount
        record.rawJSON = response.rawContent.jsonString
        return response
    }

    private func seconds(_ duration: Duration) -> Double {
        durationSeconds(duration)
    }
}

/// A duration in seconds.
func durationSeconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}
