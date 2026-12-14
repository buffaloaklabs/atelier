import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// The critique and judge prompts show no finish or covering a layout proposes (decisions 765 and 885).
struct FinishPromptTests {
    private let fixtures = FixtureCatalog(root: fixturesRoot)

    private func proposing(_ layout: Layout) -> Layout {
        var layout = layout
        layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .carpet, color: LabColor(l: 70, a: 3, b: 12), name: "Made-up Wool", source: .photo),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-2",
                    finish: SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex))
            ])
        layout.proposedCoverings = [
            OpeningCovering(
                openingID: "window-1",
                covering: WindowCovering(
                    type: .drapery, mount: .outside, material: "linen", description: "made-up linen drapery",
                    length: .floor, source: .designer))
        ]
        layout.schemaVersion = 5
        return layout
    }

    @Test func critiqueReviewIgnoresProposals() throws {
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: "good")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let brief = DesignBrief(
            text: "A living room for movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
            keptItems: [])
        func review(_ layout: Layout) -> (instructions: String, prompt: String) {
            CritiquePrompt.review(
                room: room, brief: brief, candidate: CritiquePrompt.Candidate(id: "A", layout: layout, report: report),
                comparison: "", selection: nil)
        }
        let plain = review(layout)
        let proposed = review(proposing(layout))
        #expect(plain.instructions == proposed.instructions)
        #expect(plain.prompt == proposed.prompt)
        #expect(!proposed.prompt.contains("proposedSurfaces"))
    }

    @Test func judgeCanonicalDropsProposals() throws {
        let layout = try fixtures.layout(room: "living-rect", variant: "good")
        let canonical = JudgePrompt.canonical(proposing(layout), letter: "A")
        #expect(canonical.proposedSurfaces == nil)
        #expect(canonical.proposedCoverings == nil)
        #expect(canonical.schemaVersion == 1)
        #expect(canonical == JudgePrompt.canonical(layout, letter: "A"))
    }
}
