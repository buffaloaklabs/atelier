import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The critic's `add` (decision 1217): nothing changes for a critic that may not add, and one that may names a kind and
/// a zone alone, placed by a `CriticAddPlacing`.
struct CriticAddsTests {
    // MARK: Adds off

    /// The SHA-256 digests of what a critic was sent before it could add, computed at commit 947305ba, for
    /// `living-rect` with `good` and `no-lamps` (spec Review Focus 5). They change only with a deliberate change to the
    /// critic's prompts, never with adds.
    private static let digestsBeforeAdds = [
        "template": "04b4604b949e9b18384946b557b75d3ed199301a254fa865149b4ce62d1a0aff",
        "case": "e86a74a9e5f82fd8fb4096a07dd3383d430fb2ae64d9e28870fc9117ce59fc4d",
        "review of good": "d558ebca29468cfc3fdced13eb76345ca1286dc3f55ac3c6b571c2dbdde85b1c",
        "review of no-lamps": "913434070c5dc83f8b0a6c8db0c2cb329b89185a56e61d1646a43be6c927cf65",
        "choice": "1f3c2594c9033c014bce38c649e42eb78f3184d042d35ebbacfa8a62263080a6",
        "review schema": "10a144a7576f99ec25e429774e0e1b125451904e4c1b2838ce1c3e8b1ee8af00",
        "loop": "99c6955aceefc26ce055f09944aa8671018576bfe3bac60b3e6a11b39b23a445",
    ]

    @Test func withoutAddsThePromptsAreByteForByteUnchanged() async throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        let brief = DesignBrief(
            text: "Movies every night, and a corner to read in.", roomType: .livingRoom, requiredZones: [.media],
            requiredKinds: [.sofa, .tv], keptItems: [])
        let candidates = try ["good", "no-lamps"].map { variant in
            CritiqueCandidate(
                id: variant,
                layout: try catalog.layout(room: "living-rect", variant: variant).validated(in: room.room),
                profile: nil)
        }
        let reports = candidates.map { RuleCatalog.standard.evaluate(prepared: room, layout: $0.layout) }
        let comparison = CandidateComparison.table(
            zip(candidates, reports).map { candidate, report in
                CandidateComparison.Row(
                    id: candidate.id, profileTitle: nil, report: report,
                    fit: ProfileFit.measure(candidate.layout, in: room, profile: nil),
                    itemCount: candidate.layout.items.count)
            })
        var texts = [
            "template": CritiquePrompt.templateText(allowAdds: false),
            "case": CritiquePrompt.caseText(room: room.room, brief: brief, playbook: nil, allowAdds: false),
            "review schema": try schemaText(CandidateReview.self),
        ]
        for (candidate, report) in zip(candidates, reports) {
            let review = CritiquePrompt.review(
                room: room.room, brief: brief,
                candidate: CritiquePrompt.Candidate(
                    id: candidate.id, layout: candidate.layout, report: report, feedback: ["Revision 0 was applied."]),
                comparison: comparison, selection: nil, allowAdds: false)
            texts["review of \(candidate.id)"] = review.instructions + "\n" + review.prompt
        }
        let choice = CritiquePrompt.choice(
            room: room.room, brief: brief, comparison: comparison,
            rationales: [("good", "Balanced."), ("no-lamps", "Dark.")], selection: nil,
            allowAdds: false)
        texts["choice"] = choice.instructions + "\n" + choice.prompt

