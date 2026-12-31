import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

struct CoveringsPromptAndConversionTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)

    private func shippedPlaybook() throws -> Playbook {
        try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
    }

    private func movieNightsBrief(profileID: String? = nil) -> DesignBrief {
        DesignBrief(
            text: "Movies every night.", roomType: .livingRoom, requiredZones: [.media],
            requiredKinds: [.sofa, .tv], keptItems: [], profileID: profileID)
    }

    private func jsonWithCoverings(_ baseJSON: String, coveringsJSON: String) -> String {
        let trimmed = baseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(trimmed.hasSuffix("}"))
        return String(trimmed.dropLast()) + ",\n \"coverings\": \(coveringsJSON)}"
    }

    // MARK: Unasked prompt and schema stay byte-identical

    @Test func unaskedPromptAndSchemaAreByteIdentical() throws {
        let room = try catalog.room("living-rect")
        let caseURL = repositoryRoot.appending(path: "Evals/cases/living-rect--family-movie-nights.case.json")
        struct CaseFile: Decodable {
            var room: String
            var brief: DesignBrief
        }
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: caseURL))
        let playbook = try shippedPlaybook()

        let directDefault =
            DirectLayoutPrompt.caseText(room: room, brief: file.brief) + "=== schema ===\n"
            + "\(DirectLayoutPrompt.schemaText)\n"
        let directFalse =
            DirectLayoutPrompt.caseText(room: room, brief: file.brief, playbook: nil, coverings: false)
            + "=== schema ===\n\(DirectLayoutPrompt.schemaText(coverings: false))\n"
        let directGolden = try String(
            contentsOf: repositoryRoot.appending(
                path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.txt"),
            encoding: .utf8)
        #expect(directDefault == directGolden)
        #expect(directFalse == directGolden)

        let intentDefault =
            IntentPrompt.caseText(room: room, brief: file.brief) + "=== schema ===\n"
            + "\(IntentPrompt.schemaText)\n"
        let intentFalse =
            IntentPrompt.caseText(room: room, brief: file.brief, playbook: nil, coverings: false)
            + "=== schema ===\n\(IntentPrompt.schemaText(coverings: false))\n"
        let intentGolden = try String(
            contentsOf: repositoryRoot.appending(
                path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.intent.txt"),
            encoding: .utf8)
        #expect(intentDefault == intentGolden)
        #expect(intentFalse == intentGolden)

        let styled = movieNightsBrief(profileID: "japandi")
        #expect(
            DirectLayoutPrompt.build(room: room, brief: styled, playbook: playbook, coverings: false)
                == DirectLayoutPrompt.build(room: room, brief: styled, playbook: playbook))
        #expect(
            IntentPrompt.build(room: room, brief: styled, playbook: playbook, coverings: false)
                == IntentPrompt.build(room: room, brief: styled, playbook: playbook))
        #expect(DirectLayoutPrompt.templateText(coverings: false) == DirectLayoutPrompt.templateText)
        #expect(IntentPrompt.templateText(coverings: false) == IntentPrompt.templateText)
        #expect(!DirectLayoutPrompt.schemaText(coverings: false).contains("openingID"))
        #expect(!IntentPrompt.schemaText(coverings: false).contains("openingID"))
        #expect(DirectLayoutPrompt.schemaText(coverings: true).contains("openingID"))
        #expect(IntentPrompt.schemaText(coverings: true).contains("openingID"))
    }

    // MARK: Asked prompt

    @Test func askedPromptListsWindowsInFeetAndInchesCurrentCoveringsAndProfileGuidance() throws {
        var room = try catalog.room("living-rect")
        let doorIndex = try #require(room.openings.firstIndex { $0.id == "door-1" })
        room.openings[doorIndex].glazed = true
        room.openings.append(
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 0.4, width: 1.0, sillHeight: 0,
                height: 2.03))
        room.coverings = [
            OpeningCovering(
                openingID: "window-1",
                covering: WindowCovering(
                    type: .honeycomb, mount: .inside, opacity: .lightFiltering, material: "cellular fabric",
                    color: LabColor(srgbHex: "#F2EDE4"), description: "warm white honeycomb shade",
                    product: CoveringProduct(
                        catalogID: "example-cat", entryID: "entry-1", name: "Secret Catalog Shade Name"),
                    source: .lab))
        ]
        room = try room.validated()

        let playbook = try shippedPlaybook()
        let japandi = try #require(playbook.profile(id: "japandi"))
        let brief = movieNightsBrief(profileID: "japandi")

        for (_, prompt) in [
            DirectLayoutPrompt.build(room: room, brief: brief, playbook: playbook, coverings: true),
            IntentPrompt.build(room: room, brief: brief, playbook: playbook, coverings: true),
        ] {
            #expect(prompt.contains("## Window coverings"))
            #expect(prompt.contains("American English"))
            // Windows and glazed doors, in feet and inches, computed by Core.
            let win1 = try #require(room.opening("window-1"))
            let win2 = try #require(room.opening("window-2"))
            let door1 = try #require(room.opening("door-1"))
            for opening in [door1, win1, win2] {
                #expect(prompt.contains("- \(opening.id):"), "\(opening.id)")
                #expect(prompt.contains("on \(opening.wallID)"))
                #expect(prompt.contains("width \(Length.feetAndInches(opening.width))"))
                #expect(prompt.contains("height \(Length.feetAndInches(opening.height))"))
                #expect(prompt.contains("sill \(Length.feetAndInches(opening.sillHeight))"))
            }
            // Non-coverable passage is omitted from the coverings opening list.
            let sectionRange = try #require(prompt.range(of: "## Window coverings"))
            let coveringsSection = String(prompt[sectionRange.lowerBound...])
            #expect(!coveringsSection.contains("- passage-1:"))

            // Current coverings in words, never leaking catalog product names.
            #expect(coveringsSection.contains("window-1: honeycomb, light filtering, inside mount"))
            #expect(coveringsSection.contains("cellular fabric"))
            #expect(coveringsSection.contains("warm white honeycomb shade"))
            #expect(!prompt.contains("Secret Catalog Shade Name"))

            // Profile palette, materials and covering guidance via includeCoveringGuidance: true.
            for color in japandi.palette {
                #expect(coveringsSection.contains("\(color.name) (\(color.hex))"), "\(color.name)")
            }
            for material in japandi.materials {
                #expect(coveringsSection.contains(material), "\(material)")
            }
            for entry in japandi.coveringGuidance ?? [] {
                #expect(coveringsSection.contains(entry.text), "\(entry.text)")
            }
        }
    }

    // MARK: Conversion on both paths

    @Test func scriptedAnswerWithCoveringsConvertsOnDirectPath() async throws {
        var room = try catalog.room("living-rect")
        let doorIndex = try #require(room.openings.firstIndex { $0.id == "door-1" })
        room.openings[doorIndex].glazed = true
        room = try room.validated()

        let coveringsJSON = """
            [
              {"openingID": "window-2", "type": "none"},
              {"openingID": "window-1", "type": "drapery", "mount": "outside", "opacity": "lightFiltering",
               "material": "linen", "colorHex": "#F2EDE4", "description": "Warm white linen drapery",
               "length": "floor"},
              {"openingID": "door-1", "type": "roller", "mount": "onDoor", "opacity": "roomDarkening",
               "material": "screen", "colorHex": "#E8DCC8", "description": "Woven door roller shade"}
            ]
            """
        let answer = jsonWithCoverings(ScriptedProposals.livingRect, coveringsJSON: coveringsJSON)
        let model = ScriptedLanguageModel(responses: [answer])
        let generator = DirectLayoutGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, coverings: true)
        let generated = await generator.generate(room: room, brief: movieNightsBrief())

        #expect(generated.record.failure == nil)
        #expect(generated.record.issues.isEmpty, "\(generated.record.issues)")
        let layout = try #require(generated.layout)
        #expect(layout.schemaVersion == 5)
        #expect(throws: Never.self) { try layout.validated(in: room) }
        // Sorted in room.openings order: door-1, window-1, window-2.
        let proposed = try #require(layout.proposedCoverings)
        #expect(proposed.map(\.openingID) == ["door-1", "window-1", "window-2"])
        #expect(proposed[0].covering.type == .roller)
        #expect(proposed[0].covering.mount == .onDoor)
        #expect(proposed[0].covering.source == .designer)
        #expect(proposed[1].covering.type == .drapery)
        #expect(proposed[1].covering.length == .floor)
        #expect(proposed[1].covering.color == LabColor(srgbHex: "#F2EDE4"))
        #expect(proposed[1].covering.source == .designer)
        #expect(proposed[2].covering.type == .none)
        #expect(proposed[2].covering.source == .designer)
        #expect(model.requests.first?.prompt.contains("## Window coverings") == true)
    }

    @Test func scriptedAnswerWithCoveringsConvertsOnIntentPath() async throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "A quiet office for video calls.", roomType: .homeOffice, requiredZones: [], requiredKinds: [],
            keptItems: [])
        let windowIDs = room.openings.filter(\.canTakeCovering).map(\.id)
        let firstWindow = try #require(windowIDs.first)
        let coveringsJSON = """
            [
              {"openingID": "\(firstWindow)", "type": "honeycomb", "mount": "inside",
               "opacity": "lightFiltering", "material": "cellular fabric", "colorHex": "#EFECE6",
               "description": "Warm white inside-mount cellular shade"}
            ]
            """
        let answer = jsonWithCoverings(ScriptedProposals.officeSmallIntent, coveringsJSON: coveringsJSON)
        let model = ScriptedLanguageModel(responses: [answer])
        let generator = IntentGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, coverings: true)
        let generated = await generator.generate(room: room, brief: brief)

        #expect(generated.record.failure == nil)
        #expect(generated.record.issues.isEmpty, "\(generated.record.issues)")
        var options = SolverOptions()
        options.evaluationBudget = 150
        let solved = await generated.solved(room: room, options: options)
        let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
        #expect(layout.schemaVersion == 5)
        #expect(throws: Never.self) { try layout.validated(in: room) }
        let proposed = try #require(layout.proposedCoverings)
        #expect(proposed.map(\.openingID) == [firstWindow])
        #expect(proposed[0].covering.type == .honeycomb)
        #expect(proposed[0].covering.source == .designer)
        #expect(proposed[0].covering.color == LabColor(srgbHex: "#EFECE6"))
        #expect(model.requests.first?.prompt.contains("## Window coverings") == true)
    }

    @Test func invalidAndUnknownCoveringsAreDroppedWithNotesWhileKeepingLayout() async throws {
        let room = try catalog.room("living-rect")
        // door-1 in living-rect is NOT glazed; invalid entries on window-1 are dropped before a valid honeycomb.
        let coveringsJSON = """
            [
              {"openingID": "window-99", "type": "roller"},
              {"openingID": "door-1", "type": "roller", "mount": "onDoor"},
              {"openingID": "window-1", "type": "roller", "length": "floor"},
              {"openingID": "window-1", "type": "honeycomb", "mount": "onDoor"},
              {"openingID": "window-1", "type": "honeycomb", "colorHex": "not-hex"},
              {"openingID": "window-1", "type": "shutter"},
              {"openingID": "window-1", "type": "vertical"},
              {"openingID": "window-1", "type": "honeycomb", "mount": "inside", "opacity": "lightFiltering",
               "material": "linen", "colorHex": "#F2EDE4"},
              {"openingID": "window-1", "type": "roller"}
            ]
            """
        let answer = jsonWithCoverings(ScriptedProposals.livingRect, coveringsJSON: coveringsJSON)
        let model = ScriptedLanguageModel(responses: [answer])
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, coverings: true
        ).generate(room: room, brief: movieNightsBrief())

        let layout = try #require(generated.layout)
        #expect(throws: Never.self) { try layout.validated(in: room) }
        #expect(layout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(layout.proposedCoverings?.first?.covering.type == .honeycomb)

        let paths = generated.record.issues.map(\.path)
        #expect(paths.contains("/coverings/0/openingID"))
        #expect(paths.contains("/coverings/1/openingID"))
        #expect(paths.contains("/coverings/2/length"))
        #expect(paths.contains("/coverings/3/mount"))
        #expect(paths.contains("/coverings/4/colorHex"))
        #expect(paths.contains("/coverings/5/type"))
        #expect(paths.contains("/coverings/6/type"))
        #expect(paths.contains("/coverings/8/openingID"))
        let issues = generated.record.issues
        #expect(issues[1].problem.contains("glass"))
        #expect(issues[2].problem.contains("drapery"))
    }

    @Test func aValidDraperyOverIsKeptAndAnInvalidOneIsDroppedWithANoteKeepingTheMainLayer() async throws {
        let room = try catalog.room("living-rect")
        let coveringsJSON = """
            [
              {"openingID": "window-1", "type": "roman", "mount": "inside", "material": "linen",
               "overType": "drapery", "overMount": "outside", "overOpacity": "lightFiltering",
               "overMaterial": "linen", "overColorHex": "#F2EDE4", "overLength": "floor",
               "overDescription": "Warm white linen drapery, floor length"},
              {"openingID": "window-2", "type": "roller", "overType": "roller"}
            ]
            """
        let answer = jsonWithCoverings(ScriptedProposals.livingRect, coveringsJSON: coveringsJSON)
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [answer]), attachPlanImage: false,
            coverings: true
        ).generate(room: room, brief: movieNightsBrief())

        let layout = try #require(generated.layout)
        #expect(layout.schemaVersion == 6)
        #expect(throws: Never.self) { try layout.validated(in: room) }
        let proposed = try #require(layout.proposedCoverings)
        #expect(proposed.map(\.openingID) == ["window-1", "window-2"])
        let over = try #require(proposed[0].over)
        #expect(over.type == .drapery && over.length == .floor && over.source == .designer)
        #expect(over.color == LabColor(srgbHex: "#F2EDE4"))
        #expect(proposed[1].covering.type == .roller)
        #expect(proposed[1].over == nil)
        let issues = generated.record.issues
        #expect(issues.map(\.path) == ["/coverings/1/overType"])
        #expect(issues[0].problem.contains("the drapery over it was dropped"))
    }

    @Test func aDraperyOverNoneOrWithABadFieldIsDroppedAndTheMainLayerKept() async throws {
        let room = try catalog.room("living-rect")
        let coveringsJSON = """
            [
              {"openingID": "window-1", "type": "none", "overType": "drapery"},
              {"openingID": "window-2", "type": "honeycomb", "overType": "drapery", "overLength": "ankle"}
            ]
            """
        let answer = jsonWithCoverings(ScriptedProposals.livingRect, coveringsJSON: coveringsJSON)
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [answer]), attachPlanImage: false,
            coverings: true
        ).generate(room: room, brief: movieNightsBrief())
        let proposed = try #require(generated.layout?.proposedCoverings)
        #expect(proposed.map(\.covering.type) == [.none, .honeycomb])
        #expect(proposed.allSatisfy { $0.over == nil })
        #expect(generated.record.issues.map(\.path) == ["/coverings/0/overType", "/coverings/1/over/length"])
    }

    @Test func allDroppedCoveringsLeaveLayoutAtVersionOne() async throws {
        let room = try catalog.room("living-rect")
        let coveringsJSON = #"[{"openingID": "door-1", "type": "roller"}]"#
        let answer = jsonWithCoverings(ScriptedProposals.livingRect, coveringsJSON: coveringsJSON)
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: ScriptedLanguageModel(responses: [answer]), attachPlanImage: false,
            coverings: true
        ).generate(room: room, brief: movieNightsBrief())

        let layout = try #require(generated.layout)
        #expect(layout.proposedCoverings == nil)
        #expect(layout.schemaVersion == 1)
        #expect(generated.record.issues.map(\.path) == ["/coverings/0/openingID"])
    }
}
