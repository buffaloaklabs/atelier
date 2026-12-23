import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// The placements the critique and judge prompts show hold no finish or covering a layout proposes (decisions 765 and
/// 885), and the judge's prompt says nothing of the room's appearance (decision 1266).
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

    /// The room's own finishes and coverings, and a layout's proposals, change no byte the blind judge sees: a palette
    /// would give a profile away (decision 1266).
    @Test func judgePromptIgnoresAppearance() throws {
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: "good")
        var finished = room
        finished.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: LabColor(l: 30, a: 10, b: 25), name: "Made-up Oak", source: .lab),
            walls: SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex))
        finished.coverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .honeycomb, source: .lab))
        ]
        finished = try finished.validated()
        let proposed = try proposing(layout).validated(in: finished)
        #expect(JudgePrompt.canonical(proposed, letter: "A") == JudgePrompt.canonical(layout, letter: "A"))

        let brief = DesignBrief(
            text: "A living room for movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
            keptItems: [])
        func judged(_ room: Room, _ layout: Layout) -> (instructions: String, prompt: String) {
            JudgePrompt.prompt(
                room: room, brief: brief, layouts: [("A", JudgePrompt.canonical(layout, letter: "A"))],
                labels: [JudgePrompt.Label(profile: nil, noneID: "none")])
        }
        let plain = judged(room, layout)
        for other in [judged(finished, layout), judged(room, proposed), judged(finished, proposed)] {
            #expect(other.instructions == plain.instructions)
            #expect(other.prompt == plain.prompt)
        }
    }

    /// Nor do a room's finished built-ins (decision 1379).
    @Test func judgePromptIgnoresBuiltInFinishes() throws {
        let room = try fixtures.room("dining-cabinets").validated()
        var bare = room
        for index in bare.fixedFeatures.indices { bare.fixedFeatures[index].bodyFinish = nil }
        #expect(bare != room)
        let layout = try fixtures.layout(room: "dining-cabinets", variant: "good")
        let brief = DesignBrief(
            text: "Dinner for four.", roomType: .diningRoom, requiredZones: [], requiredKinds: [], keptItems: [])
        let prompts = [room, bare].map {
            JudgePrompt.prompt(
                room: $0, brief: brief, layouts: [("A", JudgePrompt.canonical(layout, letter: "A"))],
                labels: [JudgePrompt.Label(profile: nil, noneID: "none")])
        }
        #expect(prompts[0].instructions == prompts[1].instructions)
        #expect(prompts[0].prompt == prompts[1].prompt)
    }
}
