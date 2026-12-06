import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import AtelierDesigner

/// The critique loop (`CritiqueLoop`) against scripted models: what a critic may change, what is kept, what each call
/// sees and how calls are counted.
struct CritiqueLoopTests {
    private struct Boom: Error, CustomStringConvertible {
        var description: String { "the model fell over" }
    }

    private struct Spent: Error, CustomStringConvertible {
        var description: String { "the budget is spent" }
    }

    @Test func aCriticRejectedThreeTimesKeepsTheOriginals() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)  // two valid layouts, each with a kept sofa
        let refused = """
            {"keep": false, "rationale": "Turn the sofa toward the window.",
             "revisions": [{"operation": "move", "itemID": "\(fixture.keptItemID)", "x": 1.0, "z": 1.0}]}
            """
        let choice = #"{"candidateID": "\#(fixture.ids[0])", "rationale": "Balanced."}"#
        let model = ScriptedLanguageModel(responses: Array(repeating: refused, count: 2 * 3) + [choice])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.rounds.count == 3)
        #expect(outcome.rounds.flatMap(\.reviews).allSatisfy { $0.refused.map(\.reason) == [.lockedItem] })
        #expect(outcome.chosen?.items == fixture.candidates[0].layout.items)
        #expect(outcome.calls == 7)
        #expect(model.requests.count == 7)
        // Every candidate is as it was, and the choice was still asked for.
        #expect(outcome.candidates.map(\.layout) == fixture.candidates.map(\.layout))
        #expect(outcome.rounds.flatMap(\.reviews).allSatisfy { !$0.revisionKept && $0.softScoreAfter == nil })
        #expect(outcome.chosenID == fixture.ids[0])
        #expect(outcome.stopped == nil)
    }

    @Test func revisionsNeverMoveAKeptItem() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let sofa = fixture.keptItemID
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move(sofa, 2.0, 2.0), ScriptedCritiqueAnswers.rotate(sofa, 90),
                ScriptedCritiqueAnswers.remove(sofa)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.refused.map(\.reason) == [.lockedItem, .lockedItem, .lockedItem])
        #expect(review.refused.map(\.index) == [0, 1, 2])
        #expect(review.applied.isEmpty)
        let before = try #require(fixture.candidates[0].layout.item(sofa))
        #expect(outcome.candidates[0].layout.item(sofa) == before)
        #expect(outcome.chosen?.item(sofa) == before)
        #expect(outcome.rounds.count == 2)
    }

    /// The three ways a revision that applies can end, each a test case of its own so they run side by side.
    enum AppliedRevision: String, CaseIterable, Sendable {
        /// The plant into `door-1`'s swing: the edit alone fails `doorSwingClear`, repair moves the plant out of it,
        /// and the result keeps the floor.
        case repairedAndKept
        /// The coffee table out of reach of the sofa: valid, but the plain score falls under the floor.
        case underTheFloor
        /// The lounge chair onto the sofa's end: no move within repair's reach clears it.
        case repairRejects

        var revision: String {
            switch self {
            case .repairedAndKept: ScriptedCritiqueAnswers.move("plant-1", 3.4, 0.4)
            case .underTheFloor: ScriptedCritiqueAnswers.move("coffee-table-1", 1.8, 1.5)
            case .repairRejects: ScriptedCritiqueAnswers.move("armchair-1", 2.6, 4.4)
            }
        }
    }

    @Test(arguments: AppliedRevision.allCases)
    func aRevisionIsKeptOnlyWhenValidAndNotWorse(_ revision: AppliedRevision) async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let original = fixture.candidates[0].layout
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(revision.revision), ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0])
        let floor = RepairOptions.standard.softScoreFloor * review.softScoreBefore
        let revised = outcome.candidates[0].layout
        switch revision {
        case .repairedAndKept:
            let swing = EditApplier.apply(
                [.move(itemID: "plant-1", position: Vec2(x: 3.4, z: 0.4))], to: original, in: fixture.room)
            let swingReport = RuleCatalog.standard.evaluate(prepared: fixture.room, layout: try #require(swing.layout))
            #expect(swingReport.findings.contains { $0.ruleID == "doorSwingClear" && $0.status == .fail })
            #expect(review.revisionKept)
            #expect(try #require(review.softScoreAfter) >= floor)
            let report = RuleCatalog.standard.evaluate(prepared: fixture.room, layout: revised)
            #expect(report.isValid)
            #expect(report.findings.allSatisfy { !($0.ruleID == "doorSwingClear" && $0.status == .fail) })
            #expect(revised.item("plant-1")?.position != original.item("plant-1")?.position)
            #expect(revised == review.revisedLayout)
            #expect(outcome.chosen?.provenance.critique?.revised == true)
        case .underTheFloor:
            #expect(!review.revisionKept)
            #expect(try #require(review.softScoreAfter) < floor)
            #expect(revised == original)
            #expect(outcome.chosen?.provenance.critique?.revised == false)
        case .repairRejects:
            #expect(!review.revisionKept)
            #expect(review.repairRejection != nil)
            #expect(review.softScoreAfter == nil && review.revisedLayout == nil)
            #expect(revised == original)
        }
        #expect(outcome.rounds.count == 2)
    }

    /// The floor is measured from the candidate's score before its first review, so revisions kept in several rounds
    /// together cost at most 5%: a second loss that keeps 0.95 of the first round's score but not of the start is
    /// refused (decision 236).
    @Test func theFloorIsMeasuredFromTheStartingScore() {
        let floor = RepairOptions.standard.softScoreFloor
        #expect(CritiqueLoop.keepsFloor(floor, start: 1))
        #expect(!CritiqueLoop.keepsFloor(floor - 0.001, start: 1))
        // One kept revision at 0.97, then another at 0.93: 0.93 is 0.959 of 0.97, which the old floor kept.
        #expect(0.93 >= floor * 0.97)
        #expect(!CritiqueLoop.keepsFloor(0.93, start: 1))
    }

    /// A record in a later round carries the candidate's starting score, not the round's.
    @Test func aLaterRoundsRecordCarriesTheStartingScore() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(AppliedRevision.repairedAndKept.revision),
            ScriptedCritiqueAnswers.revise(AppliedRevision.underTheFloor.revision),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let first = try #require(outcome.rounds.first?.reviews.first)
        let second = try #require(outcome.rounds.dropFirst().first?.reviews.first)
        #expect(first.revisionKept)
        #expect(first.softScoreAtStart == first.softScoreBefore)
        #expect(second.softScoreAtStart == first.softScoreBefore)
        #expect(second.softScoreBefore == first.softScoreAfter)
        #expect(!second.revisionKept)
    }

    @Test func aRoundWithNoRevisionEndsTheLoop() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[1]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.rounds.count == 1)
        #expect(model.requests.count == 3)
        #expect(outcome.calls == 3)
        #expect(outcome.chosenID == fixture.ids[1])
    }

    @Test func onlyCandidatesWithProposedRevisionsAreReviewedAgain() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 3)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move(fixture.keptItemID, 1, 1)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("plant-1", 3.95, 4.45)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose(fixture.ids[2]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(
            outcome.rounds.map { $0.reviews.map(\.candidateID) } == [fixture.ids, [fixture.ids[0], fixture.ids[2]]])
        #expect(model.requests.count == 6)
        #expect(model.requests[3].prompt.contains("## Candidate \(fixture.ids[0])"))
        #expect(model.requests[4].prompt.contains("## Candidate \(fixture.ids[2])"))
    }

    @Test func refusalsAreFedBackToTheNextReview() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 1)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move(fixture.keptItemID, 1, 1), ScriptedCritiqueAnswers.rotate("plant-1", 33)),
            ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        _ = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(model.requests.count == 3)
        #expect(!model.requests[0].prompt.contains("What became of your last revisions"))
        let second = model.requests[1].prompt
        #expect(second.contains("## What became of your last revisions"))
        #expect(second.contains("Revision 0 (move \(fixture.keptItemID)) was refused (lockedItem)"), "\(second)")
        #expect(second.contains("'\(fixture.keptItemID)', which is locked"))
        #expect(second.contains("Revision 1 (rotate plant-1) was refused (yawNotAllowed)"), "\(second)")
    }

    @Test func theChoiceIsRecordedOnTheLayout() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep,
            ScriptedCritiqueAnswers.choose(fixture.ids[1], rationale: "The reading corner is lit."),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let chosen = try #require(outcome.chosen)
        #expect(
            chosen.provenance.critique
                == CritiqueNote(model: "scripted", rounds: 1, rationale: "The reading corner is lit.", revised: false))
        #expect(chosen.items == fixture.candidates[1].layout.items)
        #expect(outcome.rationale == "The reading corner is lit.")
        #expect(outcome.records.map(\.path) == ["critique-review", "critique-review", "critique-choice"])
    }

    @Test func anUnknownChoiceChoosesNothing() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("candidate-z"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.chosenID == nil)
        #expect(outcome.chosen == nil)
        #expect(outcome.rationale == nil)
        let failure = try #require(outcome.records.last?.failure)
        #expect(failure.kind == .answer)
        #expect(failure.message.contains("candidate-z"))
        #expect(outcome.calls == 3)
    }

    @Test func eachReviewSeesOneCandidateAndTheTable() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[0]),
        ])
        let images = FakePlanImages()
        let outcome = await CritiqueLoop.scripted(model, planImages: images).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.chosenID == fixture.ids[0])
        let table = CandidateComparison.table(
            fixture.candidates.map { candidate in
                CandidateComparison.Row(
                    id: candidate.id, profileTitle: nil,
                    report: RuleCatalog.standard.evaluate(prepared: fixture.room, layout: candidate.layout),
                    fit: ProfileFit.measure(candidate.layout, in: fixture.room, profile: nil),
                    itemCount: candidate.layout.items.count)
            })
        for (index, request) in model.requests.enumerated() {
            #expect(request.prompt.contains(table.trimmingCharacters(in: .newlines)))
            #expect(request.prompt.contains("## The room"))
            #expect(request.prompt.contains("## The brief"))
            #expect(request.prompt.contains("## Items the person is keeping"))
            #expect(request.hasSchema)
            let placements = request.prompt.components(separatedBy: "\"roomID\" : ").count - 1
            if index < 2 {
                #expect(placements == 1)
                #expect(request.prompt.contains("## Candidate \(fixture.ids[index])"))
                #expect(!request.prompt.contains("## Candidate \(fixture.ids[1 - index])"))
                #expect(request.prompt.contains("## Rule report on candidate \(fixture.ids[index])"))
                #expect(request.imageCount == 1)
            } else {
                #expect(placements == 0)
                #expect(request.imageCount == 0)
                #expect(request.prompt.contains("## Your last review of each candidate"))
            }
        }
        // Each image is the candidate under review.
        #expect(images.requests.withLock { $0 } == fixture.candidates.map { Optional($0.layout) })

        // A model that cannot see gets no image.
        let blind = ScriptedLanguageModel(
            responses: [ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[0])],
            capabilities: LanguageModelCapabilities([.guidedGeneration]))
        _ = await CritiqueLoop.scripted(blind, planImages: FakePlanImages()).run(
            room: fixture.room, brief: fixture.brief, candidates: [fixture.candidates[0]], playbook: nil)
        #expect(blind.requests.allSatisfy { $0.imageCount == 0 })
    }

    @Test func everyCallIsAccounted() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let ledger = Locked<(begun: [String], settled: [Bool?])>(([], []))
        let accounting = CallAccounting { model, billing in
            ledger.withLock { $0.begun.append("\(model) \(billing.rawValue)") }
            return { succeeded in ledger.withLock { $0.settled.append(succeeded) } }
        }
        let model = ScriptedLanguageModel([
            .failure(Boom()), .text(ScriptedCritiqueAnswers.keep),
            .text(ScriptedCritiqueAnswers.choose(fixture.ids[1])),
        ])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        let (begun, settled) = ledger.withLock { ($0.begun, $0.settled) }
        #expect(begun == Array(repeating: "scripted none", count: 3))
        #expect(settled == [false, true, true])
        #expect(outcome.calls == 3)
        // The failed review ended that candidate's reviews, not the loop.
        let failed = try #require(outcome.rounds.first?.reviews.first)
        #expect(failed.failure?.kind == .transport)
        #expect(outcome.chosenID == fixture.ids[1])
    }

    @Test func aRefusedCallStopsTheLoopWithoutAChoice() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let begun = Locked(0)
        let accounting = CallAccounting { _, _ in
            let count = begun.withLock { count in
                count += 1
                return count
            }
            if count > 2 { throw Spent() }
            return { _ in }
        }
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move(fixture.keptItemID, 1, 1)),
            ScriptedCritiqueAnswers.keep,
        ])
        let outcome = await CritiqueLoop.scripted(model, accounting: accounting).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(model.requests.count == 2)
        #expect(outcome.calls == 2)
        #expect(outcome.chosen == nil)
        #expect(outcome.stopped?.contains("the budget is spent") == true)
    }

    @Test func aCanceledLoopMakesNoFurtherCall() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 2)
        let task = Locked<Task<CritiqueOutcome, Never>?>(nil)
        let model = ScriptedLanguageModel { _ in
            // The first call cancels the loop's task, as Ctrl-C would during it.
            task.withLock { $0?.cancel() }
            return .text(ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move(fixture.keptItemID, 1, 1)))
        }
        let loop = CritiqueLoop.scripted(model)
        let running = Task {
            await loop.run(room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        }
        task.withLock { $0 = running }
        let outcome = await running.value
        #expect(model.requests.count <= 1)
        #expect(outcome.chosen == nil)
        #expect(outcome.stopped?.contains("Interrupted") == true)
    }

    @Test func theCallBoundHolds() async throws {
        let fixture = try CritiqueFixture.livingRect(candidates: 5)
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("## How to choose")
                ? .text(ScriptedCritiqueAnswers.choose("candidate-c"))
                : .text(ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("sofa-1", 1, 1)))
        }
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: nil)
        #expect(outcome.calls == 16)
        #expect(model.requests.count == 5 * CritiqueLoop.roundLimit + 1)
        #expect(outcome.chosenID == "candidate-c")
    }

    @Test func aProposedEditConvertsOrSaysWhyNot() {
        #expect(
            ProposedEdit(operation: "move", itemID: "a", x: 1, z: 2).converted().0
                == .move(itemID: "a", position: Vec2(x: 1, z: 2)))
        #expect(
            ProposedEdit(operation: "rotate", itemID: "a", yawDegrees: 90).converted().0
                == .rotate(itemID: "a", yawDegrees: 90))
        #expect(ProposedEdit(operation: "remove", itemID: "a").converted().0 == .remove(itemID: "a"))
        #expect(ProposedEdit(operation: "move", itemID: "a", x: 1).converted().1?.path == "/z")
        #expect(ProposedEdit(operation: "rotate", itemID: "a").converted().1?.path == "/yawDegrees")
        #expect(ProposedEdit(operation: "swap", itemID: "a").converted().1?.path == "/operation")
        #expect(ProposedEdit(operation: "remove", itemID: "").converted().1?.path == "/itemID")
    }

    /// The critic may only move, rotate and remove: the studio's edits never come from a model (decision 251).
    @Test func theCriticCannotStateAPersonsEdits() {
        #expect(ProposedEdit.operations == ["move", "rotate", "remove"])
        for operation in ["lock", "unlock", "resize", "place", "add", "swap"] {
            let (edit, issue) = ProposedEdit(operation: operation, itemID: "a", x: 1, z: 2, yawDegrees: 0).converted()
            #expect(edit == nil && issue?.path == "/operation", "\(operation)")
        }
    }

    @Test func aReviewUnderAProfileCarriesItsSections() async throws {
        let playbook = try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
        var fixture = try CritiqueFixture.livingRect(candidates: 2)
        let japandi = try #require(playbook.profile(id: "japandi"))
        fixture.candidates[1].profile = japandi
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose(fixture.ids[1]),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: fixture.room, brief: fixture.brief, candidates: fixture.candidates, playbook: playbook)
        #expect(!model.requests[0].prompt.contains("## Design profile"))
        #expect(model.requests[0].prompt.contains("## Design playbook"))
        #expect(model.requests[1].prompt.contains("## Design profile: Japandi"))
        #expect(model.requests[1].prompt.contains("Candidate \(fixture.ids[1]) was made under this design direction."))
        #expect(!model.requests[1].prompt.contains("The person asked for this design direction."))
        #expect(!model.requests[2].prompt.contains("## Design profile"))
        #expect(model.requests[2].prompt.contains("Japandi"))
        #expect(outcome.chosen?.provenance.critique != nil)
    }
}
