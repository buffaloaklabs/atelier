import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The wall and floor finishes a designer proposes when asked (decisions 1267 and 1268): the wire, its conversion, the
/// prompt's section and both paths to a layout.
struct SurfaceProposalTests {
    private struct Boom: Error {}

    private struct CaseFile: Decodable {
        var room: String
        var brief: DesignBrief
    }

    private let catalog = FixtureCatalog(root: fixturesRoot)

    private func movieNights() throws -> (room: Room, brief: DesignBrief) {
        let caseURL = repositoryRoot.appending(path: "Evals/cases/living-rect--family-movie-nights.case.json")
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: caseURL))
        return (try catalog.room(file.room), file.brief)
    }

    private func shippedPlaybook() throws -> Playbook {
        try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
    }

    private static func wall(
        _ id: String, _ hex: String = "#F2EDE4", kind: String = "paint", name: String? = nil
    ) -> WallFinishProposalWire {
        WallFinishProposalWire(wallID: id, kind: kind, colorHex: hex, name: name)
    }

    /// A designer's paint of `hex`.
    private static func paint(_ hex: String, name: String? = nil) -> SurfaceFinish {
        SurfaceFinish(kind: .paint, color: LabColor(srgbHex: hex), name: name, source: .designer)
    }

    private static func adding(_ fields: String, to json: String) -> String {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(trimmed.hasSuffix("}"))
        return "\(trimmed.dropLast()),\n \(fields)}"
    }

    private static let finishesJSON = """
        "finishes": {"floor": {"kind": "wood", "colorHex": "#5C4033", "name": "Dark walnut"},
                     "walls": [{"wallID": "wall-3", "kind": "paint", "colorHex": "#4F6B57", "name": "Deep sage"}]}
        """

    // MARK: Conversion

    @Test func everyBadProposalIsDroppedWithANote() throws {
        var room = try catalog.room("living-rect")
        // Wall 4 is already the white proposed for it below, by another name.
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(
                wallID: "wall-4",
                finish: SurfaceFinish(
                    kind: .paint, color: LabColor(srgbHex: "#FFFFFF"), name: "Made-up White", source: .lab))
        ])
        let long = String(repeating: "a", count: SurfaceFinish.maximumTextLength + 1)
        let proposal = SurfaceProposalWire(
            floor: FinishProposalWire(kind: "lava", colorHex: "#5C4033", name: nil),
            walls: [
                Self.wall("wall-1", kind: "velvet"),
                Self.wall("wall-1", "not-hex"),
                Self.wall("wall-9"),
                Self.wall("wall-1", name: long),
                Self.wall("wall-2", "#4F6B57", name: "Sage"),
                Self.wall("wall-1", name: "Oat"),
                Self.wall("wall-1", "#4F6B57", name: "Sage"),
                Self.wall("wall-3", "#7A1F1F"),
                Self.wall("wall-4", "#FFFFFF"),
            ])
        let (finishes, issues) = SurfaceConversion.convert(proposal, for: room)
        #expect(
            finishes.surfaces
                == RoomSurfaces(wallFinishes: [
                    WallFinish(wallID: "wall-1", finish: Self.paint("#F2EDE4", name: "Oat")),
                    WallFinish(wallID: "wall-2", finish: Self.paint("#4F6B57", name: "Sage")),
                ]))
        #expect(
            issues.map(\.path) == [
                "/finishes/floor/kind", "/finishes/walls/0/kind", "/finishes/walls/1/colorHex",
                "/finishes/walls/2/wallID", "/finishes/walls/3/name", "/finishes/walls/6/wallID",
                "/finishes/walls/7", "/finishes/walls/8",
            ])
        #expect(issues.allSatisfy { $0.problem.hasSuffix("the finish was dropped") }, "\(issues)")
    }

    /// The one place an answer could name a built-in is a wall's ID, where it is no wall (decision 1379).
    @Test func aFinishProposedForABuiltInIsDropped() throws {
        let room = try catalog.room("dining-cabinets")
        let named = ["island-1", "baseCabinet-1", "baseCabinet-1 to baseCabinet-4"]
        let proposal = SurfaceProposalWire(floor: nil, walls: named.map { Self.wall($0) } + [Self.wall("wall-2")])
        let (finishes, issues) = SurfaceConversion.convert(proposal, for: room)
        #expect(finishes.surfaces?.wallFinishes.map(\.wallID) == ["wall-2"])
        #expect(issues.map(\.path) == (0..<3).map { "/finishes/walls/\($0)/wallID" })
        for (id, issue) in zip(named, issues) {
            #expect(issue.problem.hasPrefix("names unknown wall '\(id)'"), "\(issue)")
        }
    }

    @Test func aFloorIsDroppedForEachOfItsFaults() throws {
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: LabColor(srgbHex: "#5C4033"), source: .lab))
        let long = String(repeating: "a", count: SurfaceFinish.maximumTextLength + 1)
        for (floor, path) in [
            (FinishProposalWire(kind: "wood", colorHex: "brown", name: nil), "/finishes/floor/colorHex"),
            (FinishProposalWire(kind: "wood", colorHex: "#A0663A", name: long), "/finishes/floor/name"),
            (FinishProposalWire(kind: "wood", colorHex: "#5C4033", name: "Walnut"), "/finishes/floor"),
        ] {
            let (finishes, issues) = SurfaceConversion.convert(
                SurfaceProposalWire(floor: floor, walls: []), for: room)
            #expect(finishes == ConvertedFinishes())
            #expect(issues.map(\.path) == [path])
        }
        // Another kind in the same color is a change, and so is a color the room's finish hides or does not record.
        let tile = FinishProposalWire(kind: "tile", colorHex: "#5C4033", name: nil)
        #expect(
            SurfaceConversion.convert(SurfaceProposalWire(floor: tile, walls: []), for: room).finishes.surfaces?.floor
                == SurfaceFinish(kind: .tile, color: LabColor(srgbHex: "#5C4033"), source: .designer))
        room.surfaces?.floor?.color = nil
        let wood = FinishProposalWire(kind: "wood", colorHex: "#5C4033", name: nil)
        #expect(
            SurfaceConversion.convert(SurfaceProposalWire(floor: wood, walls: []), for: room).issues.isEmpty)
    }

    /// A strict schema makes every field required, so a floor left alone arrives with empty fields.
    @Test func aFloorWithNoColorIsLeftAsItIsWithoutANote() throws {
        let room = try catalog.room("living-rect")
        for hex in ["", "  "] {
            let floor = FinishProposalWire(kind: "wood", colorHex: hex, name: "")
            let result = SurfaceConversion.convert(SurfaceProposalWire(floor: floor, walls: []), for: room)
            #expect(result.finishes == ConvertedFinishes())
            #expect(result.issues.isEmpty)
        }
    }

    @Test func aColorUnderTheRoomsImageIsAChange() throws {
        var room = try catalog.room("living-rect")
        room.surfaces = RoomSurfaces(
            walls: SurfaceFinish(
                kind: .paint, color: LabColor(srgbHex: "#F2EDE4"), source: .hex,
                image: SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png)))
        let result = SurfaceConversion.convert(
            SurfaceProposalWire(floor: nil, walls: [Self.wall("wall-1")]), for: room)
        #expect(result.issues.isEmpty)
        #expect(result.finishes.surfaces?.wallFinishes.map(\.wallID) == ["wall-1"])
    }

    @Test func convertedFinishesAreTheDesignersAndHoldNoImage() throws {
        let room = try catalog.room("living-rect")
        let proposal = SurfaceProposalWire(
            floor: FinishProposalWire(kind: "wood", colorHex: "#5C4033", name: "Dark walnut"),
            walls: room.walls.map { Self.wall($0.id, $0.id == "wall-3" ? "#4F6B57" : "#F2EDE4") })
        let (finishes, issues) = SurfaceConversion.convert(proposal, for: room)
        #expect(issues.isEmpty)
        let surfaces = try #require(finishes.surfaces)
        let all = [surfaces.floor, surfaces.walls].compactMap { $0 } + surfaces.wallFinishes.map(\.finish)
        #expect(all.count == 3)
        #expect(all.allSatisfy { $0.source == .designer && $0.image == nil && $0.lrv == nil && $0.color != nil })
    }

    /// The name is a model's text that is stored and shown: one line, without control characters.
    @Test func aNameIsStoredAsOneCleanLine() throws {
        let room = try catalog.room("living-rect")
        func name(_ text: String?) -> String? {
            SurfaceConversion.convert(
                SurfaceProposalWire(floor: nil, walls: [Self.wall("wall-1", name: text)]), for: room
            ).finishes.surfaces?.wallFinishes.first?.finish.name
        }
        #expect(name("  Warm\n\n## white\u{7}\u{202E} ") == "Warm ## white")
        #expect(name(" \n ") == nil)
        #expect(name(nil) == nil)
        let longest = String(repeating: "a", count: SurfaceFinish.maximumTextLength)
        #expect(name(longest) == longest)
    }

    @Test func aFullSetOfWallsBecomesWallsAndAnAccent() throws {
        let room = try catalog.room("living-rect")
        // The accent is listed first; the walls are out of order.
        let proposal = SurfaceProposalWire(
            floor: nil,
            walls: [Self.wall("wall-3", "#4F6B57")]
                + room.walls.reversed().filter { $0.id != "wall-3" }.map { Self.wall($0.id) })
        let (finishes, issues) = SurfaceConversion.convert(proposal, for: room)
        #expect(issues.isEmpty)
        #expect(
            finishes.surfaces
                == RoomSurfaces(
                    walls: Self.paint("#F2EDE4"),
                    wallFinishes: [WallFinish(wallID: "wall-3", finish: Self.paint("#4F6B57"))]))

        let one = SurfaceConversion.convert(
            SurfaceProposalWire(floor: nil, walls: room.walls.map { Self.wall($0.id) }), for: room)
        #expect(one.finishes.surfaces == RoomSurfaces(walls: Self.paint("#F2EDE4")))
    }

    @Test func aPartialSetOfWallsIsListedInWallOrder() throws {
        let room = try catalog.room("living-rect")
        let (finishes, _) = SurfaceConversion.convert(
            SurfaceProposalWire(floor: nil, walls: [Self.wall("wall-3"), Self.wall("wall-1")]), for: room)
        #expect(finishes.surfaces?.walls == nil)
        #expect(finishes.surfaces?.wallFinishes.map(\.wallID) == ["wall-1", "wall-3"])
    }

    @Test func nothingKeptLeavesTheLayoutsVersion() throws {
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let (finishes, issues) = SurfaceConversion.convert(
            SurfaceProposalWire(floor: nil, walls: [Self.wall("wall-9")]), for: room)
        #expect(issues.count == 1)
        #expect(finishes.applying(to: layout) == layout)
        let applied = ConvertedFinishes(surfaces: RoomSurfaces(walls: Self.paint("#F2EDE4"))).applying(to: layout)
        #expect(applied.schemaVersion == 9)
        #expect(throws: Never.self) { try applied.validated(in: room) }
    }

    // MARK: Prompts and schemas

    /// The schemas a call asking for coverings alone sends, held to digests: they are part of a recorded run's prompt, so
    /// a change here changes the prompt.
    @Test func theCoveringsOnlySchemasArePinned() {
        let schemas = [
            "direct": DirectLayoutPrompt.schemaText(coverings: true, finishes: false),
            "intent": IntentPrompt.schemaText(coverings: true, finishes: false),
        ]
        let digests = schemas.mapValues { SHA256Digest.hex(of: Data($0.utf8)) }
        #expect(
            digests == [
                "direct": "a23da8ae0ed9116ca7dfd07e8623da6644c0ce2b8dd36d91cecaa3bf2a453fe8",
                "intent": "36ff50c74a1a0419faad36620e49ddd69d2cde08c60b3bdb7f57e75f31c4161f",
            ])
    }

    @Test func theUnaskedSchemasAreUnchanged() throws {
        for coverings in [false, true] {
            #expect(
                DirectLayoutPrompt.schemaText(coverings: coverings, finishes: false)
                    == DirectLayoutPrompt.schemaText(coverings: coverings))
            #expect(
                IntentPrompt.schemaText(coverings: coverings, finishes: false)
                    == IntentPrompt.schemaText(coverings: coverings))
            #expect(
                DirectLayoutPrompt.templateText(coverings: coverings, finishes: false)
                    == DirectLayoutPrompt.templateText(coverings: coverings))
            for asked in [
                DirectLayoutPrompt.schemaText(coverings: coverings, finishes: true),
                IntentPrompt.schemaText(coverings: coverings, finishes: true),
                DirectLayoutPrompt.templateText(coverings: coverings, finishes: true),
                IntentPrompt.templateText(coverings: coverings, finishes: true),
            ] {
                #expect(asked.contains("\"finishes\""))
                #expect(asked.contains("\"coverings\"") == coverings)
            }
            #expect(!DirectLayoutPrompt.schemaText(coverings: coverings).contains("\"finishes\""))
            #expect(!IntentPrompt.schemaText(coverings: coverings).contains("\"finishes\""))
        }
        // The goldens hold the unasked text and schema.
        let (room, brief) = try movieNights()
        let golden = repositoryRoot.appending(path: "Tests/AtelierDesignerTests/Golden")
        #expect(
            DirectLayoutPrompt.caseText(room: room, brief: brief, finishes: false)
                + "=== schema ===\n\(DirectLayoutPrompt.schemaText(coverings: false, finishes: false))\n"
                == (try String(
                    contentsOf: golden.appending(path: "living-rect--family-movie-nights.txt"), encoding: .utf8)))
        #expect(
            IntentPrompt.caseText(room: room, brief: brief, finishes: false)
                + "=== schema ===\n\(IntentPrompt.schemaText(coverings: false, finishes: false))\n"
                == (try String(
                    contentsOf: golden.appending(path: "living-rect--family-movie-nights.intent.txt"),
                    encoding: .utf8)))
    }

    @Test func theProposalSectionListsWallsAndPalette() throws {
        let (room, original) = try movieNights()
        var brief = original
        brief.profileID = "japandi"
        let playbook = try shippedPlaybook()
        let japandi = try #require(playbook.profile(id: "japandi"))
        let section = AppearancePromptSection.proposalSection(
            room: room, selection: PlaybookSection.selection(for: brief, playbook: playbook))
        #expect(section.id == "finishes")
        #expect(section.title == "Wall and floor colors")
        for wall in room.walls {
            #expect(section.body.contains("\n- \(wall.id): \(Length.feetAndInches(wall.length)) long"))
        }
        for color in japandi.palette { #expect(section.body.contains("\(color.name) (\(color.hex))")) }
        for material in japandi.materials { #expect(section.body.contains(material)) }
        #expect(section.body.contains("American English"))
        #expect(section.body.contains("at most \(SurfaceConversion.maximumDistinctWallFinishes) different"))

        let bare = AppearancePromptSection.proposalSection(room: room, selection: nil)
        #expect(!bare.body.contains("Palette"))

        for coverings in [false, true] {
            let expected = (coverings ? ["coverings"] : []) + ["finishes", "furniture"]
            for ids in [
                DirectLayoutPrompt.sections(
                    room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: true
                ).map(\.id),
                IntentPrompt.sections(
                    room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: true
                ).map(\.id),
            ] {
                let end = try #require(ids.firstIndex(of: "furniture"))
                #expect(Array(ids[...end].suffix(expected.count)) == expected)
                #expect(ids.count { $0 == "finishes" } == 1)
            }
        }
    }

    @Test func finishesBringTheAppearanceSection() throws {
        let (bare, brief) = try movieNights()
        var room = bare
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, color: LabColor(l: 30, a: 10, b: 25), name: "Made-up Walnut", source: .lab))
        let given = AppearanceNotes(lines: [AppearanceNotes.Line(group: .floor, text: "Floor: the caller's words.")])
        func prompts(_ room: Room, finishes: Bool, appearance: AppearanceNotes?) -> [String] {
            [
                DirectLayoutPrompt.caseText(room: room, brief: brief, finishes: finishes, appearance: appearance),
                IntentPrompt.caseText(room: room, brief: brief, finishes: finishes, appearance: appearance),
            ]
        }
        let heading = "## \(AppearancePromptSection.title)\n"
        for prompt in prompts(room, finishes: true, appearance: nil) {
            #expect(prompt.components(separatedBy: heading).count == 2)
            #expect(prompt.contains("\nFloor: wood, dark brown (LRV 6), named \"Made-up Walnut\".\n"))
        }
        // Notes that say nothing are no notes.
        #expect(
            prompts(room, finishes: true, appearance: AppearanceNotes(lines: []))
                == prompts(room, finishes: true, appearance: nil))
        // The caller's own notes stand alone.
        for prompt in prompts(room, finishes: true, appearance: given) {
            #expect(prompt.components(separatedBy: heading).count == 2)
            #expect(prompt.contains("\nFloor: the caller's words.\n"))
            #expect(!prompt.contains("Made-up Walnut"))
        }
        // Without finishes nothing is added, and a room with nothing recorded has nothing to say.
        for prompt in prompts(room, finishes: false, appearance: nil) + prompts(bare, finishes: true, appearance: nil) {
            #expect(!prompt.contains(heading))
        }
    }

    // MARK: Both paths

    @Test func aScriptedProposalReachesTheLayout() async throws {
        let coveringsJSON = #""coverings": [{"openingID": "window-1", "type": "honeycomb", "mount": "inside"}]"#
        for coverings in [false, true] {
            let fields = (coverings ? [coveringsJSON] : []) + [Self.finishesJSON]
            let added = fields.joined(separator: ",\n ")

            let (room, brief) = try movieNights()
            let model = ScriptedLanguageModel(responses: [Self.adding(added, to: ScriptedProposals.livingRect)])
            let direct = await DirectLayoutGenerator(
                modelName: "scripted", model: model, attachPlanImage: false, coverings: coverings, finishes: true
            ).generate(room: room, brief: brief)
            #expect(direct.record.failure == nil)
            #expect(direct.record.issues.isEmpty, "\(direct.record.issues)")
            try expectProposal(in: try #require(direct.layout), room: room, coverings: coverings)
            #expect(model.requests.first?.prompt.contains("## Wall and floor colors") == true)

            let office = try catalog.room("office-small")
            let officeBrief = DesignBrief(
                text: "A quiet office for video calls.", roomType: .homeOffice, requiredZones: [], requiredKinds: [],
                keptItems: [])
            let intentModel = ScriptedLanguageModel(responses: [
                Self.adding(added, to: ScriptedProposals.officeSmallIntent)
            ])
            let generated = await IntentGenerator(
                modelName: "scripted", model: intentModel, attachPlanImage: false, coverings: coverings, finishes: true
            ).generate(room: office, brief: officeBrief)
            #expect(generated.record.issues.isEmpty, "\(generated.record.issues)")
            #expect(intentModel.requests.first?.prompt.contains("## Wall and floor colors") == true)
            var options = SolverOptions()
            options.evaluationBudget = 150
            let solved = await generated.solved(room: office, options: options)
            let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
            try expectProposal(in: layout, room: office, coverings: coverings)
        }
    }

    /// The intent path validates the solver's layout again with each proposal in it, as the direct path validates its
    /// answer: one that does not hold is left out with an issue, and the furniture and the other are kept (decision 1503).
    @Test func anInvalidProposalOnTheIntentPathIsLeftOut() async throws {
        let office = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "A quiet office.", roomType: .homeOffice, requiredZones: [], requiredKinds: [], keptItems: [])
        var record = GenerationRecord(model: "scripted", path: "intent", startedAt: Date(), latencySeconds: 0)
        record.rawJSON = Self.adding(
            #""coverings": [{"openingID": "window-1", "type": "roller"}], "# + Self.finishesJSON,
            to: ScriptedProposals.officeSmallIntent)
        var generated = GeneratedIntent.recorded(record, room: office, brief: brief, coverings: true, finishes: true)
        generated.convertedFinishes = ConvertedFinishes(
            surfaces: RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: Self.paint("#4F6B57"))]))
        var options = SolverOptions()
        options.evaluationBudget = 150
        let solved = await generated.solved(room: office, options: options)
        let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
        #expect(throws: Never.self) { try layout.validated(in: office) }
        #expect(layout.proposedSurfaces == nil)
        #expect(layout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(!layout.items.isEmpty)
        let issue = try #require(solved.generated.record.issues.first { $0.path == "/finishes" })
        #expect(issue.problem.contains("wall-9"), "\(issue.problem)")
        #expect(solved.generated.record.failure == nil)
    }

    private func expectProposal(in layout: Layout, room: Room, coverings: Bool) throws {
        #expect(layout.schemaVersion == 9)
        #expect(throws: Never.self) { try layout.validated(in: room) }
        #expect(
            layout.proposedSurfaces
                == RoomSurfaces(
                    floor: SurfaceFinish(
                        kind: .wood, color: LabColor(srgbHex: "#5C4033"), name: "Dark walnut", source: .designer),
                    wallFinishes: [
                        WallFinish(wallID: "wall-3", finish: Self.paint("#4F6B57", name: "Deep sage"))
                    ]))
        #expect(layout.proposedCoverings?.map(\.openingID) == (coverings ? ["window-1"] : nil))
    }

    @Test func recordedAnswersConvertAgain() throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "A quiet office.", roomType: .homeOffice, requiredZones: [], requiredKinds: [], keptItems: [])
        let coveringsJSON = #""coverings": [{"openingID": "window-1", "type": "roller"}]"#
        for coverings in [false, true] {
            let fields = (coverings ? [coveringsJSON] : []) + [Self.finishesJSON]
            var record = GenerationRecord(model: "scripted", path: "intent", startedAt: Date(), latencySeconds: 0)
            record.rawJSON = Self.adding(
                fields.joined(separator: ",\n "), to: ScriptedProposals.officeSmallIntent)
            let again = GeneratedIntent.recorded(
                record, room: room, brief: brief, coverings: coverings, finishes: true)
            #expect(again.intent != nil)
            #expect(again.record.issues.isEmpty, "\(again.record.issues)")
            #expect(again.convertedFinishes?.surfaces?.floor?.name == "Dark walnut")
            #expect(again.convertedCoverings?.entries.map(\.openingID) == (coverings ? ["window-1"] : nil))
        }
        // An answer without the field is not one to a call that asked for finishes.
        var record = GenerationRecord(model: "scripted", path: "intent", startedAt: Date(), latencySeconds: 0)
        record.rawJSON = ScriptedProposals.officeSmallIntent
        #expect(GeneratedIntent.recorded(record, room: room, brief: brief, finishes: true).intent == nil)
        #expect(GeneratedIntent.recorded(record, room: room, brief: brief).intent != nil)
    }

    @Test func aBadProposalIsNotedAndTheLayoutKept() async throws {
        let (room, brief) = try movieNights()
        let bad = ##""finishes": {"walls": [{"wallID": "wall-9", "kind": "paint", "colorHex": "#F2EDE4"}]}"##
        let model = ScriptedLanguageModel(responses: [Self.adding(bad, to: ScriptedProposals.livingRect)])
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, finishes: true
        ).generate(room: room, brief: brief)
        let layout = try #require(generated.layout)
        #expect(layout.schemaVersion == 1)
        #expect(layout.proposedSurfaces == nil)
        #expect(generated.record.issues.map(\.path) == ["/finishes/walls/0/wallID"])
    }
}
