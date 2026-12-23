import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `ScriptedDesignService` over the made-up `Fixtures/studio/design-script.json`: no model, no ledger (decision 377).
struct ScriptedDesignServiceTests {
    private let service: ScriptedDesignService
    private let room: Room

    init() throws {
        service = try ScriptedDesignService(
            scriptAt: repoRoot.appending(path: "Fixtures/studio/design-script.json"), fixtures: fixtureCatalog)
        room = try fixtureCatalog.room("living-rect").validated()
    }

    private func call(_ profileID: String?, includeCoverings: Bool = false, suggestFinishes: Bool = false)
        -> DesignCall
    {
        DesignCall(
            room: room,
            brief: DesignBrief(
                text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [],
                profileID: profileID),
            modelName: "claude-code:claude-opus-5-5", path: .intent, attachPlanImage: false, playbook: nil,
            includeCoverings: includeCoverings, suggestFinishes: suggestFinishes)
    }

    @Test func theScriptLoads() async throws {
        #expect(service.modelChoices.map(\.name) == ["claude-code:claude-opus-5-5", "codex:gpt-6-astra"])
        #expect(try await service.tally().subscription == 37)
        #expect(try await service.tally().remaining == 96)
        #expect(service.concurrency(forModel: "claude-code:claude-opus-5-5") == 3)
    }

    @Test func anAttemptReturnsItsFixtureUnderItsStyle() async throws {
        let result = await service.design(call("japandi")) { _ in }
        let layout = try #require(result.layout)
        let fixture = try fixtureCatalog.layout(room: "living-rect", variant: "style-japandi")
        #expect(layout.items == fixture.items)
        #expect(layout.provenance.profileID == "japandi")
        #expect(layout.provenance.model == ScriptedDesignService.modelName)
        #expect(layout.provenance.path == .intent)
        #expect(!result.counted)
    }

    @Test func includeCoveringsKeepsFixtureBehavior() async throws {
        let result = await service.design(call("japandi", includeCoverings: true)) { _ in }
        let layout = try #require(result.layout)
        let fixture = try fixtureCatalog.layout(room: "living-rect", variant: "style-japandi")
        #expect(layout.items == fixture.items)
        #expect(layout.proposedCoverings == fixture.proposedCoverings)
    }

    /// The made-up script of the finishes screenshot (decision 1271): a floor, the walls and one accent wall.
    @Test func theScriptProposesFinishesOnlyWhenAsked() async throws {
        let finishing = try ScriptedDesignService(
            scriptAt: repoRoot.appending(path: "Fixtures/studio/design-script-finishes.json"),
            fixtures: fixtureCatalog)
        let plain = try #require(await finishing.design(call("japandi")) { _ in }.layout)
        #expect(plain.proposedSurfaces == nil)

        let result = await finishing.design(call("japandi", suggestFinishes: true)) { _ in }
        let layout = try #require(result.layout, "\(String(describing: result.failure))")
        #expect(layout.items == plain.items)
        #expect(layout.schemaVersion == Layout.designerFinishSchemaVersion)
        let proposed = try #require(layout.proposedSurfaces)
        let floor = try #require(proposed.floor)
        let walls = try #require(proposed.walls)
        #expect(proposed.wallFinishes.map(\.wallID) == ["wall-1"])
        for finish in [floor, walls] + proposed.wallFinishes.map(\.finish) {
            #expect(finish.source == .designer && finish.color != nil && finish.image == nil)
        }
        #expect(
            FinishText.proposedWalls(proposed, room: nil, wallCount: room.walls.count)
                .hasSuffix("1 wall differs · suggested by the designer"))
        #expect(try layout.validated(in: room) == layout)

        // A script without finishes proposes none, asked or not.
        let none = await service.design(call("japandi", suggestFinishes: true)) { _ in }
        #expect(none.layout != nil && none.layout?.proposedSurfaces == nil)
    }

    /// Whatever a script says, its finishes are the designer's, with no image and no LRV, and must hold in the room.
    @Test func scriptedFinishesAreTheDesigners() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        func scripted(_ wallID: String) throws -> ScriptedFinishes {
            let json = """
                {"wallFinishes": [{"wallID": "\(wallID)", "finish": {"kind": "paint", "lrv": 40, "name": "Clay",
                  "color": {"l": 60, "a": 12, "b": 14}, "source": {"type": "lab"},
                  "image": {"digest": "\(String(repeating: "c4", count: 32))", "fileExtension": "png", "quarterTurns": 0}}}]}
                """
            return try ContractCoding.decoder.decode(ScriptedFinishes.self, from: Data(json.utf8))
        }
        let applied = try scripted("wall-2").applied(to: layout, in: room)
        #expect(
            applied.proposedSurfaces?.wallFinishes.map(\.finish) == [
                SurfaceFinish(kind: .paint, color: LabColor(l: 60, a: 12, b: 14), name: "Clay", source: .designer)
            ])
        #expect(throws: ValidationError.self) { try scripted("wall-9").applied(to: layout, in: room) }
    }

    @Test func aFailureIsTheScripts() async {
        let result = await service.design(call("classical-symmetry")) { _ in }
        #expect(result.failure?.kind == .answer)
        #expect(result.layout == nil)
    }

    @Test func aHoldEndsOnlyWhenCanceled() async throws {
        let service = service
        let call = call("mid-century-modern")
        let task = Task { await service.design(call) { _ in } }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let result = await task.value
        #expect(result.failure?.kind == .canceled)
    }

    @Test func theCriticChoosesTheScriptsLayout() async throws {
        let prepared = try PreparedRoom(room)
        let candidates = try ["good", "no-lamps", "style-japandi"].map {
            CritiqueCandidateInput(
                variant: $0, layout: try fixtureCatalog.layout(room: "living-rect", variant: $0), profile: nil)
        }
        let summary = await service.critique(
            CritiqueCall(
                room: prepared,
                brief: DesignBrief(
                    text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
                candidates: candidates, modelName: "made-up", rounds: 1, attachPlanImages: false, playbook: nil)
        ) { _ in }
        #expect(summary.chosen == "style-japandi")
        #expect(summary.calls == 4)
        #expect(summary.chosenLayout?.provenance.critique?.rationale.hasPrefix("Made-up rationale") == true)
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        #expect(
            summary.rounds.first?.reviews.first?.plainScoreBefore
                == RuleCatalog.standard.evaluate(prepared: prepared, layout: good).softScore)
    }
}
