import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// The design playbook and a design profile in the planner prompts.
struct PlaybookPromptTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)
    private let playbook: Playbook

    /// `nil` for no profile, then every shipped profile's ID, read from the playbook so a new profile is checked too.
    private var profileIDs: [String?] {
        [nil] + playbook.profiles.map(\.id)
    }

    init() throws {
        playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
    }

    private struct CaseFile: Decodable {
        var room: String
        var brief: DesignBrief
    }

    /// Every eval case's room and brief, by the case's file name.
    private func cases() throws -> [(name: String, room: Room, brief: DesignBrief)] {
        let directory = repositoryRoot.appending(path: "Evals/cases")
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".case.json") }.sorted()
        return try names.map { name in
            let file = try ContractCoding.decoder.decode(
                CaseFile.self, from: Data(contentsOf: directory.appending(path: name)))
            return (name, try catalog.room(file.room), file.brief)
        }
    }

    private func movieNights() throws -> (room: Room, brief: DesignBrief) {
        let found = try #require(try cases().first { $0.name == "living-rect--family-movie-nights.case.json" })
        return (found.room, found.brief)
    }

    private func briefUnder(_ profileID: String?, _ brief: DesignBrief) -> DesignBrief {
        var brief = brief
        brief.profileID = profileID
        return brief
    }

    @Test func withoutAPlaybookEveryPromptIsByteIdentical() throws {
        let (room, brief) = try movieNights()
        let direct =
            DirectLayoutPrompt.caseText(room: room, brief: brief, playbook: nil) + "=== schema ===\n"
            + "\(DirectLayoutPrompt.schemaText)\n"
        let directGolden = try String(
            contentsOf: repositoryRoot.appending(
                path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.txt"), encoding: .utf8)
        #expect(direct == directGolden)
        let intent =
            IntentPrompt.caseText(room: room, brief: brief, playbook: nil) + "=== schema ===\n"
            + "\(IntentPrompt.schemaText)\n"
        let intentGolden = try String(
            contentsOf: repositoryRoot.appending(
                path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.intent.txt"),
            encoding: .utf8)
        #expect(intent == intentGolden)
        #expect(
            DirectLayoutPrompt.sections(room: room, brief: brief, playbook: nil).map(\.id) == [
                "room", "brief", "requirements", "rules", "furniture", "procedure",
            ])
        // A brief naming a profile changes nothing without a playbook.
        let named = briefUnder("japandi", brief)
        #expect(
            DirectLayoutPrompt.build(room: room, brief: named, playbook: nil)
                == DirectLayoutPrompt.build(room: room, brief: brief))
        #expect(
            IntentPrompt.build(room: room, brief: named, playbook: nil) == IntentPrompt.build(room: room, brief: brief))
    }

    @Test func thePlaybookFollowsTheRules() throws {
        let (room, brief) = try movieNights()
        let named = briefUnder("japandi", brief)
        #expect(
            DirectLayoutPrompt.sections(room: room, brief: named, playbook: playbook).map(\.id) == [
                "room", "brief", "requirements", "rules", "playbook", "profile", "furniture", "procedure",
            ])
        #expect(
            IntentPrompt.sections(room: room, brief: named, playbook: playbook).map(\.id) == [
                "room", "brief", "requirements", "rules", "playbook", "profile", "furniture", "relations", "procedure",
            ])
        // With no profile, the playbook alone.
        #expect(
            DirectLayoutPrompt.sections(room: room, brief: brief, playbook: playbook).map(\.id) == [
                "room", "brief", "requirements", "rules", "playbook", "furniture", "procedure",
            ])
        let sections = DirectLayoutPrompt.sections(room: room, brief: named, playbook: playbook)
        let practice = try #require(sections.first { $0.id == "playbook" })
        #expect(practice.title == "Design playbook")
        let selection = PlaybookSelection.select(
            from: playbook, roomType: brief.roomType, profile: playbook.profile(id: "japandi"))
        #expect(practice.body.contains(selection.practiceText(constants: .standard, catalog: .standard)))
        #expect(practice.body.contains("In a plan:"))
        let profile = try #require(sections.first { $0.id == "profile" })
        #expect(profile.title == "Design profile: Japandi")
    }

    /// The prompt allows the counts the fit counts as met, whatever fraction or tolerance a bound carries (decision
    /// 1671).
    @Test(
        arguments: [
            (1 - 1e-9, 1 + 1e-9, "exactly 1 rug"), (1 - 1e-9, 1.6, "exactly 1 rug"), (0.6, 2.4, "1 to 2 rugs"),
            (nil, 1e-9, "no rug"), (nil, 1 + 1e-9, "no more than 1 rug"), (1 - 1e-9, nil, "at least 1 rug"),
            (0, nil, "at least 0 rugs"), (1, 2, "1 to 2 rugs"), (1, 1, "exactly 1 rug"),
        ] as [(Double?, Double?, String)])
    func aCountsWordsAreWhatItsTargetAllows(minimum: Double?, maximum: Double?, words: String) {
        let tendency = Tendency(measure: .rugs, minimum: minimum, maximum: maximum)
        #expect(PlaybookSection.phrase(for: tendency, constants: .standard) == words)
    }

    @Test func theProfileStatesEveryTargetInWords() throws {
        let (room, brief) = try movieNights()
        let japandi = try #require(playbook.profile(id: "japandi"))
        let sections = DirectLayoutPrompt.sections(room: room, brief: briefUnder("japandi", brief), playbook: playbook)
        let body = try #require(sections.first { $0.id == "profile" }).body
        #expect(body.contains(japandi.summary))
        // One phrase per target, each with the number from the profile's file.
        let expected: [TendencyMeasure: String] = [
            .openFloor: "at least 78% of the floor left open",
            .lowness: "a lowness of at least 80%",
            .lampsPerTenSquareMeters: "at most 1.00 floor, table or wall lamps per 10 m²",
            .plants: "no more than 1 plant",
            .tallPieces: "no tall piece",
            .rugs: "no more than 1 rug",
        ]
        #expect(Set(expected.keys) == Set(japandi.tendencies.map(\.measure)))
        for (measure, phrase) in expected {
            #expect(body.contains(phrase), "\(measure): \(body)")
        }
        // Japandi keeps its rugs on the room's directions, and with no symmetry target nothing defers (decision 278).
        #expect(body.contains("Rugs keep to the room's directions"), "\(body)")
        #expect(body.contains("No rule gives way to this profile"), "\(body)")
        #expect(!body.contains("balance counts toward the soft score"), "\(body)")
        #expect(!body.contains("wallAnchoring"), "\(body)")
        for entry in japandi.arrangement + japandi.avoid {
            #expect(body.contains(entry.text), "\(entry.text)")
        }

        // The deferral sentence follows `Deferral`'s own definition for every profile, in words: no raw measure name.
        for profile in playbook.profiles {
            let text = PlaybookSection.profileBody(
                profile,
                selection: PlaybookSelection.select(from: playbook, roomType: brief.roomType, profile: profile),
                constants: .standard, catalog: .standard)
            let sentence = try #require(
                text.components(separatedBy: "\n\n").first {
                    $0.hasPrefix("Under this profile") || $0.hasPrefix("No rule")
                })
            for rule in RuleCatalog.standard.rules {
                let defers = Deferral.dimension(deferringRule: rule.id, under: profile) != nil
                let named = sentence.contains("\(rule.id.rawValue) ") || sentence.contains("\(rule.id.rawValue)'s")
                #expect(named == defers, "\(profile.id) \(rule.id): \(sentence)")
            }
            for measure in TendencyMeasure.allCases where measure.rawValue.contains(where: \.isUppercase) {
                #expect(!sentence.contains(measure.rawValue), "\(profile.id): \(sentence)")
            }
            #expect(!sentence.contains("instead of the rule"), "\(profile.id): \(sentence)")
        }
        // Bohemian may turn its rugs and set furniture on 15° steps; mid-century modern floats its sofa.
        let bohemian = try #require(
            DirectLayoutPrompt.sections(
                room: room, brief: briefUnder("eclectic-bohemian", brief), playbook: playbook
            ).first { $0.id == "profile" }
        ).body
        #expect(bohemian.contains("Rugs may be turned off the room's directions"), "\(bohemian)")
        #expect(bohemian.contains("at each 15° step"), "\(bohemian)")
        // Bohemian's `alignment` route names both its rug turns and its 15° steps.
        #expect(
            bohemian.contains(
                "alignment's findings on a rug turned off the room's directions or a piece standing at a 15° step"),
            "\(bohemian)")
        #expect(bohemian.contains("45–75% of the floor left open"), "\(bohemian)")
        #expect(bohemian.contains("at least 3 plants"), "\(bohemian)")
        let classical = try #require(
            DirectLayoutPrompt.sections(
                room: room, brief: briefUnder("classical-symmetry", brief), playbook: playbook
            ).first { $0.id == "profile" }
        ).body
        #expect(classical.contains("all of the tall pieces"), "\(classical)")
        #expect(classical.contains("exactly 1 rug"), "\(classical)")
        #expect(classical.contains("no rug turned off the room's directions"), "\(classical)")
        #expect(classical.contains("a symmetry of at least 85%"), "\(classical)")
        #expect(
            classical.contains("the main seating group's center at most 0.15 m to the side of the line through"),
            "\(classical)")
        #expect(
            classical.contains("at least 1 conversation or reading zone with a lounge seat whose focal point"),
            "\(classical)")
        // `balance` still defers to classical's symmetry target, and nothing to its focal-axis target (decision 276).
        #expect(
            classical.contains(
                "balance counts toward the soft score only as far as the layout misses the profile's symmetry target"),
            "\(classical)")
    }

    @Test func theIntentPathSaysTheSolverTurns() throws {
        let (room, brief) = try movieNights()
        let bohemian = briefUnder("eclectic-bohemian", brief)
        let intent = try #require(
            IntentPrompt.sections(room: room, brief: bohemian, playbook: playbook).first { $0.id == "profile" }
        ).body
        #expect(intent.contains("Under this profile the solver may turn a rug off the room's directions."), "\(intent)")
        #expect(intent.contains("It may also turn furniture with a front to each 15° step"), "\(intent)")
        #expect(!intent.contains("may also stand at each"), "\(intent)")
        let japandi = try #require(
            IntentPrompt.sections(room: room, brief: briefUnder("japandi", brief), playbook: playbook)
                .first { $0.id == "profile" }
        ).body
        #expect(japandi.contains("The solver keeps rugs to the room's directions"), "\(japandi)")
    }

    @Test func thePersonalProfileComesLast() throws {
        let data = FileManager.default.temporaryDirectory.appending(path: "personal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let personalURL = data.appending(path: "profile.md")
        try Data(
            """
            ---
            schemaVersion: 1
            id: owner
            title: The made-up owner
            kind: personal
            summary: What a made-up owner has chosen so far.
            version: 1
            sources: []
            tendencies:
              - measure: plants
                minimum: 2
            allowsRugsOffDirections: false
            allowsAngledFurniture: false
            selection:
              favoredKinds: []
              avoidedKinds: []
            palette: []
            materials: []
            ---

            ## Arrangement

            - Keep the reading chair by the window. (unsourced)
            """.utf8
        ).write(to: personalURL)
        let withPersonal = try Playbook.load(
            from: repositoryRoot.appending(path: "Playbook"), personalProfile: personalURL)
        let (room, brief) = try movieNights()
        let ids = DirectLayoutPrompt.sections(room: room, brief: briefUnder("japandi", brief), playbook: withPersonal)
            .map(\.id)
        #expect(
            ids == [
                "room", "brief", "requirements", "rules", "playbook", "profile", "personal", "furniture", "procedure",
            ])
        let personal = try #require(
            DirectLayoutPrompt.sections(room: room, brief: brief, playbook: withPersonal).first { $0.id == "personal" })
        #expect(personal.title == "Personal profile: The made-up owner")
        #expect(personal.body.contains("Keep the reading chair by the window."))
        #expect(personal.body.contains("at least 2 plants"), "\(personal.body)")
        // With no design profile there is nothing to take precedence over; with one, the personal profile wins.
        #expect(!personal.body.contains("follow this one"), "\(personal.body)")
        let underJapandi = try #require(
            DirectLayoutPrompt.sections(room: room, brief: briefUnder("japandi", brief), playbook: withPersonal)
                .first { $0.id == "personal" })
        #expect(
            underJapandi.body.contains("Where this profile and the design profile above differ, follow this one."),
            "\(underJapandi.body)")
        #expect(
            IntentPrompt.sections(room: room, brief: brief, playbook: withPersonal).map(\.id) == [
                "room", "brief", "requirements", "rules", "playbook", "personal", "furniture", "relations",
                "procedure",
            ])
    }

    @Test func noPromptContainsAPlaceholder() throws {
        for found in try cases() {
            for id in profileIDs {
                let brief = briefUnder(id, found.brief)
                for (instructions, prompt) in [
                    DirectLayoutPrompt.build(room: found.room, brief: brief, playbook: playbook),
                    IntentPrompt.build(room: found.room, brief: brief, playbook: playbook),
                ] {
                    #expect(!instructions.contains("{threshold:"), "\(found.name) \(id ?? "none")")
                    #expect(!prompt.contains("{threshold:"), "\(found.name) \(id ?? "none")")
                    #expect(prompt.contains("## Design playbook"), "\(found.name) \(id ?? "none")")
                }
            }
        }
    }

    /// Private Cloud Compute's context, and what an answer is left.
    private static let contextTokens = 32_768
    private static let answerTokens = 8_192

    /// A made-up personal profile far longer than the playbook's budget, in a new temporary directory.
    private func largePersonalProfile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "personal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entry =
            "- Keep the made-up reading chair close to the window, with a soft lamp beside it, a small table within "
            + "reach and a clear way past it to the door. (unsourced)"
        let text = """
            ---
            schemaVersion: 1
            id: owner
            title: A long made-up profile
            kind: personal
            summary: What a made-up owner has chosen so far, written at length.
            version: 1
            sources: []
            tendencies:
              - measure: plants
                minimum: 2
            allowsRugsOffDirections: false
            allowsAngledFurniture: false
            selection:
              favoredKinds: []
              avoidedKinds: []
            palette: []
            materials: []
            ---

            ## Arrangement

            \(Array(repeating: entry, count: 120).joined(separator: "\n"))

            ## Avoid

            \(Array(repeating: "- Anything a made-up owner would not keep. (unsourced)", count: 40).joined(separator: "\n"))
            """
        let url = directory.appending(path: "profile.md")
        try Data(text.utf8).write(to: url)
        return url
    }

    /// `room` with a made-up finish of its own on every wall, a tiled image on the floor and one wall, and a shade under
    /// a drapery on every opening that takes one, each typed text as long as validation lets it be; and its notes, with
    /// a color sampled for each image: the longest finishes and coverings a room can have, with no kept pieces.
    private func dressed(_ room: Room) throws -> (room: Room, notes: AppearanceNotes) {
        func text(_ words: String, _ length: Int) -> String {
            String(String(repeating: "\(words) ", count: length).prefix(length - 1)) + "x"
        }
        func image(_ digit: String, plank: SurfaceTile.Plank? = nil) -> SurfaceImage {
            let tile = SurfaceTile(
                width: 1.0668, height: 0.6858, match: .halfDrop, repeatWidth: 0.5334, repeatHeight: 0.6858,
                widthSource: .page, heightSource: .page,
                original: SurfaceTile.Original(
                    digest: String(repeating: "f", count: 64), fileExtension: .jpg, pixelWidth: 800, pixelHeight: 1000),
                crop: SurfaceTile.PixelRect(x: 10, y: 20, width: 600, height: 700), plank: plank)
            return SurfaceImage(digest: String(repeating: digit, count: 64), fileExtension: .png, tile: tile)
        }
        let long = SurfaceFinish.maximumTextLength
        var room = room
        let floor = SurfaceFinish(
            kind: .wood, name: text("Made-up Walnut", long), source: .image,
            image: image("a", plank: SurfaceTile.Plank(faceWidth: 0.127, count: 1, seams: [0], grainVertical: true)))
        room.surfaces = RoomSurfaces(
            floor: floor,
            wallFinishes: room.walls.enumerated().map { index, wall in
                let name = text("Made-up Plaster \(index)", long)
                return WallFinish(
                    wallID: wall.id,
                    finish: index == 0
                        ? SurfaceFinish(kind: .paint, name: name, source: .image, image: image("b"))
                        : SurfaceFinish(kind: .other, color: LabColor(l: 92, a: 1, b: 5), name: name, source: .lab))
            })
        func covering(_ type: CoveringType, _ length: DraperyLength?) -> WindowCovering {
            WindowCovering(
                type: type, mount: .outside, opacity: .lightFiltering,
                material: text("made-up linen", WindowCovering.maximumMaterialLength),
                color: LabColor(l: 92, a: 1, b: 5),
                description: text("made-up warm folds", WindowCovering.maximumDescriptionLength), length: length,
                source: .lab)
        }
        for index in room.openings.indices where [.door, .closetDoor].contains(room.openings[index].kind) {
            room.openings[index].glazed = true
        }
        room.coverings = room.openings.filter(\.canTakeCovering).map {
            OpeningCovering(openingID: $0.id, covering: covering(.honeycomb, nil), over: covering(.drapery, .floor))
        }
        room = try room.validated()
        let green = LabColor(l: 50, a: -20, b: 15)
        let images = AppearanceNotes.images(room: room, layout: nil)
        try #require(images.count == 2)
        return (
            room,
            AppearanceNotes.make(
                room: room, layout: nil, images: Dictionary(uniqueKeysWithValues: images.map { ($0.digest, green) }))
        )
    }

    /// Every eval case's file name, so the context test runs one case per test case, within the test width.
    static let caseNames: [String] =
        ((try? FileManager.default.contentsOfDirectory(atPath: repositoryRoot.appending(path: "Evals/cases").path))
        ?? []).filter { $0.hasSuffix(".case.json") }.sorted()

    @Test(arguments: caseNames)
    func everyPromptFitsPrivateCloudComputesContext(caseName: String) throws {
        let personalURL = try largePersonalProfile()
        defer { try? FileManager.default.removeItem(at: personalURL.deletingLastPathComponent()) }
        let withLongPersonal = try Playbook.load(
            from: repositoryRoot.appending(path: "Playbook"), personalProfile: personalURL)
        var worst: (name: String, profile: String, path: String, tokens: Int)?
        for (label, loaded) in [("shipped", playbook), ("long personal", withLongPersonal)] {
            for found in try cases() where found.name == caseName {
                let (dressedRoom, notes) = try dressed(found.room)
                for id in profileIDs {
                    let brief = briefUnder(id, found.brief)
                    for (path, built, schema, forIntent, coverings) in [
                        (
                            "direct", DirectLayoutPrompt.build(room: found.room, brief: brief, playbook: loaded),
                            DirectLayoutPrompt.schemaText, false, false
                        ),
                        (
                            "intent", IntentPrompt.build(room: found.room, brief: brief, playbook: loaded),
                            IntentPrompt.schemaText, true, false
                        ),
                        (
                            "direct+coverings",
                            DirectLayoutPrompt.build(
                                room: found.room, brief: brief, playbook: loaded, coverings: true),
                            DirectLayoutPrompt.schemaText(coverings: true), false, true
                        ),
                        (
                            "intent+coverings",
                            IntentPrompt.build(
                                room: found.room, brief: brief, playbook: loaded, coverings: true),
                            IntentPrompt.schemaText(coverings: true), true, true
                        ),
                        (
                            "direct+coverings+finishes",
                            DirectLayoutPrompt.build(
                                room: found.room, brief: brief, playbook: loaded, coverings: true, finishes: true),
                            DirectLayoutPrompt.schemaText(coverings: true, finishes: true), false, true
                        ),
                        (
                            "intent+coverings+finishes",
                            IntentPrompt.build(
                                room: found.room, brief: brief, playbook: loaded, coverings: true, finishes: true),
                            IntentPrompt.schemaText(coverings: true, finishes: true), true, true
                        ),
                        (
                            "direct+coverings+finishes, dressed",
                            DirectLayoutPrompt.build(
                                room: dressedRoom, brief: brief, playbook: loaded, coverings: true, finishes: true,
                                appearance: notes),
                            DirectLayoutPrompt.schemaText(coverings: true, finishes: true), false, true
                        ),
                        (
                            "intent+coverings+finishes, dressed",
                            IntentPrompt.build(
                                room: dressedRoom, brief: brief, playbook: loaded, coverings: true, finishes: true,
                                appearance: notes),
                            IntentPrompt.schemaText(coverings: true, finishes: true), true, true
                        ),
                    ] {
                        let tokens =
                            PlaybookSelection.estimatedTokens(built.instructions)
                            + PlaybookSelection.estimatedTokens(built.prompt)
                            + PlaybookSelection.estimatedTokens(schema) + Self.answerTokens
                        if tokens > worst?.tokens ?? 0 {
                            worst = ("\(found.name) (\(label))", id ?? "none", path, tokens)
                        }
                        #expect(
                            tokens <= Self.contextTokens, "\(found.name) \(label) \(id ?? "none") \(path): \(tokens)")
                        // The budget is measured on the sections as the prompt renders them.
                        let selection = PlaybookSection.selection(
                            for: brief, playbook: loaded, forIntent: forIntent,
                            includeCoveringGuidance: coverings)
                        let rendered = PlaybookSection.budgetText(
                            for: selection, constants: .standard, catalog: .standard, forIntent: forIntent,
                            includeCoveringGuidance: coverings)
                        #expect(selection.estimatedTokens == PlaybookSelection.estimatedTokens(rendered))
                        #expect(selection.estimatedTokens <= PlaybookSelection.defaultBudgetTokens)
                        if loaded.personal != nil {
                            #expect(selection.personalEntriesLeftOut > 0)
                            #expect(built.prompt.contains("of the person's entries were left out"))
                        }
                    }
                }
            }
        }
        #expect(Self.caseNames.count == 16)
        let largest = try #require(worst)
        let summary =
            "largest: \(largest.name) under \(largest.profile) on the \(largest.path) path, \(largest.tokens) tokens "
            + "with the answer's \(Self.answerTokens); margin \(Self.contextTokens - largest.tokens)"
        #expect(largest.tokens <= Self.contextTokens, "\(summary)")
        // The dressed room's prompt is the one measured as the largest.
        #expect(largest.path.hasSuffix("dressed"))
    }

    // MARK: Generators

    @Test func anUnknownProfileIsASetupFailure() async throws {
        let room = try catalog.room("living-rect")
        let brief = DesignBrief(
            text: "Movies every night.", roomType: .livingRoom, requiredZones: [.media],
            requiredKinds: [.sofa, .tv], keptItems: [], profileID: "no-such-profile")
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, playbook: playbook
        ).generate(room: room, brief: brief)
        #expect(generated.layout == nil)
        #expect(generated.record.failure?.kind == .setup)
        #expect(generated.record.failure?.beforeModelCall == true)
        #expect(generated.record.failure?.message.contains("no-such-profile") == true)
        #expect(model.requests.isEmpty)

        let intentModel = ScriptedLanguageModel(responses: [ScriptedProposals.officeSmallIntent])
        let intent = await IntentGenerator(
            modelName: "scripted", model: intentModel, attachPlanImage: false, playbook: playbook
        ).generate(room: room, brief: brief)
        #expect(intent.intent == nil)
        #expect(intent.record.failure?.kind == .setup)
        #expect(intent.record.failure?.beforeModelCall == true)
        #expect(intentModel.requests.isEmpty)

        // A brief naming a profile with no playbook to find it in is refused the same way.
        let unread = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        let without = await DirectLayoutGenerator(modelName: "scripted", model: unread, attachPlanImage: false)
            .generate(
                room: room,
                brief: DesignBrief(
                    text: "Movies.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [],
                    profileID: "japandi"))
        #expect(without.record.failure?.kind == .setup)
        #expect(unread.requests.isEmpty)
    }

    @Test func aProfileGoesIntoThePromptAndOntoTheLayout() async throws {
        let room = try catalog.room("living-rect")
        let brief = DesignBrief(
            text: "Movies every night.", roomType: .livingRoom, requiredZones: [.media],
            requiredKinds: [.sofa, .tv], keptItems: [], profileID: "japandi")
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        let generated = await DirectLayoutGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, playbook: playbook
        ).generate(room: room, brief: brief)
        let layout = try #require(generated.layout)
        #expect(layout.provenance.profileID == "japandi")
        let report = try #require(generated.report)
        #expect(report.profileID == "japandi")
        #expect(
            report
                == RuleCatalog.standard.evaluate(room: room, layout: layout, profile: playbook.profile(id: "japandi")))
        let request = try #require(model.requests.first)
        #expect(request.prompt.contains("## Design profile: Japandi"))
        #expect(request.prompt.contains("## Design playbook"))

        // With a playbook and no profile, the layout names none and its report is the plain one.
        let plain = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
        var noProfile = brief
        noProfile.profileID = nil
        let unprofiled = await DirectLayoutGenerator(
            modelName: "scripted", model: plain, attachPlanImage: false, playbook: playbook
        ).generate(room: room, brief: noProfile)
        #expect(unprofiled.layout?.provenance.profileID == nil)
        #expect(unprofiled.report?.profileID == nil)
        #expect(plain.requests.first?.prompt.contains("## Design playbook") == true)
        #expect(plain.requests.first?.prompt.contains("## Design profile") == false)
    }

    @Test func anIntentSolvedUnderAProfileRecordsIt() async throws {
        let room = try catalog.room("office-small")
        let brief = DesignBrief(
            text: "A quiet office for video calls.", roomType: .homeOffice, requiredZones: [], requiredKinds: [],
            keptItems: [], profileID: "japandi")
        let model = ScriptedLanguageModel(responses: [ScriptedProposals.officeSmallIntent])
        let generated = await IntentGenerator(
            modelName: "scripted", model: model, attachPlanImage: false, playbook: playbook
        ).generate(room: room, brief: brief)
        #expect(generated.profile?.id == "japandi")
        #expect(model.requests.first?.prompt.contains("## Design profile: Japandi") == true)
        var options = SolverOptions()
        options.evaluationBudget = 150
        let solved = await generated.solved(room: room, options: options)
        let layout = try #require(solved.generated.layout, "\(solved.generated.record.failure?.message ?? "")")
        #expect(layout.provenance.profileID == "japandi")
        #expect(layout.provenance.path == .intent)
        let report = try #require(solved.generated.report)
        #expect(report.profileID == "japandi")
        #expect(report == RuleCatalog.standard.evaluate(room: room, layout: layout, profile: generated.profile))
    }
}
