import AtelierCore
import AtelierDesignerTestSupport
import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import AtelierDesigner

/// A plan-image provider that returns a tiny PNG and records what it was asked to draw.
final class FakePlanImages: PlanImageProviding {
    let requests = Mutex<[Layout?]>([])

    func png(room: Room, layout: Layout?) -> Data? {
        requests.withLock { $0.append(layout) }
        let context = CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)
        guard let image = context?.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

struct DirectLayoutGeneratorTests {
    private struct Boom: Error, CustomStringConvertible {
        var description: String { "the model fell over" }
    }

    private let room: Room
    private let brief = DesignBrief(
        text: "Movies every night.", roomType: .livingRoom, requiredZones: [.media],
        requiredKinds: [.sofa, .tv], keptItems: [])

    init() throws {
        room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
    }

    @Test func generatesLayoutAndReportFromScriptedProposal() async throws {
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        let generator = DirectLayoutGenerator(modelName: "scripted", model: model, attachPlanImage: false)
        let generated = await generator.generate(room: room, brief: brief)

        let layout = try #require(generated.layout)
        #expect(layout.items.map(\.id) == ["sofa-1", "tv-stand-1", "tv-1", "coffee-table-1", "rug-1"])
        #expect(layout.provenance.path == .direct)
        #expect(layout.provenance.model == "scripted")
        #expect(throws: Never.self) { try layout.validated(in: room) }
        let report = try #require(generated.report)
        #expect(report == RuleCatalog.standard.evaluate(room: room, layout: layout))
        #expect(generated.droppedItemIDs.isEmpty)

        let record = generated.record
        #expect(record.model == "scripted")
        #expect(record.path == "direct")
        #expect(record.failure == nil)
        #expect(record.issues.isEmpty)
        #expect(record.rawJSON.contains("\"sofa-1\""))
        #expect(record.latencySeconds >= 0)

        let request = try #require(model.requests.first)
        let expected = DirectLayoutPrompt.build(room: room, brief: brief)
        #expect(request.instructions == expected.instructions)
        #expect(request.prompt == expected.prompt)
        #expect(request.hasSchema)
    }

    @Test func conversionIssuesAndDroppedItemsReachTheRecord() async throws {
        let json = ScriptedProposals.livingRect.replacingOccurrences(
            of: #""kind": "tvStand""#, with: #""kind": "hovercraft""#)
        let generator = DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [json]), attachPlanImage: false)
        let generated = await generator.generate(room: room, brief: brief)
        #expect(generated.layout?.items.map(\.id) == ["sofa-1", "tv-1", "coffee-table-1", "rug-1"])
        #expect(generated.droppedItemIDs == ["tv-stand-1"])
        #expect(generated.record.issues.map(\.path) == ["/items/1/kind"])
    }

    @Test func attachesImageOnlyWhenModelHasVision() async throws {
        let sofa = PlacedItem(
            id: "sofa-kept", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
            position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: true, placedBy: .user, zoneID: "zone-media")
        var keeping = brief
        keeping.keptItems = [sofa]

        let images = FakePlanImages()
        let vision = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        _ = await DirectLayoutGenerator(modelName: "v", model: vision, planImages: images)
            .generate(room: room, brief: keeping)
        #expect(vision.requests.map(\.imageCount) == [1])
        #expect(vision.requests.first?.prompt.contains("attached image") == true)
        let drawn = images.requests.withLock { $0 }
        #expect(drawn.count == 1)
        #expect(drawn.first??.items.map(\.id) == ["sofa-kept"])
        // The drawn layout has no zones, so the kept item's zone is cleared; the generated layout keeps it.
        #expect(drawn.first??.items.first?.zoneID == nil)

        let blind = ScriptedLanguageModel(
            responses: [ScriptedProposals.livingRect], capabilities: LanguageModelCapabilities([.guidedGeneration]))
        _ = await DirectLayoutGenerator(modelName: "b", model: blind, planImages: images)
            .generate(room: room, brief: keeping)
        #expect(blind.requests.map(\.imageCount) == [0])

        let switchedOff = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        _ = await DirectLayoutGenerator(modelName: "o", model: switchedOff, attachPlanImage: false, planImages: images)
            .generate(room: room, brief: keeping)
        #expect(switchedOff.requests.map(\.imageCount) == [0])

        let noRenderer = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        _ = await DirectLayoutGenerator(modelName: "n", model: noRenderer).generate(room: room, brief: keeping)
        #expect(noRenderer.requests.map(\.imageCount) == [0])
        #expect(noRenderer.requests.first?.prompt.contains("attached image") == false)

        #expect(images.requests.withLock { $0.count } == 1)
    }

