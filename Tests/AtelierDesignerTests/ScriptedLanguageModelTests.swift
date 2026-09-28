import AtelierDesignerTestSupport
import CoreGraphics
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

struct ScriptedLanguageModelTests {
    private struct Boom: Error, Equatable {}

    /// A 2 × 2 gray image, enough to count as an attachment.
    private func tinyImage() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        return try #require(context.makeImage())
    }

    @Test func scriptedModelReturnsResponsesInOrderAndRecordsRequests() async throws {
        let model = ScriptedLanguageModel([.text("first"), .failure(Boom()), .text("third")])

        let first = try await LanguageModelSession(model: model, instructions: "Be brief.").respond(to: "One?")
        #expect(first.content == "first")

        await #expect(throws: Boom.self) {
            _ = try await LanguageModelSession(model: model).respond(to: "Two?")
        }

        let image = try tinyImage()
        let third = try await LanguageModelSession(model: model, instructions: "Look closely.").respond {
            "Three?"
            Attachment(image)
        }
        #expect(third.content == "third")

        #expect(
            model.requests == [
                ScriptedRequest(instructions: "Be brief.", prompt: "One?", imageCount: 0, hasSchema: false),
                ScriptedRequest(instructions: "", prompt: "Two?", imageCount: 0, hasSchema: false),
                ScriptedRequest(instructions: "Look closely.", prompt: "Three?", imageCount: 1, hasSchema: false),
            ])

        await #expect(throws: ScriptedLanguageModelError.self) {
            _ = try await LanguageModelSession(model: model).respond(to: "Four?")
        }
    }

    @Test func scriptedModelDrivesGuidedGeneration() async throws {
        let json = """
            {"zones": [{"id": "zone-1", "purpose": "conversation", "focalKind": "none", "focalID": "",
              "focalOffset": 0}],
             "items": [{"id": "sofa-1", "kind": "sofa", "name": "Sofa", "width": 2.0, "depth": 0.9, "height": 0.8,
              "x": 2.1, "z": 4.3, "yawDegrees": 180, "elevation": 0, "mount": "floor", "zoneID": "zone-1",
              "rationale": "Faces the window."}],
             "styleName": "Warm minimal",
             "palette": [{"role": "dominant", "name": "Oat", "hex": "#E8DCC8"}],
             "materials": ["oak"], "lightingNotes": ["Pendant"], "rationale": "Simple."}
            """
        let model = ScriptedLanguageModel(responses: [json])
        let session = LanguageModelSession(model: model, instructions: "Propose a layout.")
        let response = try await session.respond(to: "Living room, please.", generating: LayoutProposal.self)

        let proposal = response.content
        #expect(proposal.items.map(\.id) == ["sofa-1"])
        #expect(proposal.items.first?.width == 2.0)
        #expect(proposal.items.first?.yawDegrees == 180)
        #expect(proposal.zones.first?.purpose == "conversation")
        #expect(proposal.palette.first?.hex == "#E8DCC8")
        #expect(proposal.styleName == "Warm minimal")
        #expect(model.requests.map(\.hasSchema) == [true])
        #expect(model.requests.first?.prompt == "Living room, please.")
    }
}
