import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// What a model is shown when items stand in a closet, and what its answer keeps (decision 1317).
struct ClosetItemsNoteTests {
    private static let date = Date(timeIntervalSince1970: 1_790_000_000)
    private static let note = "Also in this room's closets, not shown: dresser-9 (dresser)."

    /// A made-up 6 m × 3 m hall, a way in on its west wall and two sliding closet doors on its east wall; with
    /// `closet`, the 2 m deep closet `closet-1` behind them.
    private static func hall(closet: Bool = true) throws -> Room {
        let outline = [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), Vec2(x: 6, z: 0), Vec2(x: 0, z: 0)]
        var room = Room(
            id: "hall", name: "Made-up Hall", roomType: .other, outline: outline, ceilingHeight: 2.44,
            walls: outline.indices.map { index in
                Wall(
                    id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count],
                    height: 2.44)
            },
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 1.0, width: 0.9, sillHeight: 0, height: 2.03),
                Opening(
                    id: "door-6", kind: .closetDoor, wallID: "wall-2", offset: 0.2, width: 1.2, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding)),
                Opening(
                    id: "door-7", kind: .closetDoor, wallID: "wall-2", offset: 1.6, width: 1.2, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding)),
            ],
            fixedFeatures: [],
            provenance: CaptureProvenance(source: .handAuthored, capturedAt: date, notes: "Made up for tests."))
        if closet {
            room.closets = [
                Closet(
                    id: "closet-1",
                    outline: [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)],
                    ceilingHeight: 2.44, openingIDs: ["door-6", "door-7"])
            ]
        }
        return try room.validated()
    }

    private static func dresser(_ id: String, at center: Vec2, yaw: Double, locked: Bool = false) -> PlacedItem {
        PlacedItem(
            id: id, kind: .dresser, name: id, size: ItemSize(width: 0.9, depth: 0.45, height: 0.8), position: center,
            yawDegrees: yaw, locked: locked, placedBy: locked ? .user : .designer)
    }

    /// Against the hall's north wall, facing into it.
    private static let roomDresser = dresser("dresser-1", at: Vec2(x: 3, z: 2.775), yaw: 180)
    /// Against the closet's far wall, facing its doors.
    private static let closetDresser = dresser("dresser-9", at: Vec2(x: 7.895, z: 1.5), yaw: 270, locked: true)

    private static func layout(_ items: [PlacedItem], in room: Room) throws -> Layout {
        try Layout(
            id: "hall-layout", roomID: "hall", name: "Hall layout", items: items, zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: date)
        ).validated(in: room)
    }

    private static func brief(keeping items: [PlacedItem]) -> DesignBrief {
        DesignBrief(
            text: "Somewhere to put things down.", roomType: .other, requiredZones: [], requiredKinds: [],
            keptItems: items)
    }

    private static func count(_ text: String, in prompt: String) -> Int {
        prompt.components(separatedBy: text).count - 1
    }

    // MARK: What is shown

    @Test func aLayoutWithoutClosetItemsIsShownAsItIs() throws {
        let room = try Self.hall()
        let layout = try Self.layout([Self.roomDresser], in: room)
        let shown = ClosetItemsNote.shown(layout, in: room)
        #expect(shown.layout == layout)
        #expect(shown.closetItems.isEmpty)
        #expect(shown.note == nil)
        // A brief that keeps only a room item says the same whether or not the room has a closet.
        let brief = Self.brief(keeping: [Self.roomDresser])
        let bare = try Self.hall(closet: false)
        #expect(
            DirectLayoutPrompt.build(room: room, brief: brief).prompt
                == DirectLayoutPrompt.build(room: bare, brief: brief).prompt)
        #expect(
            IntentPrompt.build(room: room, brief: brief).prompt == IntentPrompt.build(room: bare, brief: brief).prompt)
    }

    @Test func theNoteNamesEachClosetItem() throws {
        var shoes = Self.dresser("shoe-rack-1", at: Vec2(x: 7, z: 2.7), yaw: 180)
        shoes.kind = .shelvingUnit
        let dresser = Self.dresser("dresser-2", at: Vec2(x: 7.895, z: 1.5), yaw: 270)
        #expect(
            ClosetItemsNote.note(for: [dresser, shoes])
                == "Also in this room's closets, not shown: dresser-2 (dresser), shoe-rack-1 (shelving unit).")
        #expect(ClosetItemsNote.note(for: []) == nil)
        let room = try Self.hall()
        let layout = try Self.layout([Self.roomDresser, dresser, shoes], in: room)
        let shown = ClosetItemsNote.shown(layout, in: room)
        #expect(shown.layout.items == [layout.items[0]])
        #expect(shown.closetItems.map(\.id) == ["dresser-2", "shoe-rack-1"])
        #expect(shown.note == ClosetItemsNote.note(for: [dresser, shoes]))
    }

    /// The picture's half on the eval plan is `RenderedPlanSVGTests.theEvalPlanLeavesOutClosetAndItem`.
    @Test func theModelsPictureLeavesOutClosetAndItem() throws {
        let room = try Self.hall()
        let bare = try Self.hall(closet: false)
        let shown = try #require(
            RenderedPlanImages().png(
                room: room, layout: try Self.layout([Self.roomDresser, Self.closetDresser], in: room)))
        let expected = try #require(
            RenderedPlanImages().png(room: bare, layout: try Self.layout([Self.roomDresser], in: bare)))
        #expect(shown == expected)
    }

    @Test func eachPromptCarriesTheNoteAndNotThePose() throws {
        let room = try Self.hall()
        let brief = Self.brief(keeping: [Self.closetDresser, Self.roomDresser])
        let layout = try Self.layout([Self.roomDresser, Self.closetDresser], in: room)
        let shown = ClosetItemsNote.shown(layout, in: room).layout
        let report = RuleCatalog.standard.evaluate(room: room, layout: shown)
        let candidate = CritiquePrompt.Candidate(id: "a", layout: layout, report: report)
        let canonical = JudgePrompt.canonical(layout, letter: "A")
        let judged = JudgePrompt.prompt(
            room: room, brief: brief, layouts: [("A", canonical)], labels: [])
        let judgeNote = try #require(ClosetItemsNote.shown(canonical, in: room).note)
        let prompts = [
            ("direct", DirectLayoutPrompt.build(room: room, brief: brief).prompt, Self.note),
            ("intent", IntentPrompt.build(room: room, brief: brief).prompt, Self.note),
            (
                "review",
                CritiquePrompt.review(room: room, brief: brief, candidate: candidate, comparison: "", selection: nil)
                    .prompt, Self.note
            ),
            (
                "choice",
                CritiquePrompt.choice(room: room, brief: brief, comparison: "", rationales: [], selection: nil).prompt,
                Self.note
            ),
            ("judge", judged.prompt, judgeNote),
        ]
        for (name, prompt, note) in prompts {
            #expect(prompt.components(separatedBy: "\n").filter { $0 == note }.count == 1, "\(name)")
            #expect(Self.count("Also in this room's closets", in: prompt) == 1, "\(name)")
            #expect(!prompt.contains("7.895"), "\(name)")
            #expect(!prompt.contains(PromptFormat.point(Self.closetDresser.position)), "\(name)")
            #expect(!prompt.contains("closet-1"), "\(name)")
            if name != "judge" { #expect(Self.count("dresser-9", in: prompt) == 1, "\(name)") }
        }
        // The kept pieces' styles list only the items shown.
        let styles = ["dresser-1", "dresser-9"].reduce(into: [String: KeptPieceStyle]()) {
            $0[$1] = KeptPieceStyle(pieceName: "Made-up Dresser", typical: ["Japandi"])
        }
        for styled in [
            DirectLayoutPrompt.build(room: room, brief: brief, keptPieces: styles).prompt,
            IntentPrompt.build(room: room, brief: brief, keptPieces: styles).prompt,
        ] {
            #expect(styled.contains("- dresser-1: the person's"))
            #expect(Self.count("dresser-9", in: styled) == 1)
        }
        // A brief that keeps only the closet item only names it.
        let alone = DirectLayoutPrompt.sections(room: room, brief: Self.brief(keeping: [Self.closetDresser]))
        #expect(alone.first { $0.id == "kept" }?.body == Self.note)
        let intentAlone = IntentPrompt.sections(room: room, brief: Self.brief(keeping: [Self.closetDresser]))
        #expect(intentAlone.first { $0.id == "kept" }?.body == Self.note)
    }

    /// What is built into a closet is in no prompt, with its finish or without (decision 1812).
    @Test func noPromptNamesAClosetsBuiltIns() throws {
        let plain = try Self.hall()
        var built = plain
        built.closets?[0].fixedFeatures = [
            FixedFeature(
                id: "shelving-9", kind: .shelving,
                footprint: OrientedBox(center: Vec2(x: 7.945, z: 1.5), width: 2, depth: 0.35, yawDegrees: 270),
                height: 2, blocksFloor: true, origin: .annotated,
                bodyFinish: SurfaceFinish(
                    kind: .paint, color: LabColor(l: 95, a: 0, b: 2), name: "Made-up White", source: .lab))
        ]
        built = try built.validated()
        #expect(built.schemaVersion == Room.closetFeaturesSchemaVersion)
        let brief = Self.brief(keeping: [Self.closetDresser, Self.roomDresser])
        let layout = try Self.layout([Self.roomDresser, Self.closetDresser], in: plain)
        func prompts(_ room: Room) -> [String] {
            let shown = ClosetItemsNote.shown(layout, in: room).layout
            let report = RuleCatalog.standard.evaluate(room: room, layout: shown)
            let candidate = CritiquePrompt.Candidate(id: "a", layout: layout, report: report)
            return [
                DirectLayoutPrompt.build(room: room, brief: brief).prompt,
                IntentPrompt.build(room: room, brief: brief).prompt,
                CritiquePrompt.review(room: room, brief: brief, candidate: candidate, comparison: "", selection: nil)
                    .prompt,
                CritiquePrompt.choice(room: room, brief: brief, comparison: "", rationales: [], selection: nil).prompt,
                JudgePrompt.prompt(
                    room: room, brief: brief, layouts: [("A", JudgePrompt.canonical(layout, letter: "A"))], labels: []
                ).prompt,
            ]
        }
        #expect(prompts(plain) == prompts(built))
        // The model's picture is the classic look, which draws no closet.
        #expect(
            PlanSceneBuilder.build(room: plain, layout: layout, report: nil, options: PlanOptions())
                == PlanSceneBuilder.build(room: built, layout: layout, report: nil, options: PlanOptions()))
    }

    // MARK: What an answer keeps

    @Test func aDirectAnswerKeepsTheClosetItems() async throws {
        let room = try Self.hall()
        let answer = """
            {"zones": [{"id": "storage", "purpose": "storage", "focalKind": "item", "focalID": "dresser-9",
              "focalOffset": 0}],
             "items": [
              {"id": "sideboard-1", "kind": "sideboard", "name": "Sideboard", "width": 1.4, "depth": 0.45,
               "height": 0.8, "x": 3, "z": 2.775, "yawDegrees": 180, "elevation": 0, "mount": "floor",
               "zoneID": "storage", "rationale": "Against the wall."},
              {"id": "dresser-9", "kind": "dresser", "name": "Dresser", "width": 0.9, "depth": 0.45, "height": 0.8,
               "x": 1.5, "z": 2.775, "yawDegrees": 180, "elevation": 0, "mount": "floor", "zoneID": "storage",
               "rationale": "A second one."}],
             "styleName": "", "palette": [], "materials": [], "lightingNotes": [], "rationale": "Simple."}
            """
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [answer]), attachPlanImage: false
        ).generate(room: room, brief: Self.brief(keeping: [Self.closetDresser]))
        let layout = try #require(generated.layout, "\(String(describing: generated.record.failure))")
        #expect(layout.items.map(\.id) == ["sideboard-1", "dresser-9"])
        #expect(layout.item("dresser-9") == Self.closetDresser)
        #expect(generated.droppedItemIDs == ["dresser-9"])
        // A focal point may not name what the model was not shown.
        #expect(layout.zones.map(\.focalPoint) == [nil])
        #expect(generated.record.issues.contains { $0.path == "/zones/0/focalID" })
        #expect(generated.report == RuleCatalog.standard.evaluate(room: room, layout: layout))
    }

    /// The designer places nothing in a closet: an answer's item centered in one is dropped, and the rest is kept.
    @Test(arguments: ["storage", "none"])
    func aProposedItemInAClosetIsDropped(zoneID: String) async throws {
        let room = try Self.hall()
        let answer = """
            {"zones": [{"id": "storage", "purpose": "storage", "focalKind": "none", "focalID": "", "focalOffset": 0}],
             "items": [
              {"id": "sideboard-1", "kind": "sideboard", "name": "Sideboard", "width": 1.4, "depth": 0.45,
               "height": 0.8, "x": 3, "z": 2.775, "yawDegrees": 180, "elevation": 0, "mount": "floor",
               "zoneID": "storage", "rationale": "Against the wall."},
              {"id": "dresser-2", "kind": "dresser", "name": "Dresser", "width": 0.9, "depth": 0.45, "height": 0.8,
               "x": 7.895, "z": 1.5, "yawDegrees": 270, "elevation": 0, "mount": "floor", "zoneID": "\(zoneID)",
               "rationale": "Too far east."}],
             "styleName": "", "palette": [], "materials": [], "lightingNotes": [], "rationale": "Simple."}
            """
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [answer]), attachPlanImage: false
        ).generate(room: room, brief: Self.brief(keeping: []))
        let layout = try #require(generated.layout, "\(String(describing: generated.record.failure))")
        #expect(layout.items.map(\.id) == ["sideboard-1"])
        #expect(generated.droppedItemIDs == ["dresser-2"])
        let issue = try #require(generated.record.issues.first)
        #expect(generated.record.issues.count == 1)
        #expect(issue.path == "/items/1")
        #expect(issue.problem.contains("outside the room") && !issue.problem.lowercased().contains("closet"))
    }

    /// One bookshelf against a wall, and a relation that puts a plant by the closet's dresser.
    private static let intentAnswer = """
        {"zones": [{"id": "storage", "purpose": "storage", "focalKind": "none", "focalID": "", "focalOffset": 0}],
         "items": [
          {"id": "bookshelf-1", "kind": "bookshelf", "zoneID": "storage", "minimumWidth": 0.8, "maximumWidth": 1.0,
           "minimumDepth": 0.3, "maximumDepth": 0.38, "minimumHeight": 1.6, "maximumHeight": 1.9,
           "required": true, "isAnchor": true, "mount": "floor"}],
         "relations": [
          {"kind": "againstWall", "item": "bookshelf-1", "items": [], "target": "", "targetKind": "none",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"},
          {"kind": "beside", "item": "bookshelf-1", "items": [], "target": "dresser-9", "targetKind": "item",
           "targetOffset": 0, "walls": [], "side": "either", "legs": "all"}],
         "styleName": "Plain", "rationale": "Books against a wall."}
        """

    private static func generatedIntent(in room: Room) async -> GeneratedIntent {
        await IntentGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [intentAnswer]), attachPlanImage: false
        ).generate(room: room, brief: brief(keeping: [closetDresser]))
    }

    @Test func aRelationNamingAClosetItemIsDroppedAsUnknown() async throws {
        let room = try Self.hall()
        let generated = await Self.generatedIntent(in: room)
        let intent = try #require(generated.intent, "\(String(describing: generated.record.failure))")
        #expect(intent.relationships == [.againstWall(item: "bookshelf-1", wallID: nil)])
        #expect(generated.droppedRelations == [1])
        let issue = try #require(generated.record.issues.first { $0.path == "/relations/1/target" })
        #expect(issue.problem == "names unknown item 'dresser-9'; the relation was dropped")
        // The solver still receives the closet item, to return it.
        #expect(generated.keptItems == [Self.closetDresser])
    }

    @Test func anIntentRunKeepsTheClosetItems() async throws {
        let room = try Self.hall()
        let solved = await Self.generatedIntent(in: room).solved(
            room: room,
            options: SolverOptions(
                count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2))
        let layout = try #require(
            solved.generated.layout, "\(solved.generated.record.failure?.message ?? "no failure")")
        #expect(Set(layout.items.map(\.id)) == ["bookshelf-1", "dresser-9"])
        #expect(layout.item("dresser-9") == Self.closetDresser)
    }

    /// A critic that moves a room item into a closet is refused as it would be anywhere outside the room, and the refusal
    /// names no closet (decision 1325).
    @Test func aCritiqueCannotMoveAnItemIntoACloset() async throws {
        let room = try PreparedRoom(Self.hall())
        let layout = try Self.layout([Self.roomDresser], in: room.room)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move(
                    "dresser-1", Self.closetDresser.position.x, Self.closetDresser.position.z)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: Self.brief(keeping: []),
            candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)], playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.refused.map(\.reason) == [.outsideRoom])
        #expect(review.refused.allSatisfy { !$0.message.lowercased().contains("closet") })
        #expect(outcome.chosen?.item("dresser-1") == Self.roomDresser)
    }

    @Test func aCritiqueCannotMoveAClosetItem() async throws {
        let room = try PreparedRoom(Self.hall())
        var dresser = Self.closetDresser
        dresser.locked = false
        let layout = try Self.layout([Self.roomDresser, dresser], in: room.room)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move("dresser-9", 2, 2), ScriptedCritiqueAnswers.move("dresser-1", 3.1, 2.775),
                ScriptedCritiqueAnswers.remove("dresser-9")),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: Self.brief(keeping: []),
            candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)], playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.refused.map(\.index) == [0, 2])
        #expect(review.refused.map(\.reason) == [.unknownItem, .unknownItem])
        #expect(review.applied == [1])
        #expect(review.revisedLayout?.item("dresser-9") == dresser)
        #expect(outcome.chosen?.item("dresser-9") == dresser)
        // The review names the closet item once, in the note, and counts the items it shows; the next review says the
        // revisions named no item.
        let first = try #require(model.requests.first?.prompt)
        #expect(Self.count("dresser-9", in: first) == 1)
        #expect(!first.contains("closet-1"))
        let row = try #require(first.components(separatedBy: "\n").first { $0.hasPrefix("a  none") })
        #expect(row.hasSuffix("  1"), "\(row)")
        let second = try #require(model.requests.dropFirst().first?.prompt)
        #expect(second.contains("Revision 0 names 'dresser-9', which is not in the layout."))
    }

    /// A critic that may add is held to the same items: its move of a closet's item is refused, and its add goes on.
    @Test func aCritiqueThatMayAddCannotMoveAClosetItem() async throws {
        let room = try PreparedRoom(Self.hall())
        var dresser = Self.closetDresser
        dresser.locked = false
        let layout = try Self.layout([Self.roomDresser, dresser], in: room.room)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.remove("dresser-9")),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose("a"),
        ])
        var loop = CritiqueLoop.scripted(model)
        loop.addPlacer = ClosureCriticAddPlacer { _, _, _, _, _ in nil }
        let outcome = await loop.run(
            room: room, brief: Self.brief(keeping: []),
            candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)], playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied.isEmpty && review.refused.map(\.reason) == [.unknownItem])
        #expect(outcome.chosen?.item("dresser-9") == layout.item("dresser-9"))
    }

    /// Two dressers overlap in the closet, which repair alone would part: the critic never saw them, so each stays where
    /// it stood, unlocked, and its revision of the room, which touches neither, is kept (decision 1502).
    @Test func aCritiquesRepairMovesNoClosetItem() async throws {
        let room = try PreparedRoom(Self.hall())
        let dressers = [1.0, 1.6].enumerated().map { index, z in
            Self.dresser("dresser-\(index + 8)", at: Vec2(x: 7.895, z: z), yaw: 270)
        }
        let layout = try Self.layout([Self.roomDresser] + dressers, in: room.room)
        #expect(LayoutRepairer.repair(layout, in: room).layout != nil)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("dresser-1", 3.1, 2.775)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: Self.brief(keeping: []),
            candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)], playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0])
        #expect(review.repairRejection == nil && review.revisionKept)
        let kept = try #require(outcome.candidates.first?.layout)
        #expect(kept.items.map(\.id) == layout.items.map(\.id))
        #expect(kept.item("dresser-1")?.position == Vec2(x: 3.1, z: 2.775))
        for dresser in dressers { #expect(kept.item(dresser.id) == dresser) }
        // The next review says so without naming what it is not shown.
        let second = try #require(model.requests.dropFirst().first?.prompt)
        #expect(second.contains("The revised layout was kept: the items shown pass every hard rule"))
        #expect(!second.contains("closet-1"))
    }

    /// With a closet failing, a revision that breaks a hard rule in the room is still repaired there or refused: here
    /// nothing may move, so it is refused for the room's own failure (decision 1502).
    @Test func aFailingClosetExcusesNoFailureInTheRoom() async throws {
        let room = try PreparedRoom(Self.hall())
        let dressers = [1.0, 1.6].enumerated().map { index, z in
            Self.dresser("dresser-\(index + 8)", at: Vec2(x: 7.895, z: z), yaw: 270)
        }
        let layout = try Self.layout([Self.roomDresser] + dressers, in: room.room)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(!before.isValid)
        #expect(ClosetItemsNote.isValidAsShown(before, revisedFrom: before, in: room.room))
        var blocked = layout
        // Across the way in, partly outside the room.
        blocked.items[0].position = Vec2(x: 0.1, z: 1.5)
        let after = RuleCatalog.standard.evaluate(prepared: room, layout: blocked)
        #expect(!ClosetItemsNote.isValidAsShown(after, revisedFrom: before, in: room.room))
        blocked.items[0].locked = true
        let (result, whole) = ClosetItemsNote.repaired(
            blocked, keeping: dressers, from: before, in: room, options: .standard, profile: nil)
        #expect(whole == nil && result.rejection?.itemIDs.contains("dresser-1") == true)
        // A closet that did not fail before is not excused either.
        let sound = RuleCatalog.standard.evaluate(
            prepared: room, layout: try Self.layout([Self.roomDresser], in: room.room))
        #expect(!ClosetItemsNote.isValidAsShown(before, revisedFrom: sound, in: room.room))
    }

    /// A closet finding is known by the closet item it names, whatever its message says, and one naming no item by
    /// Core's prefix; the room's findings are left as they are.
    @Test func aDrawnReportFindsClosetFindingsByTheirItems() throws {
        let room = try Self.hall()
        let layout = try Self.layout([Self.roomDresser, Self.closetDresser], in: room)
        var report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let base = try #require(report.findings.first)
        func finding(_ message: String, _ itemIDs: [String]) -> RuleFinding {
            var finding = base
            finding.message = message
            finding.itemIDs = itemIDs
            finding.openingIDs = ["door-9"]
            return finding
        }
        report.findings = [
            finding("Reworded.", ["dresser-9"]),
            finding(ClosetRegions.messagePrefix("closet-1") + "the door is blocked.", []),
            finding("Reworded.", ["dresser-1"]),
            finding("The door is blocked.", []),
        ]
        let drawn = ClosetItemsNote.drawn(report, of: layout, in: room).findings
        #expect(drawn.map(\.itemIDs) == [[], [], ["dresser-1"], []])
        #expect(drawn.map(\.openingIDs) == [[], [], ["door-9"], ["door-9"]])
    }

    /// Repair's reason about a closet the critic is not shown stays out of its next prompt.
    @Test func feedbackNamesNoCloset() throws {
        let room = try Self.hall()
        let report = RuleCatalog.standard.evaluate(
            room: room, layout: try Self.layout([Self.roomDresser], in: room))
        func lines(_ rejection: String) -> [String] {
            CritiqueLoop.feedback(
                on: CandidateReviewRecord(
                    candidateID: "a", keep: false, rationale: "", proposed: 1, applied: [0], refused: [], issues: [],
                    repairRejection: rejection, softScoreBefore: 0.8, softScoreAfter: nil, revisionKept: false),
                rejection: rejection, report: report,
                revisions: [.edit(ProposedEdit(operation: "remove", itemID: "dresser-1"))], room: room)
        }
        #expect(!lines("In closet-1: nothing clears dresser-9.").joined().contains("closet-1"))
        let joint = "\(ClosetRegions.jointRepairOpening) would lower the soft score from 0.80 to 0.70."
        #expect(!lines(joint).joined().contains("closets"))
        let region = "1 move that clears it was not made, because it would take an item \(ClosetRegions.regionChange)."
        #expect(!lines(region).joined().contains("closet"))
        #expect(lines("Nothing clears dresser-1.").joined().contains(": Nothing clears dresser-1."))
    }

    /// The fixture's description is that of the room without its closets (decisions 1317 and 1319).
    @Test func theFixturesDescriptionNamesNoCloset() throws {
        let room = try FixtureCatalog(root: ModelImageCases.repositoryRoot.appending(path: "Fixtures"))
            .room("bedroom-closets")
        #expect(room.closets?.count == 2)
        var bare = room
        bare.closets = nil
        #expect(RoomDescriber.describe(room) == RoomDescriber.describe(bare))
    }
}