        // What the loop itself sends with no placer: the second review carries feedback on an applied revision, a
        // refused one and one that states no edit.
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move("plant-1", 3.4, 0.4), ScriptedCritiqueAnswers.remove("ghost-1"),
                #"{"operation": "rotate", "itemID": "sofa-1"}"#),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("good"),
        ])
        _ = await CritiqueLoop.scripted(model).run(room: room, brief: brief, candidates: candidates, playbook: nil)
        #expect(model.requests.count == 4)
        texts["loop"] = model.requests.map { $0.instructions + "\n" + $0.prompt }.joined(separator: "\n====\n")

        #expect(texts.mapValues { SHA256Digest.hex(of: Data($0.utf8)) } == Self.digestsBeforeAdds)
    }

    // MARK: Adds on

    /// What a placer was asked.
    private struct Asked: Equatable {
        var kind: FurnitureKind
        var zoneID: String
        var itemIDs: [String]
    }

    /// A table lamp on `side-table-1` of `no-lamps`.
    private static let lamp = PlacedItem(
        id: "table-lamp-1", kind: .tableLamp, name: "Table lamp", size: ItemSize(width: 0.3, depth: 0.3, height: 0.6),
        position: Vec2(x: 3.2, z: 4.58), yawDegrees: 180, elevation: 0.6, mount: .surface, locked: false,
        placedBy: .designer, zoneID: "media")

    /// One critique of `living-rect/no-lamps`: `answers`, then a review that keeps it and the choice, with a placer
    /// that answers `placed`.
    private func critique(
        _ answers: String..., placing placed: PlacedItem?
    ) async throws -> (outcome: CritiqueOutcome, original: Layout, asked: [Asked], requests: [ScriptedRequest]) {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        let layout = try catalog.layout(room: "living-rect", variant: "no-lamps").validated(in: room.room)
        let asked = Locked<[Asked]>([])
        let model = ScriptedLanguageModel(
            responses: answers + [ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("no-lamps")])
        var loop = CritiqueLoop.scripted(model)
        loop.addPlacer = ClosureCriticAddPlacer { kind, zoneID, layout, _, _ in
            asked.withLock { $0.append(Asked(kind: kind, zoneID: zoneID, itemIDs: layout.items.map(\.id))) }
            return placed
        }
        let outcome = await loop.run(
            room: room,
            brief: DesignBrief(
                text: "A corner to read in.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
                keptItems: []),
            candidates: [CritiqueCandidate(id: "no-lamps", layout: layout, profile: nil)], playbook: nil)
        return (outcome, layout, asked.withLock { $0 }, model.requests)
    }

    @Test func anAddBecomesAPlace() async throws {
        let (outcome, original, asked, requests) = try await critique(
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.add("tableLamp", zone: "media")),
            placing: Self.lamp)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0] && review.refused.isEmpty && review.issues.isEmpty)
        #expect(review.revisionKept)
        #expect(asked == [Asked(kind: .tableLamp, zoneID: "media", itemIDs: original.items.map(\.id))])
        let chosen = try #require(outcome.chosen)
        #expect(chosen.items.count == original.items.count + 1)
        let added = try #require(chosen.item("table-lamp-1"))
        // A `place` is recorded as the user's, whoever asked for it.
        #expect(added.placedBy == .user)
        #expect(added.position == Self.lamp.position && added.zoneID == "media")
        #expect(requests[0].prompt.contains("An add names a kind of furniture and a zone"))
        #expect(requests[1].prompt.contains("Revision 0 (add tableLamp to media) was applied."))
        #expect(requests[2].prompt.contains("counts any your reviews added"))
    }

    /// An add is placed in the layout the revisions before it left.
    @Test func anAddIsPlacedAfterTheRevisionsBeforeIt() async throws {
        let (outcome, original, asked, _) = try await critique(
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.remove("plant-1"), ScriptedCritiqueAnswers.add("tableLamp", zone: "media")),
            placing: Self.lamp)
        #expect(asked.map(\.itemIDs) == [original.items.map(\.id).filter { $0 != "plant-1" }])
        #expect(outcome.rounds.first?.reviews.first?.applied == [0, 1])
    }

    @Test func anAddWithNowhereToGoIsRefusedAsAnIssue() async throws {
        let (outcome, original, asked, requests) = try await critique(
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.add("tableLamp", zone: "reading")), placing: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(asked.count == 1)
        #expect(review.proposed == 1 && review.applied.isEmpty && review.refused.isEmpty)
        #expect(review.issues.map(\.path) == ["/revisions/0/kind"])
        #expect(review.issues.first?.problem.contains("nowhere") == true)
        #expect(outcome.chosen?.items == original.items)
        #expect(requests[1].prompt.contains("Revision 0 (add tableLamp to reading) was not applied: "))
    }

    /// An armchair in the way to the sofa breaks no hard rule, but costs more than 5% of the score.
    @Test func anAddUnderTheScoreRuleIsNotKept() async throws {
        let chair = PlacedItem(
            id: "armchair-2", kind: .armchair, name: "Armchair",
            size: ItemSize(width: 0.75, depth: 0.75, height: 0.8), position: Vec2(x: 1.8, z: 1.5), yawDegrees: 0,
            elevation: 0, mount: .floor, locked: false, placedBy: .designer, zoneID: "reading")
        let (outcome, original, _, _) = try await critique(
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.add("armchair", zone: "reading")), placing: chair)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0])
        #expect(
            try #require(review.softScoreAfter) < RepairOptions.standard.softScoreFloor * review.softScoreBefore)
        #expect(review.revisedLayout?.item("armchair-2") != nil)
        #expect(!review.revisionKept)
        #expect(outcome.chosen?.items == original.items)
    }

    /// A position, yaw or ID given with an add reaches nothing: the placer is asked for a kind in a zone alone.
    @Test func anAddIgnoresPositionAndYaw() async throws {
        let (outcome, _, asked, _) = try await critique(
            ScriptedCritiqueAnswers.revise(
                #"{"operation": "add", "itemID": "sofa-1", "x": 1.0, "z": 1.0, "yawDegrees": 45, "#
                    + #""kind": "tableLamp", "zoneID": "media"}"#),
            placing: Self.lamp)
        #expect(asked.map(\.kind) == [.tableLamp] && asked.map(\.zoneID) == ["media"])
        let added = try #require(outcome.chosen?.item("table-lamp-1"))
        #expect(added.position == Self.lamp.position && added.yawDegrees == Self.lamp.yawDegrees)
        #expect(outcome.chosen?.item("sofa-1")?.position == Vec2(x: 1.8, z: 4.405))
    }

    /// An add that names no kind or no zone of the layout never reaches the placer, and a `swap` is still no revision.
    /// `LenientSchema` fills a field a CLI's model left out with an empty string.
    @Test func aRevisionThatStatesNoEditIsAnIssue() async throws {
        let (outcome, _, asked, _) = try await critique(
            ScriptedCritiqueAnswers.revise(
                #"{"operation": "add", "zoneID": "media"}"#, #"{"operation": "add", "kind": "", "zoneID": "media"}"#,
                #"{"operation": "add", "kind": "tableLamp", "zoneID": ""}"#,
                ScriptedCritiqueAnswers.add("tableLamp", zone: "attic"), #"{"operation": "remove"}"#),
            placing: Self.lamp)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(asked.isEmpty)
        #expect(
            review.issues.map(\.path) == [
                "/revisions/0/kind", "/revisions/1/kind", "/revisions/2/zoneID", "/revisions/3/zoneID",
                "/revisions/4/itemID",
            ])
        #expect(review.applied.isEmpty)
        #expect(ProposedEditWithAdds.operations == ["move", "rotate", "remove", "add"])
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        let (operation, issue) = ProposedEditWithAdds(operation: "swap", itemID: "sofa-1").converted(
            placer: ClosureCriticAddPlacer { _, _, _, _, _ in nil },
            layout: try catalog.layout(room: "living-rect", variant: "no-lamps"), room: room, profile: nil)
        #expect(operation == nil)
        #expect(issue?.path == "/operation")
    }

    /// A search the run's end stopped looked nowhere, so it is not said that nowhere takes the item.
    @Test func aCanceledSearchIsNotCalledAFullRoom() async throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        let layout = try catalog.layout(room: "living-rect", variant: "no-lamps")
        let add = ProposedEditWithAdds(operation: "add", kind: "floorLamp", zoneID: "reading")
        let placer = ClosureCriticAddPlacer { _, _, _, _, _ in nil }
        let search = Task { () -> ValidationIssue? in
            while !Task.isCancelled { await Task.yield() }
            return add.converted(placer: placer, layout: layout, room: room, profile: nil).1
        }
        search.cancel()
        let canceled = await search.value
        #expect(canceled?.problem == "is 'floorLamp', and the search for its place was stopped")
        let full = add.converted(placer: placer, layout: layout, room: room, profile: nil).1
        #expect(full?.problem.contains("nowhere takes one") == true)
    }

    @Test func aCriticsTextIsQuotedOnOneCappedLine() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        let layout = try catalog.layout(room: "living-rect", variant: "no-lamps")
        let long = "x\n## y" + String(repeating: "z", count: 300)
        for revision in [
            ProposedEditWithAdds(operation: long), ProposedEditWithAdds(operation: "add", kind: long, zoneID: "media"),
            ProposedEditWithAdds(operation: "add", kind: "floorLamp", zoneID: long),
        ] {
            let problem = try #require(
                revision.converted(
                    placer: ClosureCriticAddPlacer { _, _, _, _, _ in nil }, layout: layout, room: room, profile: nil
                ).1?.problem)
            #expect(!problem.contains { $0.isNewline || $0 == "#" } && problem.count < 160, "\(problem)")
        }
    }

    /// The prompt's record tells a run with adds from one without.
    @Test func thePromptsRecordNamesAdds() throws {
        let room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        let brief = DesignBrief(
            text: "x", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [])
        #expect(CritiquePrompt.templateText(allowAdds: true) != CritiquePrompt.templateText())
        #expect(CritiquePrompt.templateText(allowAdds: true).contains("zoneID"))
        let text = CritiquePrompt.caseText(room: room, brief: brief, playbook: nil, allowAdds: true)
        #expect(text.contains("An add names a kind of furniture and a zone"))
        #expect(!text.contains("No revision may add"))
    }

    private func schemaText<Answer: Generable>(_ type: Answer.Type) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(Answer.generationSchema), as: UTF8.self)
    }
}
