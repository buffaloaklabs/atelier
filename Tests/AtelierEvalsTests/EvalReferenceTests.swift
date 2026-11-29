import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct EvalReferenceTests {
    private let casesDirectory = repositoryRoot.appending(path: "Evals/cases")
    private let referenceDirectory = repositoryRoot.appending(path: "Evals/reference")

    @Test func everyCaseHasAReferenceLayoutThatPassesIt() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        #expect(cases.count == 16)
        for evalCase in cases {
            let room = try fixtures.room(evalCase.room)
            let layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
            let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
            #expect(problems.isEmpty, "\(evalCase.id): \(problems.joined(separator: "; "))")
        }
    }

    @Test func everyCaseExpectsRulesItsReferenceIsJudgedBy() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        for evalCase in cases {
            #expect(!evalCase.expectedRules.isEmpty, "\(evalCase.id)")
            let room = try fixtures.room(evalCase.room)
            let layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
            let outcome = EvalReference.outcome(of: layout, for: evalCase, in: room)
            #expect(outcome.missingRules.isEmpty, "\(evalCase.id): \(outcome.missingRules)")
            #expect(outcome.unzonedKinds.isEmpty, "\(evalCase.id): \(outcome.unzonedKinds)")
        }
    }

    /// Layouts the final review of M0.5 wrote to pass a case while declaring as few relations as possible, so the rules
    /// that judge how pieces relate did not apply. Each must fail its case through `expectedRules`, and say why.
    @Test(arguments: [
        ("living-rect--family-movie-nights", "degenerate-2"), ("living-rect--family-movie-nights", "degenerate-3"),
    ])
    func aLayoutThatDeclaresFewRelationsFailsItsCase(caseID: String, name: String) throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { $0.id == caseID })
        let room = try fixtures.room(evalCase.room)
        let url = repositoryRoot.appending(path: "Tests/AtelierEvalsTests/Degenerate/\(caseID)--\(name).layout.json")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: url)).validated(in: room)
        let outcome = EvalReference.outcome(of: layout, for: evalCase, in: room)
        #expect(!outcome.passed)
        #expect(!outcome.missingRules.isEmpty, "\(outcome)")
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("not judged by") }, "\(problems)")
    }

    /// The review's office layout: the desk chair faces the wall in the far corner, 1.5 m from the desk, and the lamp
    /// hangs over bare floor. `deskChairAtDesk`, one of the case's expected rules since Task 6, scores it 0, which
    /// lowers its soft score; it stays above the case's minimum of 0.70, parked until the owner's ratings settle it
    /// (entry 60). Since Task 9 the case fails it all the same: its lamp rests on nothing, which `surfaceSupported`
    /// makes invalid (entry 196). Its desk is in no zone, which the outcome reports without failing it.
    @Test func theOfficeLayoutWithItsChairInACornerFailsDeskChairAtDesk() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { $0.id == "office-small--video-calls" })
        #expect(evalCase.expectedRules.contains("deskChairAtDesk"))
        let room = try fixtures.room(evalCase.room)
        let url = repositoryRoot.appending(
            path: "Tests/AtelierEvalsTests/Degenerate/office-small--video-calls--degenerate-1.layout.json")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: url)).validated(in: room)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.summaries.first { $0.ruleID == "deskChairAtDesk" }?.score == 0)
        #expect(report.softScore >= evalCase.minimumSoftScore, "\(report.softScore)")
        let outcome = EvalReference.outcome(of: layout, for: evalCase, in: room)
        #expect(!outcome.passed)
        #expect(outcome.hardFailuresByRule == ["surfaceSupported": 1])
        #expect(outcome.missingRules.isEmpty)
        #expect(outcome.unzonedKinds == ["desk", "bookshelf", "tableLamp"])
    }

    @Test func theFireplaceCaseNeedsSeatingThatFacesTheFireplace() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { $0.id == "living-l-shaped--fireplace-gathering" })
        #expect(
            evalCase.requiredFocalPoints == [
                RequiredFocalPoint(purpose: .conversation, focalPoint: .feature(id: "fireplace-1"))
            ])
        let room = try fixtures.room(evalCase.room)
        var layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
        #expect(layout.zones.first { $0.purpose == .conversation }?.focalPoint == .feature(id: "fireplace-1"))
        // The reference's sofa looks at the fireplace, so the rule that judges it applies.
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.summaries.first { $0.ruleID == "seatingFacesFocal" }.map { ($0.score ?? 0) > 0 } == true)

        // Seating arranged around the coffee table instead, as the earlier reference was, fails the case.
        let index = try #require(layout.zones.firstIndex { $0.purpose == .conversation })
        layout.zones[index].focalPoint = .item(id: "coffee-table-1")
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("fireplace-1") }, "\(problems)")
    }

    @Test func aLayoutThatMovesAKeptItemIsRefused() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { !$0.brief.keptItems.isEmpty })
        let room = try fixtures.room(evalCase.room)
        var layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
        let kept = evalCase.brief.keptItems[0]
        let index = try #require(layout.items.firstIndex { $0.id == kept.id })
        layout.items[index].position.x += 0.1
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("kept item \(kept.id)") }, "\(problems)")
    }

    @Test func aLayoutMissingARequiredKindIsRefused() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { $0.id == "living-rect--family-movie-nights" })
        let room = try fixtures.room(evalCase.room)
        var layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
        layout.items.removeAll { $0.kind == .rug }
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("rug") }, "\(problems)")
    }
}
