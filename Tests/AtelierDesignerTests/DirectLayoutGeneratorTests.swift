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

/// A proposal for `living-rect`: a sofa facing a TV on a stand, in one media zone.
let livingRectProposalJSON = """
    {"zones": [{"id": "zone-media", "purpose": "media", "focalKind": "item", "focalID": "tv-1", "focalOffset": 0}],
     "items": [
      {"id": "sofa-1", "kind": "sofa", "name": "Sofa", "width": 2.2, "depth": 0.95, "height": 0.85,
       "x": 1.8, "z": 4.405, "yawDegrees": 180, "elevation": 0, "mount": "floor", "zoneID": "zone-media",
       "rationale": "Against the far wall, facing the TV."},
      {"id": "tv-stand-1", "kind": "tvStand", "name": "TV stand", "width": 1.8, "depth": 0.45, "height": 0.55,
       "x": 1.8, "z": 0.225, "yawDegrees": 0, "elevation": 0, "mount": "floor", "zoneID": "zone-media",
       "rationale": "Anchors the TV."},
      {"id": "tv-1", "kind": "tv", "name": "TV", "width": 1.65, "depth": 0.08, "height": 0.95,
       "x": 1.8, "z": 0.25, "yawDegrees": 0, "elevation": 0.55, "mount": "surface", "zoneID": "zone-media",
       "rationale": "The focal point."}],
     "styleName": "Warm minimal",
     "palette": [{"role": "dominant", "name": "Oat", "hex": "#E8DCC8"},
                 {"role": "secondary", "name": "Walnut", "hex": "#5C4033"},
                 {"role": "accent", "name": "Rust", "hex": "#B7410E"}],
     "materials": ["oak", "linen"], "lightingNotes": ["Ceiling light", "Lamp by the sofa", "Picture light"],
     "rationale": "A simple media room."}
    """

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
        let model = ScriptedLanguageModel(responses: [livingRectProposalJSON])
        let generator = DirectLayoutGenerator(modelName: "scripted", model: model, attachPlanImage: false)
        let generated = await generator.generate(room: room, brief: brief)

        let layout = try #require(generated.layout)
        #expect(layout.items.map(\.id) == ["sofa-1", "tv-stand-1", "tv-1"])
        #expect(layout.provenance.path == .direct)
        #expect(layout.provenance.model == "scripted")
        #expect(throws: Never.self) { try layout.validated(in: room) }
        let report = try #require(generated.report)
        #expect(report == RuleCatalog.standard.evaluate(room: room, layout: layout))
        #expect(generated.droppedItemIDs.isEmpty)

        let record = generated.record
        #expect(record.model == "scripted")
        #expect(record.path == "direct")
        #expect(record.error == nil)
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
        let json = livingRectProposalJSON.replacingOccurrences(
            of: #""kind": "tvStand""#, with: #""kind": "hovercraft""#)
        let generator = DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [json]), attachPlanImage: false)
        let generated = await generator.generate(room: room, brief: brief)
        #expect(generated.layout?.items.map(\.id) == ["sofa-1", "tv-1"])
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
        let vision = ScriptedLanguageModel(responses: [livingRectProposalJSON])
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
            responses: [livingRectProposalJSON], capabilities: LanguageModelCapabilities([.guidedGeneration]))
        _ = await DirectLayoutGenerator(modelName: "b", model: blind, planImages: images)
            .generate(room: room, brief: keeping)
        #expect(blind.requests.map(\.imageCount) == [0])

        let switchedOff = ScriptedLanguageModel(responses: [livingRectProposalJSON])
        _ = await DirectLayoutGenerator(modelName: "o", model: switchedOff, attachPlanImage: false, planImages: images)
            .generate(room: room, brief: keeping)
        #expect(switchedOff.requests.map(\.imageCount) == [0])

        let noRenderer = ScriptedLanguageModel(responses: [livingRectProposalJSON])
        _ = await DirectLayoutGenerator(modelName: "n", model: noRenderer).generate(room: room, brief: keeping)
        #expect(noRenderer.requests.map(\.imageCount) == [0])
        #expect(noRenderer.requests.first?.prompt.contains("attached image") == false)

        #expect(images.requests.withLock { $0.count } == 1)
    }

    @Test func emptyRoomImageIsRequestedWithoutALayout() async throws {
        let images = FakePlanImages()
        let model = ScriptedLanguageModel(responses: [livingRectProposalJSON])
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
        #expect(generated.record.error?.contains("the model fell over") == true)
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
            #expect(generated.record.error != nil, "\(reply)")
        }
    }

    @Test func recordCarriesTokenCounts() async {
        let usage = ScriptedUsage(inputTokens: 1200, cachedInputTokens: 300, outputTokens: 450, reasoningTokens: 90)
        let generator = DirectLayoutGenerator(
            modelName: "scripted",
            model: ScriptedLanguageModel(
                [.text(livingRectProposalJSON, usage: usage)],
                capabilities: LanguageModelCapabilities([.guidedGeneration, .reasoning])),
            reasoning: .moderate, attachPlanImage: false)
        let record = await generator.generate(room: room, brief: brief).record
        #expect(record.error == nil)
        #expect(record.inputTokens == 1200)
        #expect(record.cachedInputTokens == 300)
        #expect(record.outputTokens == 450)
        #expect(record.reasoningTokens == 90)
    }

    @Test func recordRoundTripsThroughJSON() async throws {
        let record = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [livingRectProposalJSON]),
            attachPlanImage: false
        ).generate(room: room, brief: brief).record
        let data = try ContractCoding.encoder.encode(record)
        let decoded = try ContractCoding.decoder.decode(GenerationRecord.self, from: data)
        #expect(try ContractCoding.encoder.encode(decoded) == data)
        #expect(decoded.rawJSON == record.rawJSON)
    }

    @Test func generatorFromADescriptorTakesItsName() async throws {
        let model = ScriptedLanguageModel(responses: [livingRectProposalJSON])
        let descriptor = ModelDescriptor(name: "scripted:described", billing: .none, concurrency: 1) { model }
        let generator = try DirectLayoutGenerator(descriptor: descriptor, attachPlanImage: false)
        #expect(await generator.generate(room: room, brief: brief).record.model == "scripted:described")

        struct Unavailable: Error {}
        let broken = ModelDescriptor(name: "broken", billing: .none, concurrency: 1) { throw Unavailable() }
        #expect(throws: Unavailable.self) { try DirectLayoutGenerator(descriptor: broken) }
    }

    @Test func provisionalRolesArePlaceholders() {
        #expect(ModelRoles.provisional.planner == "claude-code:claude-opus-5-5")
        #expect(ModelRoles.provisional.critic == "claude-code:claude-opus-5-5")
        #expect(ModelRoles.provisional.editParser == "pcc")
    }
}