    @Test func emptyRoomImageIsRequestedWithoutALayout() async throws {
        let images = FakePlanImages()
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        _ = await DirectLayoutGenerator(modelName: "v", model: model, planImages: images).generate(
            room: room, brief: brief)
        let drawn = images.requests.withLock { $0 }
        #expect(drawn.count == 1)
        #expect(drawn.first! == nil)
    }

    @Test func modelErrorBecomesRecordErrorNotThrow() async {
        let generator = DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel([.failure(Boom())]), attachPlanImage: false)
        let generated = await generator.generate(room: room, brief: brief)
        #expect(generated.layout == nil)
        #expect(generated.report == nil)
        #expect(generated.record.failure?.kind == .transport)
        #expect(generated.record.failure?.message.contains("the model fell over") == true)
        #expect(generated.record.rawJSON == "")
        #expect(generated.record.model == "scripted")
    }

    @Test func malformedJSONBecomesRecordError() async {
        for reply in ["this is not JSON {", #"{"zones": []}"#] {
            let generator = DirectLayoutGenerator(
                modelName: "scripted", model: ScriptedLanguageModel(responses: [reply]), attachPlanImage: false)
            let generated = await generator.generate(room: room, brief: brief)
            #expect(generated.layout == nil, "\(reply)")
            #expect(generated.report == nil, "\(reply)")
            // An answer that does not decode is the model's answer, kept word for word.
            #expect(generated.record.failure?.kind == .answer, "\(reply)")
            #expect(generated.record.rawJSON == reply, "\(reply)")
        }
    }

    /// An error that classifies itself, as the CLI-backed models' errors do.
    private struct Classified: GenerationFailureClassifying, CustomStringConvertible {
        var failureKind: GenerationRecord.Failure.Kind
        var rawAnswer: String?
        var description: String { "classified" }
    }

    @Test func errorsThatClassifyThemselvesKeepTheirKindAndRawAnswer() async {
        for (kind, raw) in [
            (GenerationRecord.Failure.Kind.answer, "Here is a layout: sofa by the wall."), (.transport, nil),
        ] {
            let model = ScriptedLanguageModel([.failure(Classified(failureKind: kind, rawAnswer: raw))])
            let record = await DirectLayoutGenerator(modelName: "s", model: model, attachPlanImage: false)
                .generate(room: room, brief: brief).record
            #expect(record.failure == GenerationRecord.Failure(kind: kind, message: "classified"))
            #expect(record.rawJSON == (raw ?? ""))
        }
    }

    @Test func currentModelErrorsAreClassifiedThroughASession() async {
        let cases: [(any Error, GenerationRecord.Failure.Kind)] = [
            (LanguageModelError.refusal(.init(explanation: "No.", debugDescription: "refused")), .answer),
            (
                LanguageModelError.contextSizeExceeded(
                    .init(contextSize: 32_768, tokenCount: 40_000, debugDescription: "too long")),
                .setup
            ),
            (LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "slow down")), .transport),
        ]
        for (error, kind) in cases {
            let record = await DirectLayoutGenerator(
                modelName: "s", model: ScriptedLanguageModel([.failure(error)]), attachPlanImage: false
            ).generate(room: room, brief: brief).record
            #expect(record.failure?.kind == kind, "\(error)")
        }
    }

    /// Every case of every error type the framework throws, with the kind the ruling assigns it.
    static let classifications: [(String, any Error, GenerationRecord.Failure.Kind)] = {
        return [
            ("ParsingError", GeneratedContent.ParsingError(rawContent: "{", debugDescription: "bad"), .answer),
            (
                "LanguageModelError.contextSizeExceeded",
                LanguageModelError.contextSizeExceeded(.init(contextSize: 1, tokenCount: 2, debugDescription: "")),
                .setup
            ),
            (
                "LanguageModelError.rateLimited",
                LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "")), .transport
            ),
            (
                "LanguageModelError.guardrailViolation",
                LanguageModelError.guardrailViolation(.init(debugDescription: "")), .answer
            ),
            (
                "LanguageModelError.refusal",
                LanguageModelError.refusal(.init(explanation: "", debugDescription: "")), .answer
            ),
            (
                "LanguageModelError.unsupportedCapability",
                LanguageModelError.unsupportedCapability(.init(capability: .vision, debugDescription: "")), .setup
            ),
            (
                "LanguageModelError.unsupportedTranscriptContent",
                LanguageModelError.unsupportedTranscriptContent(.init(unsupportedContent: [], debugDescription: "")),
                .setup
            ),
            (
                "LanguageModelError.unsupportedGenerationGuide",
                LanguageModelError.unsupportedGenerationGuide(.init(schemaName: nil, debugDescription: "")), .setup
            ),
            (
                "LanguageModelError.unsupportedLanguageOrLocale",
                LanguageModelError.unsupportedLanguageOrLocale(.init(languageCode: "xx", debugDescription: "")), .setup
            ),
            ("LanguageModelError.timeout", LanguageModelError.timeout(.init(debugDescription: "")), .transport),
            (
                "PrivateCloudComputeLanguageModel.Error.networkFailure",
                PrivateCloudComputeLanguageModel.Error.networkFailure(.init(debugDescription: "")), .transport
            ),
            (
                "PrivateCloudComputeLanguageModel.Error.quotaLimitReached",
                PrivateCloudComputeLanguageModel.Error.quotaLimitReached(.init(debugDescription: "")), .transport
            ),
            (
                "PrivateCloudComputeLanguageModel.Error.serviceUnavailable",
                PrivateCloudComputeLanguageModel.Error.serviceUnavailable(.init(debugDescription: "")), .transport
            ),
            (
                "LanguageModelSession.Error.concurrentRequests", LanguageModelSession.Error.concurrentRequests,
                .transport
            ),
            (
                "LanguageModelSession.Error.transcriptMutationWhileResponding",
                LanguageModelSession.Error.transcriptMutationWhileResponding, .setup
            ),
            (
                "SystemLanguageModel.Error.assetsUnavailable",
                SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "")), .transport
            ),
        ] + deprecatedClassifications() + [
            ("CancellationError", CancellationError(), .transport),
            ("an unknown error", Boom(), .transport),
        ]
    }()

    /// Every case of the deprecated `LanguageModelSession.GenerationError`. The classifier still matches the type, since
    /// models built for macOS 26 throw it, so this one function ignores the deprecation warnings its cases raise.
    @diagnose(DeprecatedDeclaration, as: ignored)
    static func deprecatedClassifications() -> [(String, any Error, GenerationRecord.Failure.Kind)] {
        typealias GenerationError = LanguageModelSession.GenerationError
        let context = GenerationError.Context(debugDescription: "context")
        return [
            ("GenerationError.exceededContextWindowSize", GenerationError.exceededContextWindowSize(context), .setup),
            ("GenerationError.assetsUnavailable", GenerationError.assetsUnavailable(context), .transport),
            ("GenerationError.guardrailViolation", GenerationError.guardrailViolation(context), .answer),
            ("GenerationError.unsupportedGuide", GenerationError.unsupportedGuide(context), .setup),
            (
                "GenerationError.unsupportedLanguageOrLocale", GenerationError.unsupportedLanguageOrLocale(context),
                .setup
            ),
            ("GenerationError.decodingFailure", GenerationError.decodingFailure(context), .answer),
            ("GenerationError.rateLimited", GenerationError.rateLimited(context), .transport),
            ("GenerationError.concurrentRequests", GenerationError.concurrentRequests(context), .transport),
            (
                "GenerationError.refusal",
                GenerationError.refusal(.init(transcriptEntries: []), context), .answer
            ),
        ]
    }

    @Test func everyFrameworkErrorCaseHasItsRuledKind() {
        for (name, error, kind) in Self.classifications {
            #expect(DirectLayoutGenerator.failure(for: error).0.kind == kind, "\(name)")
        }
    }

    @Test func answerWithNoItemsOfItsOwnIsAnAnswerFailure() async throws {
        let empty =
            #"{"zones": [], "items": [], "styleName": "", "palette": [], "materials": [], "lightingNotes": [], "rationale": ""}"#
        let dropped = ScriptedProposals.livingRect.replacingOccurrences(
            of: #""kind": "(sofa|tvStand|tv|coffeeTable|rug)""#, with: #""kind": "hovercraft""#,
            options: .regularExpression)
        let sofa = PlacedItem(
            id: "sofa-kept", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
            position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: true, placedBy: .user)
        var keeping = brief
        keeping.keptItems = [sofa]
        for reply in [empty, dropped] {
            let generated = await DirectLayoutGenerator(
                modelName: "s", model: ScriptedLanguageModel(responses: [reply]), attachPlanImage: false
            ).generate(room: room, brief: keeping)
            #expect(generated.layout == nil)
            #expect(generated.record.failure?.kind == .answer)
            #expect(generated.record.failure?.message.contains("no items") == true)
            #expect(generated.record.rawJSON.contains("\"items\""))
        }
    }

    /// A plan-image provider that takes a while, to show latency covers only the model call.
    private struct SlowPlanImages: PlanImageProviding {
        func png(room: Room, layout: Layout?) -> Data? {
            Thread.sleep(forTimeInterval: 0.3)
            return FakePlanImages().png(room: room, layout: layout)
        }
    }

    @Test func latencyMeasuresTheModelCallOnly() async {
        let record = await DirectLayoutGenerator(
            modelName: "s", model: ScriptedLanguageModel(responses: [ScriptedProposals.livingRect]),
            planImages: SlowPlanImages()
        ).generate(room: room, brief: brief).record
        #expect(record.failure == nil)
        #expect(record.latencySeconds < 0.25)
    }

    @Test func recordCarriesTokenCounts() async {
        let usage = ScriptedUsage(inputTokens: 1200, cachedInputTokens: 300, outputTokens: 450, reasoningTokens: 90)
        let generator = DirectLayoutGenerator(
            modelName: "scripted",
            model: ScriptedLanguageModel(
                [.text(ScriptedProposals.livingRect, usage: usage)],
                capabilities: LanguageModelCapabilities([.guidedGeneration, .reasoning])),
            reasoning: .moderate, attachPlanImage: false)
        let record = await generator.generate(room: room, brief: brief).record
        #expect(record.failure == nil)
        #expect(record.inputTokens == 1200)
        #expect(record.cachedInputTokens == 300)
        #expect(record.outputTokens == 450)
        #expect(record.reasoningTokens == 90)
    }

    @Test func recordRoundTripsThroughJSON() async throws {
        let record = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [ScriptedProposals.livingRect]),
            attachPlanImage: false
        ).generate(room: room, brief: brief).record
        let data = try ContractCoding.encoder.encode(record)
        let decoded = try ContractCoding.decoder.decode(GenerationRecord.self, from: data)
        #expect(try ContractCoding.encoder.encode(decoded) == data)
        #expect(decoded.rawJSON == record.rawJSON)
    }

    @Test func generatorFromADescriptorTakesItsName() async throws {
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        let descriptor = ModelDescriptor(name: "scripted:described", billing: .none, concurrency: 1) { model }
        let generator = try DirectLayoutGenerator(descriptor: descriptor, attachPlanImage: false)
        #expect(await generator.generate(room: room, brief: brief).record.model == "scripted:described")

        struct Unavailable: Error {}
        let broken = ModelDescriptor(name: "broken", billing: .none, concurrency: 1) { throw Unavailable() }
        #expect(throws: Unavailable.self) { try DirectLayoutGenerator(descriptor: broken) }
    }

    @Test func aDescriptorsClassifierDecidesFirst() async throws {
        struct ProviderError: Error {}
        let model = ScriptedLanguageModel([.failure(ProviderError())])
        let descriptor = ModelDescriptor(
            name: "provider", billing: .api, concurrency: 1, make: { model },
            classifyFailure: { $0 is ProviderError ? .setup : nil })
        let record = try await DirectLayoutGenerator(descriptor: descriptor, attachPlanImage: false)
            .generate(room: room, brief: brief).record
        #expect(record.failure?.kind == .setup)

        // An error the descriptor's classifier does not know falls through to the general rules.
        let rateLimited = ScriptedLanguageModel([
            .failure(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "")))
        ])
        let other = ModelDescriptor(
            name: "provider", billing: .api, concurrency: 1, make: { rateLimited }, classifyFailure: { _ in nil })
        #expect(
            try await DirectLayoutGenerator(descriptor: other, attachPlanImage: false)
                .generate(room: room, brief: brief).record.failure?.kind == .transport)
    }

    @Test func provisionalRolesAreTheOwnersChoice() {
        #expect(ModelRoles.provisional.planner == "claude-code:claude-fable-5-2")
        #expect(ModelRoles.provisional.critic == "claude-code:claude-opus-5-5")
        #expect(ModelRoles.provisional.editParser == "pcc")
    }
}
