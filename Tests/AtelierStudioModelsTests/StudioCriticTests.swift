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

    /// `StudioCritic` over a scripted critic: the critique loop, every call counted against a budget over a temporary
    /// ledger, never the owner's (decision 375).
    final class StudioCriticTests {
        private struct Boom: Error {}

        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }
        private let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func critic(_ model: ScriptedLanguageModel, cap: Int = 100) -> StudioCritic {
            let budget = StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: cap,
                descriptor: { name in
                    guard name == "scripted" else { throw Boom() }
                    return ModelDescriptor(name: name, billing: .subscription, concurrency: 3, make: { model })
                },
                modelNames: ["scripted"])
            return StudioCritic(budget: budget, planImages: nil)
        }

        private func call(_ variants: [String]) throws -> CritiqueCall {
            let room = try PreparedRoom(try catalog.room("living-rect").validated())
            return CritiqueCall(
                room: room,
                brief: DesignBrief(
                    text: "Movies every night.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
                    keptItems: []),
                candidates: try variants.map {
                    CritiqueCandidateInput(
                        variant: $0,
                        layout: try catalog.layout(room: "living-rect", variant: $0).validated(in: room.room),
                        profile: nil)
                },
                modelName: "scripted", rounds: 3, attachPlanImages: false, playbook: nil)
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func aCritiqueChoosesAndCountsEveryCall() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("no-lamps"),
            ])
            let numbers = Mutex<[CritiqueProgress]>([])
            let summary = await critic(model).critique(try call(["good", "no-lamps"])) { progress in
                numbers.withLock { $0.append(progress) }
            }
            #expect(summary.chosen == "no-lamps")
            #expect(summary.chosenLayout?.provenance.critique != nil)
            #expect(summary.calls == 3)
            #expect(summary.rounds.first?.reviews.map(\.candidate) == ["good", "no-lamps"])
            #expect(try await entries().count == 3)
            #expect(numbers.withLock { $0 } == (1...3).map { .call(number: $0, ofAtMost: 7) })
        }

        /// The locked pieces' styles reach every review and the choice (decision 1065).
        @Test func theKeptPiecesStylesReachEveryPrompt() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("good"),
            ])
            var critiqueCall = try call(["good", "no-lamps"])
            critiqueCall.keptPieces = ["sofa-1": KeptPieceStyle(pieceName: "Harbor Sofa", typical: ["Japandi"])]
            _ = await critic(model).critique(critiqueCall) { _ in }
            #expect(model.requests.count == 3)
            #expect(
                model.requests.allSatisfy {
                    $0.prompt.contains("- sofa-1: the person's \"Harbor Sofa\", typical of Japandi")
                })
        }

        /// Each candidate's reviews carry its own notes, and the choice the room's (decision 1271).
        @Test func theNotesReachTheirPrompts() async throws {
            let model = ScriptedLanguageModel { _ in .text(ScriptedCritiqueAnswers.keep) }
            func notes(_ words: String) -> AppearanceNotes {
                AppearanceNotes(lines: [.init(group: .walls, text: words)])
            }
            var critiqueCall = try call(["good", "no-lamps"])
            critiqueCall.appearance = notes("Walls: the room's own.")
            critiqueCall.candidates[0].appearance = notes("Walls: the first layout's.")
            critiqueCall.candidates[1].appearance = notes("Walls: the second layout's.")
            _ = await critic(model).critique(critiqueCall) { _ in }
            let prompts = model.requests.map(\.prompt)
            #expect(prompts.count == 3)
            #expect(prompts.filter { $0.contains("Walls: the first layout's.") }.count == 1)
            #expect(prompts.filter { $0.contains("Walls: the second layout's.") }.count == 1)
            #expect(prompts.map { $0.contains("Walls: the room's own.") } == [false, false, true])
        }

        /// A layout the critic revised keeps the finishes its candidate proposed.
        @Test func aRevisedLayoutKeepsItsSuggestedFinishes() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.add("floorLamp", zone: "reading")),
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("no-lamps"),
            ])
            let surfaces = RoomSurfaces(
                walls: SurfaceFinish(kind: .paint, color: LabColor(l: 60, a: -9, b: 12), source: .designer))
            var critiqueCall = try call(["no-lamps"])
            critiqueCall.candidates[0].layout.proposedSurfaces = surfaces
            let summary = await critic(model).critique(critiqueCall) { _ in }
            #expect(summary.rounds.first?.reviews.first?.revisionKept == true)
            let chosen = try #require(summary.chosenLayout)
            #expect(chosen.items.contains { $0.kind == .floorLamp })
            #expect(chosen.proposedSurfaces == surfaces)
        }

        @Test func aRevisionTheValidatorRefusesIsReported() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("no-such-item", 1, 1)),
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("good"),
            ])
            let summary = await critic(model).critique(try call(["good", "no-lamps"])) { _ in }
            let review = try #require(summary.rounds.first?.reviews.first)
            #expect(review.proposed == 1)
            #expect(review.applied == 0)
            #expect(review.refused.count == 1)
        }

        /// The studio's critic may add an item by kind and zone, which Add to Room's placer places (decision 1217).
        @Test func theStudiosCriticMayAdd() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.add("floorLamp", zone: "reading")),
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("no-lamps"),
            ])
            let summary = await critic(model).critique(try call(["no-lamps"])) { _ in }
            let review = try #require(summary.rounds.first?.reviews.first)
            #expect(review.applied == 1 && review.refused.isEmpty)
            #expect(review.revisionKept)
            let lamp = try #require(summary.chosenLayout?.items.first { $0.kind == .floorLamp })
            #expect(lamp.zoneID == "reading")
            #expect(lamp.placedBy == .user)
        }

        /// An add nowhere takes, or that names no kind, is said in Core's words, on one capped line.
        @Test func anAddThatWasNotPlacedSaysWhy() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.revise(
                    ScriptedCritiqueAnswers.add("bed", zone: "media"),
                    ScriptedCritiqueAnswers.add("made-up-kind", zone: "media")),
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("no-lamps"),
            ])
            let summary = await critic(model).critique(try call(["no-lamps"])) { _ in }
            let review = try #require(summary.rounds.first?.reviews.first)
            #expect(review.applied == 0)
            #expect(
                review.notApplied == [
                    "Revision 0: the kind is 'bed', and nowhere takes one without failing a hard rule.",
                    "Revision 1: the kind is 'made-up-kind', which is not a kind of furniture.",
                ])
        }

        @Test func theBudgetStopsTheLoop() async throws {
            let model = ScriptedLanguageModel(responses: [
                ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("good"),
            ])
            let summary = await critic(model, cap: 1).critique(try call(["good", "no-lamps"])) { _ in }
            #expect(summary.refusal?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(summary.chosen == nil)
            #expect(try await entries().count == 1)
        }
    }
#endif
