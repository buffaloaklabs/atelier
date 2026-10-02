import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The intent path's wire types, conversion, prompt and generator.
struct IntentTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)
    private let room: Room
    private let brief = DesignBrief(
        text: "Movies every night.", roomType: .livingRoom, requiredZones: [.media],
        requiredKinds: [.sofa, .tv], keptItems: [])

    init() throws {
        room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
    }

    /// The scripted living-room intent, decoded as a model's answer would be.
    private func proposal(_ json: String = ScriptedProposals.livingRectIntent) throws -> IntentProposal {
        try IntentProposal(GeneratedContent(json: json))
    }

    private func relation(
        _ kind: String, item: String = "", items: [String] = [], target: String = "",
        targetKind: String = "none", walls: [String] = [], minimum: Double? = nil, maximum: Double? = nil
    ) -> ProposedRelation {
        ProposedRelation(
            kind: kind, item: item, items: items, target: target, targetKind: targetKind, walls: walls,
            minimum: minimum, maximum: maximum)
    }

    // MARK: Conversion

    @Test func aCleanProposalConvertsToTheHandWrittenIntent() throws {
        let converted = try proposal().converted(for: room, brief: brief)
        #expect(converted.issues.isEmpty, "\(converted.issues)")
        #expect(converted.droppedItemIDs.isEmpty)
        #expect(converted.droppedRelations.isEmpty)
        var expected = try catalog.intent("living-rect--family-movie-nights")
        expected.rationale = converted.intent.rationale
        #expect(converted.intent == expected)
    }

    @Test func intentConversionReportsUnknownIDsAndOutOfRangeNumbers() throws {
        var bad = try proposal()
        bad.zones.append(ProposedZoneIntent(id: "den", purpose: "den", focalKind: "none", focalID: "", focalOffset: 0))
        bad.items[1].kind = "hovercraft"  // tv-1
        bad.items[4].maximumWidth = 60  // rug-1
        bad.items[5].zoneID = "reading"  // floor-lamp-1
        bad.items[6].minimumDepth = .nan  // ceiling-light-1
        bad.relations += [
            relation("levitates", item: "sofa-1"),
            relation("faces", item: "ghost-1", target: "sofa-1", targetKind: "item"),
            relation("near", item: "coffee-table-1", target: "door-9", targetKind: "opening", maximum: 1),
            relation("faces", item: "coffee-table-1", target: "sofa-1", targetKind: "item", minimum: -1, maximum: 2),
            relation("near", item: "coffee-table-1", target: "sofa-1", targetKind: "item", maximum: 1000),
            relation("inFrontOf", item: "coffee-table-1", target: "sofa-1", targetKind: "item", minimum: .infinity),
            relation("againstWall", item: "sofa-1", walls: ["wall-9"]),
            relation("awayFrom", item: "sofa-1", target: "door-1", targetKind: "opening"),
        ]
        let converted = bad.converted(for: room, brief: brief)
        let paths = converted.issues.map(\.path)

        #expect(paths.contains("/zones/1/purpose"))
        #expect(paths.contains("/items/1/kind"))
        #expect(paths.contains("/items/4/maximumWidth"))
        #expect(paths.contains("/items/5/zoneID"))
        #expect(paths.contains("/items/6/minimumDepth"))
        #expect(converted.droppedItemIDs == ["tv-1", "rug-1", "floor-lamp-1", "ceiling-light-1"])
        #expect(converted.intent.items.map(\.id) == ["tv-stand-1", "sofa-1", "coffee-table-1"])

        // The TV was dropped, so the zone's focal point and the relations naming it or the rug or the lamp go too.
        #expect(paths.contains("/zones/0/focalID"))
        #expect(converted.intent.zones.map(\.focalPoint) == [nil])
        for index in [1, 2, 4, 6] {
            #expect(paths.contains { $0.hasPrefix("/relations/\(index)/") }, "relation \(index)")
        }
        #expect(converted.issues.contains { $0.path == "/relations/4/target" && $0.problem.contains("was dropped") })
        for (index, field) in [
            (7, "kind"), (8, "item"), (9, "target"), (10, "minimum"), (11, "maximum"), (12, "minimum"),
            (13, "walls/0"), (14, "minimum"),
        ] {
            #expect(paths.contains("/relations/\(index)/\(field)"), "relation \(index) \(field): \(paths)")
        }
        // The sofa has no focal point to face once the TV is gone: validation drops `facesFocalPoint` too.
        #expect(converted.droppedRelations == [1, 2, 4, 5, 6] + Array(7...14))
        #expect(
            converted.intent.relationships == [
                .againstWall(item: "tv-stand-1", wallID: nil),
                .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil),
            ])
        #expect(throws: Never.self) { try converted.intent.validated(in: room, keptItems: converted.keptItems) }
    }

    @Test func aRangeWithOneBoundIsLeftOutAndTheRelationKept() throws {
        var proposal = try proposal()
        proposal.relations[3].minimum = 0
        proposal.relations[3].maximum = 0.45
        proposal.relations[6].maximum = 0.2
        let converted = proposal.converted(for: room, brief: brief)
        #expect(converted.droppedRelations.isEmpty)
        #expect(converted.issues.map(\.path) == ["/relations/3/minimum", "/relations/6/minimum"])
        #expect(
            converted.intent.relationships[3]
                == .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil))
        #expect(
            converted.intent.relationships[6]
                == .beside(item: "floor-lamp-1", target: .item(id: "sofa-1"), side: .either, gapRange: nil))
    }

    @Test func whatValidationStillReportsDropsOnlyWhatItNames() throws {
        var proposal = try proposal()
        // The zone faces its own sofa, and the TV stand is asked to stand against a wall and out in the room.
        proposal.zones[0].focalID = "sofa-1"
        proposal.relations.append(relation("inRoom", item: "tv-stand-1"))
        proposal.relations.append(relation("inCorner", item: "sofa-1", walls: ["wall-1", "wall-3"]))
        let converted = proposal.converted(for: room, brief: brief)
        #expect(converted.intent.zones[0].focalPoint == nil)
        #expect(converted.issues.contains { $0.path == "/zones/0/focalID" })
        // The seat's facesFocalPoint goes with the focal point; the contradiction and the non-corner go on their own.
        #expect(converted.droppedRelations == [2, 7, 8])
        #expect(converted.droppedItemIDs.isEmpty)
        #expect(converted.intent.items.count == 7)
        #expect(throws: Never.self) { try converted.intent.validated(in: room, keptItems: converted.keptItems) }
    }

    @Test func intentConversionKeepsTheBriefsKeptItems() throws {
        let sofa = PlacedItem(
            id: "sofa-kept", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
            position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: false, placedBy: .designer,
            zoneID: "zone-media")
        let table = PlacedItem(
            id: "table-kept", kind: .sideTable, name: "Kept table", size: ItemSize(width: 0.5, depth: 0.5, height: 0.5),
            position: Vec2(x: 0.4, z: 4.5), yawDegrees: 0, locked: true, placedBy: .user, zoneID: "den")
        var keeping = brief
        keeping.keptItems = [sofa, table]
        var proposal = try proposal()
        // The model repeats the kept sofa as an item of its own, and relates the coffee table to the kept one.
        proposal.items.append(proposal.items[2])
        proposal.items[7].id = "sofa-kept"
        proposal.relations.append(
            relation("inFrontOf", item: "coffee-table-1", target: "sofa-kept", targetKind: "item"))

        let converted = proposal.converted(for: room, brief: keeping)
        #expect(converted.keptItems.map(\.id) == ["sofa-kept", "table-kept"])
        #expect(converted.keptItems.allSatisfy { $0.locked && $0.placedBy == .user })
        #expect(converted.keptItems.map(\.position) == [sofa.position, table.position])
        #expect(converted.keptItems.map(\.zoneID) == ["media", nil])
        #expect(converted.issues.contains { $0.path == "/keptItems/0/zoneID" && $0.problem.contains("'media'") })
        #expect(converted.issues.contains { $0.path == "/keptItems/1/zoneID" && $0.problem.contains("cleared") })
        #expect(converted.issues.contains { $0.path == "/items/7/id" })
        #expect(converted.droppedItemIDs == ["sofa-kept"])
        #expect(!converted.intent.items.contains { $0.id == "sofa-kept" })
        #expect(
            converted.intent.relationships.last
                == .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-kept"), gapRange: nil))
        #expect(throws: Never.self) { try converted.intent.validated(in: room, keptItems: converted.keptItems) }
    }

    // MARK: Prompt

    @Test func intentPromptStatesEveryRelationWithItsNumbers() throws {
        let c = RuleConstants.standard
        let text = try #require(IntentPrompt.fixedSections.first { $0.id == "relations" }).body
        let lines = text.split(separator: "\n").map(String.init)
        typealias M = PromptFormat
        let numbers: [Relationship.Tag: [String]] = [
            .againstWall: [M.meters(c.anchoredBackGapIdeal.upperBound)],
            .inRoom: [M.meters(c.minimumPassageWidth)],
            .inCorner: [M.meters(c.anchoredBackGapIdeal.upperBound)],
            .near: [], .awayFrom: [],
            .inFrontOf: [M.meters(c.coffeeTableGapIdeal)],
            .beside: [M.meters(c.besideDefaultGap)],
            .centeredOn: [M.meters(c.gridCellSize)],
            .faces: [],
            .facesFocalPoint: [
                M.degrees(c.seatingFacingAngleAcceptable.upperBound), M.meters(c.seatingOffsetAcceptable.upperBound),
                M.degrees(c.seatingFacingAngleIdeal.upperBound), M.meters(c.seatingOffsetIdeal.upperBound),
            ],
            .seatedAt: [
                M.meters(c.deskChairDistanceAcceptable.upperBound), M.degrees(c.deskChairAngleAcceptable.upperBound),
                M.meters(c.deskChairDistanceIdeal.upperBound), M.degrees(c.deskChairAngleIdeal.upperBound),
            ],
            .flanking: [
                M.percent(c.nightstandHeadShare),
                M.meters(c.nightstandGapIdeal.upperBound),
            ],
            .around: [M.meters(c.deskChairDistanceAcceptable.upperBound), M.meters(c.gridCellSize)],
            .onRug: [
                M.meters(c.rugUnderSeatIdeal.lowerBound), M.meters(c.rugPastDiningTableIdeal),
                M.meters(c.rugPastBedIdeal), M.meters(c.rugPastSofaIdeal),
            ],
        ]
        #expect(Set(numbers.keys) == Set(Relationship.Tag.allCases))
        for tag in Relationship.Tag.allCases {
            let line = try #require(lines.first { $0.hasPrefix("- \(tag.rawValue): ") }, "\(tag)")
            #expect(line.contains("Sense") || line.contains("No sense"), "\(line)")
            #expect(line.contains("Preference") || line.contains("No preferences"), "\(line)")
            for number in numbers[tag] ?? [] {
                #expect(line.contains(number), "\(tag) lacks \(number): \(line)")
            }
        }

        // A changed constant changes the text, so the prompt's digest changes with it.
        var changed = c
        changed.besideDefaultGap = 0.4
        #expect(IntentPrompt.description(of: .beside, changed) != IntentPrompt.description(of: .beside, c))
        #expect(IntentPrompt.description(of: .beside, changed).contains("0.40 m"))
    }

    @Test func intentPromptSharesTheDirectPromptsSections() throws {
        let sections = IntentPrompt.sections(room: room, brief: brief)
        #expect(
            sections.map(\.id) == ["room", "brief", "requirements", "rules", "furniture", "relations", "procedure"])
        let direct = DirectLayoutPrompt.sections(room: room, brief: brief)
        for id in ["room", "brief", "rules", "furniture"] {
            #expect(sections.first { $0.id == id } == direct.first { $0.id == id }, "\(id)")
        }
        let procedure = try #require(sections.first { $0.id == "procedure" }).body
        #expect(procedure.contains("ceiling light"))
        #expect(procedure.contains("a lamp within \(PromptFormat.meters(RuleConstants.standard.lampReach)) of every"))
        #expect(procedure.contains("a floor lamp beside the chair or seat"))
        #expect(procedure.contains("a table lamp on the desk (centeredOn the desk)"))
        #expect(!procedure.contains("seating"))
        #expect(procedure.contains("left out of the layout"))
        #expect(procedure.contains("beside or flanking goes nowhere else"))
        #expect(IntentPrompt.instructions.contains("Never give coordinates"))
        // The intent path's model reads the plan but places nothing: the frame, not yaw, elevation or dimensions.
        #expect(IntentPrompt.instructions.contains(Conventions.framePromptText))
        #expect(!IntentPrompt.instructions.contains("yawDegrees"))
        #expect(!IntentPrompt.instructions.contains("elevation"))
        #expect(DirectLayoutPrompt.instructions.contains(Conventions.promptText))

        // With kept items, the kept section says how relations may use them.
        var keeping = brief
        keeping.keptItems = [
            PlacedItem(
                id: "sofa-kept", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: true, placedBy: .user)
        ]
        let kept = try #require(IntentPrompt.sections(room: room, brief: keeping).first { $0.id == "kept" }).body
        #expect(kept.hasPrefix(DirectLayoutPrompt.kept(keeping.keptItems)))
        #expect(kept.hasSuffix(IntentPrompt.keptRelations))
        #expect(IntentPrompt.keptRelations.contains("may name it as a target"))
    }

    @Test func relationsAreTaughtInOrderEachOnce() throws {
        #expect(IntentPrompt.order.count == Relationship.Tag.allCases.count)
        #expect(Set(IntentPrompt.order) == Set(Relationship.Tag.allCases))
        let text = IntentPrompt.relations(.standard)
        let listed = text.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("- "), let colon = line.firstIndex(of: ":") else { return nil }
            return String(line[line.index(line.startIndex, offsetBy: 2)..<colon])
        }
        #expect(listed == IntentPrompt.order.map(\.rawValue))
        #expect(text.contains("near takes only maximum, and awayFrom only minimum"))
        let facing = IntentPrompt.description(of: .facesFocalPoint, .standard)
        #expect(
            facing.contains("off its center line by no more than half the item's width (or 0.60 m, whichever is more)"))
        let flanking = IntentPrompt.description(of: .flanking, .standard)
        #expect(flanking.contains("facing the same way as the target;"))
        #expect(!flanking.contains("°"))
        #expect(IntentPrompt.description(of: .onRug, .standard).contains("inside your range"))
    }

    @Test func intentPromptIsStableForACase() throws {
        let caseURL = repositoryRoot.appending(path: "Evals/cases/living-rect--family-movie-nights.case.json")
        struct CaseFile: Decodable {
            var room: String
            var brief: DesignBrief
        }
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: caseURL))
        let room = try catalog.room(file.room)
        let text = IntentPrompt.caseText(room: room, brief: file.brief) + "=== schema ===\n\(IntentPrompt.schemaText)\n"
        let golden = repositoryRoot.appending(
            path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.intent.txt")
        if ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" {
            try Data(text.utf8).write(to: golden)
        }
        let expected = try String(contentsOf: golden, encoding: .utf8)
        #expect(
            text == expected, "rewrite with ATELIER_UPDATE_GOLDENS=1 swift test --filter intentPromptIsStableForACase")
    }

    // MARK: Generator

    @Test func intentGeneratorRecordsTheIntentPath() async throws {
        let model = ScriptedLanguageModel([
            .text(ScriptedProposals.livingRectIntent, usage: ScriptedUsage(inputTokens: 900, outputTokens: 300))
        ])
        let generated = await IntentGenerator(modelName: "scripted", model: model, attachPlanImage: false)
            .generate(room: room, brief: brief)
        let record = generated.record
        #expect(record.path == "intent")
        #expect(record.model == "scripted")
        #expect(record.failure == nil)
        #expect(record.solverSeconds == nil)
        #expect(record.inputTokens == 900)
        #expect(record.outputTokens == 300)
        #expect(record.rawJSON.contains("\"relations\""))
        let intent = try #require(generated.intent)
        #expect(intent.relationships.count == 7)
        #expect(generated.droppedRelations.isEmpty)

        let request = try #require(model.requests.first)
        let expected = IntentPrompt.build(room: room, brief: brief)
        #expect(request.instructions == expected.instructions)
        #expect(request.prompt == expected.prompt)
        #expect(request.hasSchema)

        // The record round-trips, and an older record without `solverSeconds` reads as no solver run.
        let data = try ContractCoding.encoder.encode(record)
        #expect(!String(decoding: data, as: UTF8.self).contains("solverSeconds"))
        var solved = record
        solved.solverSeconds = 1.5
        let encoded = try ContractCoding.encoder.encode(solved)
        let decoded = try ContractCoding.decoder.decode(GenerationRecord.self, from: encoded)
        #expect(decoded.solverSeconds == 1.5)
        #expect(try ContractCoding.encoder.encode(decoded) == encoded)
    }

    @Test func aGeneratedIntentIsSolvedAndScored() async throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "Video calls.", roomType: .homeOffice, requiredZones: [.work], requiredKinds: [.desk], keptItems: [])
        let generated = await IntentGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [ScriptedProposals.officeSmallIntent]),
            attachPlanImage: false
        ).generate(room: room, brief: brief)
        let options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        let solved = await generated.solved(room: room, options: options)
        let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
        #expect(solved.generated.report == RuleCatalog.standard.evaluate(room: room, layout: layout))
        #expect(layout.provenance.path == .intent)
        #expect(layout.provenance.model == "scripted")
        #expect(layout.provenance.createdAt == generated.record.startedAt)
        #expect(solved.generated.record.path == "intent")
        #expect((solved.generated.record.solverSeconds ?? -1) >= 0)
        #expect(solved.generated.droppedRelations == [])
        #expect(solved.generated.solverDroppedItemIDs != nil)
        #expect(solved.output?.seed == 1)
    }

    @Test func aSolverThatPlacesNothingIsAnAnswerFailureWithItsReasons() async throws {
        var proposal = try proposal()
        proposal.items[2].minimumWidth = 5.9  // sofa-1, wider than any wall
        proposal.items[2].maximumWidth = 6.0
        let generated = await IntentGenerator(
            modelName: "scripted",
            model: ScriptedLanguageModel(responses: [proposal.generatedContent.jsonString]), attachPlanImage: false
        ).generate(room: room, brief: brief)
        #expect(generated.intent != nil)
        let solved = await generated.solved(
            room: room,
            options: SolverOptions(
                count: 1, beamWidth: 2, posesPerItem: 4, hillClimbSteps: 5, evaluationBudget: 60, workers: 2))
        #expect(solved.generated.layout == nil)
        let failure = try #require(solved.generated.record.failure)
        #expect(failure.kind == .answer)
        #expect(failure.message.contains("sofa-1"), "\(failure.message)")
        #expect(solved.generated.record.solverSeconds != nil)
    }

    @Test func intentGeneratorClassifiesFailuresAsTheDirectOneDoes() async throws {
        for (name, error, kind) in DirectLayoutGeneratorTests.classifications {
            let intent = await IntentGenerator(
                modelName: "s", model: ScriptedLanguageModel([.failure(error)]), attachPlanImage: false
            ).generate(room: room, brief: brief)
            let direct = await DirectLayoutGenerator(
                modelName: "s", model: ScriptedLanguageModel([.failure(error)]), attachPlanImage: false
            ).generate(room: room, brief: brief)
            #expect(intent.intent == nil, "\(name)")
            #expect(intent.record.failure?.kind == kind, "\(name)")
            #expect(intent.record.failure == direct.record.failure, "\(name)")
            #expect(intent.record.rawJSON == direct.record.rawJSON, "\(name)")
        }

        // An answer that does not decode is kept word for word, as on the direct path.
        let reply = "this is not JSON {"
        let malformed = await IntentGenerator(
            modelName: "s", model: ScriptedLanguageModel(responses: [reply]), attachPlanImage: false
        ).generate(room: room, brief: brief)
        #expect(malformed.record.failure?.kind == .answer)
        #expect(malformed.record.rawJSON == reply)

        // An answer whose every item is dropped is the model's unusable answer.
        let dropped = ScriptedProposals.livingRectIntent.replacingOccurrences(
            of: #""kind": "(sofa|tvStand|tv|coffeeTable|rug|floorLamp|ceilingLight)""#, with: #""kind": "hovercraft""#,
            options: .regularExpression)
        let empty = await IntentGenerator(
            modelName: "s", model: ScriptedLanguageModel(responses: [dropped]), attachPlanImage: false
        ).generate(room: room, brief: brief)
        #expect(empty.intent == nil)
        #expect(empty.record.failure?.kind == .answer)
        #expect(empty.record.failure?.message.contains("no items") == true)
        #expect(
            empty.record.failure?.message.contains(
                "\(empty.record.issues.count) issues, the first at /items/0/kind: is 'hovercraft'") == true,
            "\(empty.record.failure?.message ?? "")")
        #expect(empty.droppedItemIDs.count == 7)
        #expect(empty.droppedRelations == Array(0...6))

        // A descriptor's classifier decides first, as it does for the direct generator.
        struct ProviderError: Error {}
        let model = ScriptedLanguageModel([.failure(ProviderError())])
        let descriptor = ModelDescriptor(
            name: "provider", billing: .api, concurrency: 1, make: { model },
            classifyFailure: { $0 is ProviderError ? .setup : nil })
        let record = try await IntentGenerator(descriptor: descriptor, attachPlanImage: false)
            .generate(room: room, brief: brief).record
        #expect(record.failure?.kind == .setup)
        #expect(record.model == "provider")
    }

    @Test func anOtherItemAndAnAroundWithoutATableAreDropped() throws {
        var proposal = try proposal()
        proposal.items.append(proposal.items[5])
        proposal.items[7].id = "thing-1"
        proposal.items[7].kind = "other"
        proposal.relations.append(
            ProposedRelation(kind: "around", items: ["floor-lamp-1"], target: "door-1", targetKind: "opening"))
        let converted = proposal.converted(for: room, brief: brief)
        #expect(converted.droppedItemIDs == ["thing-1"])
        #expect(converted.issues.contains { $0.path == "/items/7/kind" && $0.problem.contains("no typical size") })
        #expect(converted.droppedRelations == [7])
        #expect(converted.issues.contains { $0.path == "/relations/7/targetKind" })
        #expect(!IntentProposal.generationSchema.debugDescription.isEmpty)
        #expect(!ProposedItemIntent.kinds.contains("other"))
    }

    @Test func aSolveKeepsTheReasonsForWhatItLeftOut() async throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "Video calls.", roomType: .homeOffice, requiredZones: [.work], requiredKinds: [.desk], keptItems: [])
        let generated = await IntentGenerator(
            modelName: "scripted",
            model: ScriptedLanguageModel(responses: [ScriptedProposals.officeSmallIntentWithAWideShelf]),
            attachPlanImage: false
        ).generate(room: room, brief: brief)
        #expect(generated.intent?.items.contains { $0.id == "bookshelf-2" } == true, "\(generated.record.issues)")
        let options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        let solved = await generated.solved(room: room, options: options)
        let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
        #expect(!layout.items.contains { $0.id == "bookshelf-2" })
        #expect(solved.generated.solverDroppedItemIDs == ["bookshelf-2"])
        let issue = try #require(solved.generated.record.issues.first { $0.path == "/items/bookshelf-2" })
        #expect(!issue.problem.isEmpty)
        let output = try #require(solved.output)
        #expect(solved.generated.record.issues.filter { $0.path == "/solver" }.map(\.problem) == output.notes)
    }

    @Test func aCanceledSolveIsATransportFailureWithNoLayout() async throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "Video calls.", roomType: .homeOffice, requiredZones: [.work], requiredKinds: [.desk], keptItems: [])
        let generated = await IntentGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [ScriptedProposals.officeSmallIntent]),
            attachPlanImage: false
        ).generate(room: room, brief: brief)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await generated.solved(room: room)
        }
        let solved = await task.value
        #expect(solved.generated.layout == nil)
        #expect(
            solved.generated.record.failure
                == GenerationRecord.Failure(kind: .transport, message: LayoutSolver.canceledNote))
        #expect(solved.output?.layouts.isEmpty == true)
        #expect(solved.output?.notes == [LayoutSolver.canceledNote])
        #expect(solved.generated.record.solverSeconds != nil)
    }
}
