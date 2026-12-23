#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioModels

    /// `StudioDesigner` over a `ScriptedLanguageModel`: one designer call counted against a budget over a temporary
    /// ledger, never the owner's (decision 374). No test calls a real model.
    final class StudioDesignerTests {
        private struct Boom: Error {}

        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }
        private let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
        private let room: Room

        /// Small, so a debug build solves in seconds.
        static let solverOptions = SolverOptions(
            count: 1, beamWidth: 2, posesPerItem: 4, hillClimbSteps: 5, evaluationBudget: 60, workers: 2)

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            room = try catalog.room("living-rect").validated()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func budget(
            _ model: ScriptedLanguageModel, cap: Int = 100, accounting: CallAccounting? = nil
        ) -> StudioCallBudget {
            StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: cap,
                descriptor: { name in
                    guard name == "scripted" else { throw Boom() }
                    return ModelDescriptor(name: name, billing: .subscription, concurrency: 2, make: { model })
                },
                modelNames: ["scripted"], accounting: accounting)
        }

        private func designer(_ budget: StudioCallBudget, gate: SolveGate = SolveGate()) -> StudioDesigner {
            StudioDesigner(budget: budget, solverOptions: Self.solverOptions, planImages: nil, solveGate: gate)
        }

        private func call(
            _ path: DesignPath, profileID: String? = nil, keptItems: [PlacedItem] = [], playbook: Playbook? = nil,
            model: String = "scripted", includeCoverings: Bool = false
        ) -> DesignCall {
            DesignCall(
                room: room,
                brief: DesignBrief(
                    text: "Movies every night.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
                    keptItems: keptItems, profileID: profileID),
                modelName: model, path: path, attachPlanImage: false, playbook: playbook,
                includeCoverings: includeCoverings)
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func aDirectCallIsCountedAndReturnsTheLayout() async throws {
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
            let result = await designer(budget(model)).design(call(.direct)) { _ in }
            #expect(result.layout != nil)
            #expect(result.failure == nil && result.counted)
            #expect(result.record?.rawAnswer.isEmpty == false)
            #expect(try await entries().map(\.outcome) == [.succeeded])
        }

        @Test func anIntentCallIsSolved() async throws {
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRectIntent])
            let stages = Mutex<[DesignStage]>([])
            let result = await designer(budget(model)).design(call(.intent)) { stage in
                stages.withLock { $0.append(stage) }
            }
            #expect(result.layout != nil, "\(String(describing: result.failure))")
            #expect(result.record?.solverSeconds != nil)
            #expect(stages.withLock { $0 } == [.waitingForModel, .solving])
            #expect(try await entries().map(\.outcome) == [.succeeded])
        }

        @Test func anAnswerFailureIsCountedAsSucceeded() async throws {
            let model = ScriptedLanguageModel(responses: ["not JSON"])
            let result = await designer(budget(model)).design(call(.direct)) { _ in }
            #expect(result.failure?.kind == .answer)
            #expect(result.counted)
            #expect(try await entries().map(\.outcome) == [.succeeded])
        }

        @Test func anUnknownModelIsASetupFailureNotCounted() async throws {
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
            let result = await designer(budget(model)).design(call(.direct, model: "other")) { _ in }
            #expect(result.failure?.kind == .setup)
            #expect(!result.counted)
            #expect(try await entries().isEmpty)
            #expect(model.requests.isEmpty)
        }

        @Test func theLaunchCapRefusesWithoutACall() async throws {
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
            let result = await designer(budget(model, cap: 0)).design(call(.direct)) { _ in }
            #expect(result.refusal?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(result.layout == nil && !result.counted)
            #expect(model.requests.isEmpty)
            #expect(try await entries().isEmpty)
        }

        @Test(arguments: DesignPath.allCases)
        func keptPiecesComeBackWhereTheyWere(path: DesignPath) async throws {
            var sofa = try #require(try catalog.layout(room: "living-rect", variant: "good").item("sofa-1"))
            sofa.locked = true
            sofa.placedBy = .user
            sofa.pieceID = "harbor-sofa"
            let answer = path == .direct ? ScriptedProposals.livingRect : ScriptedProposals.livingRectIntent
            let model = ScriptedLanguageModel(responses: [answer])
            let result = await designer(budget(model)).design(call(path, keptItems: [sofa])) { _ in }
            let layout = try #require(result.layout, "\(String(describing: result.failure))")
            let kept = try #require(layout.item("sofa-1"))
            #expect(kept.position == sofa.position)
            #expect(kept.yawDegrees == sofa.yawDegrees)
            #expect(kept.locked)
            #expect(kept.pieceID == "harbor-sofa")
        }

        @Test func solvesRunOneAtATime() async throws {
            let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRectIntent) }
            let solves = Mutex((now: 0, most: 0))
            let designer = StudioDesigner(
                budget: budget(model), solverOptions: Self.solverOptions, planImages: nil, solveGate: SolveGate(),
                onSolve: { starting in
                    solves.withLock { state in
                        state.now += starting ? 1 : -1
                        state.most = max(state.most, state.now)
                    }
                })
            let intentCall = call(.intent)
            async let first = designer.design(intentCall) { _ in }
            async let second = designer.design(intentCall) { _ in }
            let results = await [first, second]
            #expect(results.allSatisfy { $0.layout != nil })
            #expect(solves.withLock { $0.most } == 1)
            #expect(model.requests.count == 2)
        }

        @Test func aSolveThatPlacesNothingIsAnAnswerFailure() async throws {
            // The sofa wider than any wall.
            let intent = ScriptedProposals.livingRectIntent.replacingOccurrences(
                of: #""minimumWidth": 2.0, "maximumWidth": 2.3"#, with: #""minimumWidth": 5.9, "maximumWidth": 6.0"#)
            #expect(intent != ScriptedProposals.livingRectIntent)
            let model = ScriptedLanguageModel(responses: [intent])
            let result = await designer(budget(model)).design(call(.intent)) { _ in }
            #expect(result.layout == nil)
            #expect(result.failure?.kind == .answer, "\(String(describing: result.failure))")
            #expect(result.failure?.message.contains("sofa-1") == true)
            #expect(try await entries().map(\.outcome) == [.succeeded])
        }

        @Test func theProfileGoesIntoTheBrief() async throws {
            let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
            _ = await designer(budget(model)).design(call(.direct, profileID: "japandi", playbook: playbook)) { _ in }
            #expect(model.requests.first?.prompt.contains("Design profile: Japandi") == true)
        }

        /// The kept pieces' styles reach the designer's prompt on both paths (decision 1065).
        @Test(arguments: DesignPath.allCases)
        func keptPiecesStylesGoIntoThePrompt(path: DesignPath) async throws {
            var sofa = try #require(try catalog.layout(room: "living-rect", variant: "good").item("sofa-1"))
            sofa.locked = true
            sofa.placedBy = .user
            sofa.pieceID = "harbor-sofa"
            let model = ScriptedLanguageModel(responses: ["not JSON"])
            var designCall = call(path, keptItems: [sofa])
            designCall.keptPieces = ["sofa-1": KeptPieceStyle(pieceName: "Harbor Sofa", typical: ["Japandi"])]
            _ = await designer(budget(model)).design(designCall) { _ in }
            #expect(
                model.requests.first?.prompt.contains("- sofa-1: the person's \"Harbor Sofa\", typical of Japandi")
                    == true)
        }

        @Test func designJobOverAScriptedModel() async throws {
            let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: catalog)
            let store = try house.store(forRoom: "living-rect")
            let prepared = try PreparedRoom(try store.room())
            let model = ScriptedLanguageModel(responses: [ScriptedProposals.livingRect])
            let record = await DesignJob.run(
                DesignRequest(
                    roomSlug: "living-rect", briefText: "Movies every night.", profileIDs: [nil],
                    modelName: "scripted", path: .direct, attachPlanImage: false),
                room: prepared, store: store, library: DesignRunLibrary(house: house),
                designer: designer(budget(model)), playbook: nil, profiles: [:]
            ) { _ in }
            let variant = try #require(record.attempts.first?.variant)
            #expect(try store.layout(variant: variant).items.count == 5)
            #expect(try await entries().map(\.outcome) == [.succeeded])
        }

        @Test(arguments: DesignPath.allCases)
        func includeCoveringsForwardsToTheGenerator(path: DesignPath) async throws {
            let base = path == .direct ? ScriptedProposals.livingRect : ScriptedProposals.livingRectIntent
            let coverings = """
                [{"openingID": "window-1", "type": "drapery", "mount": "outside", "opacity": "lightFiltering",
                  "material": "linen", "colorHex": "#F2EDE4", "length": "floor"}]
                """
            let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = String(trimmed.dropLast()) + ",\n \"coverings\": \(coverings)}"
            let model = ScriptedLanguageModel(responses: [answer])
            let result = await designer(budget(model)).design(call(path, includeCoverings: true)) { _ in }
            let layout = try #require(result.layout, "\(String(describing: result.failure))")
            #expect(model.requests.first?.prompt.contains("## Window coverings") == true)
            #expect(layout.proposedCoverings?.map(\.openingID) == ["window-1"])
            #expect(layout.proposedCoverings?.first?.covering.type == .drapery)
            #expect(layout.schemaVersion == 5)
        }

        /// The request's notes and its ask for finishes reach the model, and the saved layout carries what it proposed
        /// (decision 1271).
        @Test(arguments: DesignPath.allCases)
        func suggestFinishesReachesTheGenerator(path: DesignPath) async throws {
            let base = path == .direct ? ScriptedProposals.livingRect : ScriptedProposals.livingRectIntent
            let finishes = """
                {"walls": [{"wallID": "wall-3", "kind": "paint", "colorHex": "#2F4A3C", "name": "Deep sage"}]}
                """
            let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = String(trimmed.dropLast()) + ",\n \"finishes\": \(finishes)}"
            let model = ScriptedLanguageModel(responses: [answer])
            let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: catalog)
            let store = try house.store(forRoom: "living-rect")
            let line = "Floor: wood, a made-up brown."
            let record = await DesignJob.run(
                DesignRequest(
                    roomSlug: "living-rect", briefText: "Movies every night.", profileIDs: [nil],
                    modelName: "scripted", path: path, attachPlanImage: false,
                    appearance: AppearanceNotes(lines: [.init(group: .floor, text: line)]), suggestFinishes: true),
                room: try PreparedRoom(try store.room()), store: store, library: DesignRunLibrary(house: house),
                designer: designer(budget(model)), playbook: nil, profiles: [:]
            ) { _ in }
            let prompt = try #require(model.requests.first?.prompt)
            #expect(prompt.contains(line))
            let attempt = try #require(record.attempts.first)
            let saved = try store.layout(
                variant: try #require(attempt.variant, "\(String(describing: attempt.failure))"))
            #expect(
                saved.proposedSurfaces?.wallFinishes == [
                    WallFinish(
                        wallID: "wall-3",
                        finish: SurfaceFinish(
                            kind: .paint, color: LabColor(srgbHex: "#2F4A3C"), name: "Deep sage", source: .designer))
                ])
            #expect(saved.schemaVersion == Layout.designerFinishSchemaVersion)
        }

        /// Notes alone describe the room and ask for no finishes.
        @Test(arguments: DesignPath.allCases)
        func notesAloneAskForNoFinishes(path: DesignPath) async throws {
            let line = "Floor: wood, a made-up brown."
            let model = ScriptedLanguageModel { _ in .text("not JSON") }
            var noted = call(path)
            noted.appearance = AppearanceNotes(lines: [.init(group: .floor, text: line)])
            var asking = noted
            asking.suggestFinishes = true
            for each in [call(path), noted, asking] { _ = await designer(budget(model)).design(each) { _ in } }
            let prompts = model.requests.map(\.prompt)
            #expect(prompts.map { $0.contains(line) } == [false, true, true])
            let title = "## \(AppearancePromptSection.proposalTitle)"
            #expect(prompts.map { $0.contains(title) } == [false, false, true])
        }
    }

    /// The repo's root, found from this source file's location.
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
#endif
