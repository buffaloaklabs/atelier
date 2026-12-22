import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// What a critic and a person read of a finding ignored in a closet (decisions 1317 and 1410): the critic nothing, since
/// it does not see closets, and the person where it stands.
struct ClosetIgnorePromptTests {
    private static let note = "It only just fits."

    /// `bedroom-closets/dresser-in-walk-in` with `dresser-2` moved partly through its closet's wall, and every hard
    /// failure and soft loss of `closet-2` ignored.
    private func ignoredCloset() throws -> (room: PreparedRoom, layout: Layout) {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("bedroom-closets"))
        var layout = try fixtures.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let index = try #require(layout.items.firstIndex { $0.id == "dresser-2" })
        layout.items[index].position = Vec2(x: 1.55, z: -1.35)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(!report.isValid)
        layout.ignoredFindings = try zip(report.findings, report.findingIdentities).compactMap { finding, identity in
            guard finding.canBeIgnored, finding.closetID == "closet-2", let identity else { return nil }
            return try #require(
                IgnoredFinding(
                    finding, identity: identity,
                    problems: FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout),
                    note: Self.note, at: Date(timeIntervalSince1970: 1_800_000_000)))
        }
        #expect(layout.ignoredFindings?.isEmpty == false)
        layout.schemaVersion = Layout.ignoredFindingsSchemaVersion
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
        return (room, layout)
    }

    @Test func noPromptNamesAnIgnoredClosetFinding() async throws {
        let (room, layout) = try ignoredCloset()
        let dresser = try #require(layout.item("dresser-1"))
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(
                ScriptedCritiqueAnswers.move("dresser-1", dresser.position.x + 0.01, dresser.position.z)),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room,
            brief: DesignBrief(
                text: "A calm bedroom.", roomType: .bedroom, requiredZones: [], requiredKinds: [], keptItems: []),
            candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)], playbook: nil)
        #expect(model.requests.count == 3)
        for request in model.requests {
            for hidden in ["The owner accepted", "what the owner accepted", "closet-2:", Self.note, "ignoredFindings"] {
                #expect(!request.prompt.contains(hidden), "\(hidden)")
            }
            // The one line of words that says what stands in the closets, once.
            #expect(request.prompt.components(separatedBy: "dresser-2").count <= 2)
        }
        // The revised layout and the one chosen keep the list as it was.
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.repairRejection == nil && review.worsenedIgnore == nil)
        #expect(review.revisedLayout?.ignoredFindings == layout.ignoredFindings)
        #expect(outcome.chosen?.ignoredFindings == layout.ignoredFindings)
        #expect(outcome.chosen?.item("dresser-2") == layout.item("dresser-2"))
    }

    @Test func aPersonReadsWhichClosetIsMeant() throws {
        let (room, layout) = try ignoredCloset()
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let text = ReportFormatter.text(
            report, room: room.room, layout: layout, verbose: false, units: .feetAndInches)
        #expect(text.contains("  containment (Inside the room): closet-2 · dresser-2 — "), "\(text)")
        #expect(CandidateComparison.acceptedLines(report).isEmpty)
    }

    /// Feedback on a revision that worsens a closet's accepted finding says so without naming it.
    @Test func feedbackNamesNoIgnoredClosetFinding() throws {
        let (room, layout) = try ignoredCloset()
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        var record = CandidateReviewRecord(
            candidateID: "a", keep: false, rationale: "", proposed: 1, applied: [0], refused: [], issues: [],
            softScoreBefore: 0.8, softScoreAfter: 0.8, revisionKept: false)
        record.worsenedIgnore = RuleIgnore(
            identity: try #require(layout.ignoredFindings?.first).identity, outcome: .worse, score: nil,
            reason: "it moved")
        #expect(record.worsenedIgnoreSentence?.contains("(closet-2 · dresser-2) worse: it moved") == true)
        let lines = CritiqueLoop.feedback(
            on: record, rejection: nil, report: report,
            revisions: [.edit(ProposedEdit(operation: "move", itemID: "dresser-1"))], room: room.room)
        #expect(
            lines.last
                == "The revised layout was not kept: it makes a finding the owner accepted worse, so the candidate stays "
                + "as it was.")
    }
}
