import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The critique loop's accounting on each kind of failure, its IDs, units and yaws in the prompts, and the prompts' fit
/// in Private Cloud Compute's context.
struct CritiqueFixRoundTests {
    /// A failure that says its own kind, and whether it came before the model.
    private struct Classified: GenerationFailureClassifying, CustomStringConvertible {
        var failureKind: GenerationRecord.Failure.Kind
        var precedesModelCall: Bool = false
        var rawAnswer: String? { nil }
        var description: String { "a \(failureKind.rawValue) failure" }
    }

    /// A `CallAccounting` that records every begin and every settle.
    private static func recording() -> (CallAccounting, Locked<(begun: Int, settled: [Bool?])>) {
        let log = Locked<(begun: Int, settled: [Bool?])>((0, []))
        let accounting = CallAccounting { _, _ in
            log.withLock { $0.begun += 1 }
            return { succeeded in log.withLock { $0.settled.append(succeeded) } }
        }
        return (accounting, log)
    }

    // MARK: - I1: IDs in full

    /// Four of the shipped profile IDs and `none` as candidate IDs, each candidate under its profile.
    private func profileCandidates() throws -> (CritiqueFixture, Playbook) {
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        var fixture = try CritiqueFixture.livingRect(candidates: 5)
        let ids = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern", "none"]
        for index in fixture.candidates.indices {
            fixture.candidates[index].id = ids[index]
            fixture.candidates[index].profile = playbook.profile(id: ids[index])
        }
        return (fixture, playbook)
    }

