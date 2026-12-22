import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// What a critic and the blind judge read of the findings the owner ignored: their names, and nothing the owner wrote
/// (decision 1410).
struct IgnoredFindingPromptTests {
    private static let note = "we never use this door"
    private static let line = "The owner accepted: Door swing clear on door-1"

    private let brief = DesignBrief(
        text: "A living room for movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
        keptItems: [])

    /// `living-rect/chair-in-door-swing` with its door-swing failure ignored, with a note.
    private func ignoredSwing() throws -> (room: PreparedRoom, layout: Layout) {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("living-rect"))
        var layout = try fixtures.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        let identity = try #require(report.findingIdentities[index])
        layout.ignoredFindings = [
            try #require(
                IgnoredFinding(
                    report.findings[index], identity: identity, note: Self.note,
                    at: Date(timeIntervalSince1970: 1_800_000_000)))
        ]
        return (room, layout)
    }

    private func review(_ room: PreparedRoom, _ layout: Layout) -> String {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let table = CandidateComparison.table([
            CandidateComparison.Row(
                id: "a", profileTitle: nil, report: report, fit: ProfileFit.measure(layout, in: room, profile: nil),
                itemCount: layout.items.count)
        ])
        let (instructions, prompt) = CritiquePrompt.review(
            room: room.room, brief: brief, candidate: CritiquePrompt.Candidate(id: "a", layout: layout, report: report),
            comparison: table, selection: nil)
        return instructions + "\n" + prompt
    }

    private func count(_ text: String, in whole: String) -> Int {
        whole.components(separatedBy: text).count - 1
    }

    @Test func theReviewPromptNamesWhatTheOwnerAccepted() throws {
        let (room, layout) = try ignoredSwing()
        let prompt = review(room, layout)
        // Under the table by the candidate's ID, and in the candidate's own report.
        #expect(count("a: " + Self.line, in: prompt) == 1)
        #expect(count("\n" + Self.line + "\n", in: prompt) == 1)
        #expect(count(Self.line, in: prompt) == 2)
        for hidden in [
            Self.note, "ignoredFindings", "swingReach", "reach into the swing", "2027-01-15", "FAIL doorSwing",
        ] {
            #expect(!prompt.contains(hidden), "\(hidden)")
        }
        #expect(prompt.contains("Every hard rule passes but for what the owner accepted."))
        #expect(!review(room, layout.withoutIgnoredFindings()).contains("owner accepted"))
    }

    /// Verbose too, a report for a model gives no measurement of an ignored finding, and its header says nothing of the
    /// score without ignores.
    @Test func aReportForAModelGivesNoNumberForAnIgnoredFinding() throws {
        let (room, layout) = try ignoredSwing()
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        for verbose in [false, true] {
            let text = ReportFormatter.text(
                report, room: room.room, layout: layout, verbose: verbose, units: .meters)
            #expect(count(Self.line, in: text) == 1)
            for hidden in [Self.note, "reach into the swing", "without them", "Ignored:", "′"] {
                #expect(!text.contains(hidden), "\(hidden), verbose \(verbose)")
            }
        }
    }

    @Test func thePlacementJSONHoldsNoIgnores() throws {
        let (_, layout) = try ignoredSwing()
        let placement = CritiquePrompt.placement(layout)
        #expect(!placement.contains("ignoredFindings"))
        #expect(!placement.contains(Self.note))
        #expect(placement == CritiquePrompt.placement(layout.withoutIgnoredFindings()))
    }

    @Test func theJudgePromptHoldsNoIgnores() throws {
        let (room, layout) = try ignoredSwing()
        let canonical = JudgePrompt.canonical(layout, letter: "A")
        #expect(canonical.ignoredFindings == nil)
        #expect(canonical == JudgePrompt.canonical(layout.withoutIgnoredFindings(), letter: "A"))
        let prompt = JudgePrompt.prompt(
            room: room.room, brief: brief, layouts: [("A", canonical)],
            labels: [JudgePrompt.Label(profile: nil, noneID: "none")])
        #expect(!prompt.prompt.contains("accepted"))
        #expect(!prompt.prompt.contains(Self.note))
    }

    /// A revision that takes the chair 10 cm deeper into the swing makes the accepted finding a hard failure again, so
    /// the placement it asks for never replaces the candidate's: the loop keeps only what repair makes valid of it, in
    /// which the accepted finding is no worse than it was.
    @Test func aRevisionThatWorsensAnAcceptedFindingIsNotKept() async throws {
        let (room, layout) = try ignoredSwing()
        let chair = try #require(layout.item("armchair-1")).position
        let deeper = Vec2(x: chair.x, z: chair.z - 0.1)
        let edited = try #require(
            EditApplier.apply([.move(itemID: "armchair-1", position: deeper)], to: layout, in: room).layout)
        let worse = RuleCatalog.standard.evaluate(prepared: room, layout: edited)
        #expect(!worse.isValid)
        #expect(worse.ignores?.map(\.outcome) == [.worse])

        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("armchair-1", deeper.x, deeper.z)),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: brief, candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)],
            playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0])
        let kept = outcome.candidates[0].layout
        #expect(kept.item("armchair-1")?.position != deeper)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: kept)
        #expect(report.isValid)
        #expect(report.ignores?.contains { $0.outcome == .worse } == false)
        // Repair keeps the owner's ignores, so the layout chosen still holds them.
        #expect(kept.ignoredFindings == layout.ignoredFindings)
        #expect(outcome.chosen?.ignoredFindings == layout.ignoredFindings)
    }
}