    @Test func theTableGivesEveryIDInFullAndAChoiceNamingOneIsAccepted() async throws {
        let (fixture, playbook) = try profileCandidates()
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("## How to choose")
                ? .text(ScriptedCritiqueAnswers.choose("mid-century-modern"))
                : .text(ScriptedCritiqueAnswers.keep)
        }
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: playbook)
        let lines = outcome.comparison.split(separator: "\n").map(String.init)
        for id in fixture.ids {
            #expect(lines.contains { $0.hasPrefix(id + "  ") }, "\(id) is not in full in:\n\(outcome.comparison)")
        }
        #expect(lines.allSatisfy { $0.count <= CandidateComparison.maximumLineLength })
        let choice = try #require(model.requests.last?.prompt)
        #expect(choice.contains("mid-century-modern  "))
        #expect(outcome.chosenID == "mid-century-modern")
        #expect(outcome.records.last?.failure == nil)
    }

    // MARK: - I2: meters in the review

    @Test func aReviewGivesTheReportInMeters() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        _ = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let review = try #require(model.requests.first?.prompt)
        let report = try #require(review.components(separatedBy: "## Rule report on candidate").last)
        #expect(!review.contains("′") && !review.contains("″"), "\(report)")
        #expect(report.contains("0.85 m"), "\(report)")
    }

    // MARK: - M2, M3, M4: settling each kind of failure

    @Test func anAnswerFailureSettlesAsSucceeded() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let (accounting, log) = Self.recording()
        // A review that does not decode, then a choice naming no candidate: both the model's answers.
        let model = ScriptedLanguageModel(responses: [#"{"keep": "maybe"}"#, ScriptedCritiqueAnswers.choose("nobody")])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.records.map { $0.failure?.kind } == [.answer, .answer])
        #expect(log.withLock { $0.settled } == [true, true])
        #expect(outcome.calls == 2)
    }

    @Test func aTimeoutSettlesAsFailed() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let (accounting, log) = Self.recording()
        let model = ScriptedLanguageModel([
            .failure(Classified(failureKind: .timeout)), .text(ScriptedCritiqueAnswers.choose(fixture.ids[0])),
        ])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(log.withLock { $0.settled } == [false, true])
        #expect(outcome.chosenID == fixture.ids[0])
    }

    @Test func aUsageLimitEndsTheLoop() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let (accounting, log) = Self.recording()
        let model = ScriptedLanguageModel([
            .failure(Classified(failureKind: .limit)), .text(ScriptedCritiqueAnswers.keep),
            .text(ScriptedCritiqueAnswers.choose(fixture.ids[1])),
        ])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(model.requests.count == 1)
        #expect(log.withLock { ($0.begun, $0.settled) } == (1, [nil]))
        #expect(outcome.calls == 0)
        #expect(outcome.chosen == nil)
        #expect(outcome.stopped?.contains("usage limit") == true, "\(outcome.stopped ?? "nil")")
        #expect(outcome.stopReason == .usageLimit)
    }

    @Test func aCallRefusedBeforeTheModelIsReleasedAndNotCounted() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let (accounting, log) = Self.recording()
        let model = ScriptedLanguageModel([
            .failure(Classified(failureKind: .setup, precedesModelCall: true)), .text(ScriptedCritiqueAnswers.keep),
            .text(ScriptedCritiqueAnswers.choose(fixture.ids[1])),
        ])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(log.withLock { $0.settled } == [nil, true, true])
        #expect(outcome.calls == 2)
        #expect(outcome.records.count == 3)
        #expect(outcome.chosenID == fixture.ids[1])
    }

    // MARK: - M1: every refusal the validator makes, three times

    @Test func revisionsOutsideTheRoomOrOffItsYawsAreRefusedEveryRound() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let review = ScriptedCritiqueAnswers.revise(
            ScriptedCritiqueAnswers.move("plant-1", 9, 9), ScriptedCritiqueAnswers.rotate("armchair-1", 33))
        let model = ScriptedLanguageModel(
            responses: Array(repeating: review, count: 2 * 3) + [ScriptedCritiqueAnswers.choose(fixture.ids[1])])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.rounds.count == 3)
        let reviews = outcome.rounds.flatMap(\.reviews)
        #expect(reviews.count == 6)
        #expect(reviews.allSatisfy { $0.refused.map(\.reason) == [.outsideRoom, .yawNotAllowed] })
        #expect(reviews.allSatisfy { $0.applied.isEmpty && !$0.revisionKept })
        #expect(outcome.candidates.map(\.layout) == fixture.candidates.map(\.layout))
        #expect(outcome.calls == 7)
        #expect(model.requests.count == 7)
        #expect(outcome.chosen?.items == fixture.candidates[1].layout.items)
    }

    // MARK: - M5: a revision under a profile reaches repair with the profile's yaws

    /// A made-up 5 × 4 m room with its corner at (5, 0) cut by a short wall at 70° to the x axis, so its allowed yaws
    /// include 20°, 5° from the 15° step: repair snaps a chair at 15° to 20° unless the profile's steps are allowed.
    static func offSquareRoom() throws -> PreparedRoom {
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 1.5), Vec2(x: 4.454, z: 0)]
        let walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.44)
        }
        let door = Opening(
            id: "door-1", kind: .door, wallID: "wall-1", offset: 1.5, width: 0.9, sillHeight: 0, height: 2.03,
            swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
        let room = Room(
            id: "off-square", name: "Off-square room", roomType: .livingRoom, outline: outline, ceilingHeight: 2.44,
            walls: walls, openings: [door], fixedFeatures: [],
            provenance: CaptureProvenance(source: .handAuthored, capturedAt: Date(timeIntervalSince1970: 0)))
        return try PreparedRoom(room.validated())
    }

    @Test func aRevisionUnderAnAngledProfileKeepsItsTurnsThroughRepair() async throws {
        let room = try Self.offSquareRoom()
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        let bohemian = try #require(playbook.profile(id: "eclectic-bohemian"))
        #expect(bohemian.allowsAngledFurniture && bohemian.allowsRugsOffDirections)
        func item(_ id: String, _ kind: FurnitureKind, _ size: ItemSize, _ x: Double, _ z: Double) -> PlacedItem {
            PlacedItem(
                id: id, kind: kind, name: id, size: size, position: Vec2(x: x, z: z), yawDegrees: 0, elevation: 0,
                mount: .floor, locked: false, placedBy: .designer, zoneID: nil, rationale: nil)
        }
        let layout = try Layout(
            id: "angled", roomID: room.room.id, name: "Angled",
            items: [
                item("armchair-1", .armchair, ItemSize(width: 0.8, depth: 0.8, height: 0.9), 2.5, 2),
                item("rug-1", .rug, ItemSize(width: 2.0, depth: 1.4, height: 0.01), 2.5, 2.2),
            ],
            zones: [], style: nil, rationale: "Made up for the test.",
            provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0))
        ).validated(in: room.room)
        let candidate = CritiqueCandidate(id: "angled", layout: layout, profile: bohemian)
        let brief = DesignBrief(
            text: "A chair to read in.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [])
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.rotate("armchair-1", 15), ScriptedCritiqueAnswers.rotate("rug-1", 5)),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("angled"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: brief, candidates: [candidate], playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0, 1])
        // What repair made of the edit, kept or not: the chair on the profile's 15° step and the rug at 5°, neither
        // snapped back onto the room's yaws.
        let judged = try #require(review.revisedLayout)
        #expect(abs((judged.item("armchair-1")?.yawDegrees ?? 0) - 15) < 1e-9)
        #expect(abs((judged.item("rug-1")?.yawDegrees ?? 0) - 5) < 1e-9)
    }

    // MARK: - M6: keep with revisions

    @Test func aReviewThatKeepsTheCandidateHasItsRevisionsIgnored() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let keepAndMove = #"""
            {"keep": true, "rationale": "Fine, but the plant could move.",
             "revisions": [{"operation": "move", "itemID": "plant-1", "x": 3.95, "z": 4.4}]}
            """#
        let model = ScriptedLanguageModel(responses: [keepAndMove, ScriptedCritiqueAnswers.choose(fixture.ids[0])])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied.isEmpty)
        #expect(review.ignoredRevisions == 1 && review.proposed == 0)
        #expect(outcome.candidates[0].layout == fixture.candidates[0].layout)
        #expect(model.requests.count == 2)
        #expect(outcome.rounds.count == 1)
    }

    // MARK: - M8: the profile's yaws in the procedure

    @Test func aReviewUnderAnAngledProfileListsTheProfilesYaws() async throws {
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        var fixture = try CritiqueFixture.livingRect(candidates: 1)
        fixture.candidates[0].profile = playbook.profile(id: "eclectic-bohemian")
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        _ = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: playbook)
        let review = try #require(model.requests.first?.prompt)
        let procedure = try #require(review.components(separatedBy: "## How to review").last)
        let steps = ProfileYaws.steps(in: fixture.room).sorted()
        let listed = steps.map { String(format: "%.0f°", $0) }.joined(separator: ", ")
        #expect(procedure.contains(listed), "\(procedure)")
        #expect(procedure.contains("focal point"), "\(procedure)")
    }

    // MARK: - M12: the prompts fit Private Cloud Compute's context

    static let contextTokens = 32_768
    static let answerTokens = 8_192

    static func schemaText<Answer: Generable>(_ type: Answer.Type) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(Answer.generationSchema)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static let fixtureRooms = FixtureCatalog(root: fixturesRoot).rooms()

    @Test(arguments: fixtureRooms)
    func theReviewAndChoicePromptsFitPrivateCloudComputesContext(roomName: String) throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        let room = try PreparedRoom(catalog.room(roomName))
        let layout = try catalog.layout(room: roomName, variant: "good")
        let ids = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern", "none"]
        let candidates = ids.map { CritiqueCandidate(id: $0, layout: layout, profile: playbook.profile(id: $0)) }
        let brief = DesignBrief(
            text: "A room for everyday living.", roomType: room.room.roomType, requiredZones: [], requiredKinds: [],
            keptItems: [])
        let rows = candidates.map { candidate in
            CandidateComparison.Row(
                id: candidate.id, profileTitle: candidate.profile?.title,
                report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: candidate.profile),
                fit: ProfileFit.measure(layout, in: room, profile: candidate.profile), itemCount: layout.items.count)
        }
        let table = CandidateComparison.table(rows)
        func tokens(_ built: (instructions: String, prompt: String), _ schema: String) -> Int {
            PlaybookSelection.estimatedTokens(built.instructions) + PlaybookSelection.estimatedTokens(built.prompt)
                + PlaybookSelection.estimatedTokens(schema) + Self.answerTokens
        }
        for (index, candidate) in candidates.enumerated() {
            let feedback = Array(
                repeating: "Revision 0 (move sofa-1) was refused (lockedItem): a long reason.", count: 8)
            let review = CritiquePrompt.review(
                room: room.room, brief: brief,
                candidate: CritiquePrompt.Candidate(
                    id: candidate.id, layout: layout, report: rows[index].report, feedback: feedback),
                comparison: table,
                selection: CritiqueLoop.selection(brief: brief, profile: candidate.profile, playbook: playbook))
            let used = tokens(review, Self.schemaText(CandidateReview.self))
            #expect(used <= Self.contextTokens, "\(roomName) review of \(candidate.id): \(used)")
        }
        let choice = CritiquePrompt.choice(
            room: room.room, brief: brief, comparison: table,
            rationales: ids.map { (id: $0, rationale: String(repeating: "A reason. ", count: 30)) },
            selection: CritiqueLoop.selection(brief: brief, profile: nil, playbook: playbook))
        let used = tokens(choice, Self.schemaText(CandidateChoice.self))
        #expect(used <= Self.contextTokens, "\(roomName) choice: \(used)")
    }
}
