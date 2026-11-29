import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The report's profile parts: each card's profile, its fit, its deferrals and a critiqued run's rounds.
struct ReportProfileTests {
    private let started = Date(timeIntervalSince1970: 1_790_000_000)

    private func outcome(
        profileID: String?, path: String = "direct", report: RuleReport, fit: ProfileFit? = nil,
        critique: [CritiqueRound]? = nil, rationale: String = "Sofa faces the TV."
    ) -> CaseOutcome {
        var outcome = CaseOutcome(
            caseID: "living-rect--a", model: "scripted:one", path: path, generated: true, hardValid: true,
            hardFailuresByRule: [:], softScore: report.softScore, requiredZonesCovered: true,
            requiredKindsPresent: true, missingZones: [], missingKinds: [], droppedItems: 0, meetsThreshold: true,
            passed: true,
            record: GenerationRecord(
                model: "scripted:one", path: path, startedAt: started, latencySeconds: 4, rawJSON: "{}"),
            report: report, rationale: rationale)
        outcome.profileID = profileID
        outcome.fit = fit
        outcome.critique = critique
        return outcome
    }

    private func run(_ path: String = "direct", profiles: [String]? = nil) -> RunInfo {
        RunInfo(
            name: "20261127-120000-profiles", startedAt: started, models: ["scripted:one"],
            cases: [livingRectCase("living-rect--a")], attachPlanImage: false, status: .completed, path: path,
            playbook: profiles == nil ? nil : true, profiles: profiles)
    }

    private func render(_ run: RunInfo, _ outcomes: [CaseOutcome]) -> String {
        HTMLReport.render(run: run, summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
    }

    /// A report under `profileID` with one deferred `wallAnchoring` finding that would have scored 0.20.
    private func deferredReport(profileID: String) -> RuleReport {
        let findings = [
            RuleFinding(
                ruleID: "wallAnchoring", status: .deferred, severity: .soft(weight: 2), itemIDs: ["sofa-1"],
                score: 0.2, message: "sofa-1 stands 1′ 4″ off the wall."),
            RuleFinding(
                ruleID: "alignment", status: .pass, severity: .soft(weight: 1), itemIDs: ["sofa-1"], score: 0.9,
                message: "sofa-1 is turned 1°."),
        ]
        let summaries = [
            RuleSummary(
                ruleID: "wallAnchoring", name: "Wall anchoring", severity: .soft(weight: 2), status: .deferred,
                score: nil, findingCount: 1, failureCount: 0),
            RuleSummary(
                ruleID: "alignment", name: "Alignment", severity: .soft(weight: 1), status: .pass, score: 0.9,
                findingCount: 1, failureCount: 0),
        ]
        return RuleReport(
            findings: findings, isValid: true, hardFailureCount: 0, softScore: 0.9, summaries: summaries,
            profileID: profileID,
            deferrals: [RuleDeferral(ruleID: "wallAnchoring", dimension: .floated, itemIDs: ["sofa-1"], score: 0.2)],
            softScoreWithoutDeferrals: 0.5)
    }

    private func fit(_ profileID: String?) -> ProfileFit {
        ProfileFit(
            profileID: profileID,
            readings: [
                TendencyReading(
                    measure: .floated, value: 1, target: Tendency(measure: .floated, minimum: 0.5, maximum: nil),
                    inside: true, miss: 0),
                TendencyReading(
                    measure: .openFloor, value: 0.4, target: Tendency(measure: .openFloor, minimum: 0.65, maximum: nil),
                    inside: false, miss: 0.25),
                TendencyReading(measure: .plants, value: 1, target: nil, inside: nil, miss: nil),
            ],
            inside: 1, targeted: 2, share: 0.5, miss: 0.125)
    }

    @Test func theReportShowsProfileFitDeferralsAndRationale() {
        let profiled = outcome(
            profileID: "mid-century-modern", report: deferredReport(profileID: "mid-century-modern"),
            fit: fit("mid-century-modern"))
        let plain = outcome(
            profileID: nil,
            report: RuleReport(findings: [], isValid: true, hardFailureCount: 0, softScore: 0.8, summaries: []),
            fit: fit(nil))
        let html = render(run(profiles: ["mid-century-modern", "none"]), [profiled, plain])
        // Each card names its profile, and the rating key tells them apart.
        #expect(html.contains("data-profile=\"mid-century-modern\""))
        #expect(html.contains("· mid-century-modern</h3>"))
        #expect(html.contains("· no profile</h3>"))
        // The fit table: measure, value, target, inside.
        #expect(html.contains("<h4>Fit to mid-century-modern: 1 of 2 targets met</h4>"), "\(html)")
        #expect(html.contains("<td>openFloor</td><td>0.40</td><td>at least 0.65</td><td>no</td>"), "\(html)")
        #expect(html.contains("<td>floated</td><td>1.00</td><td>at least 0.50</td><td>yes</td>"))
        #expect(html.contains("<td>plants</td><td>1.00</td><td>—</td><td>—</td>"))
        // The deferrals, each with what its finding would have scored, and the score without them.
        #expect(html.contains("<h4>Deferred to the profile</h4>"))
        #expect(html.contains("<b>wallAnchoring</b> (sofa-1): would have scored 0.20"), "\(html)")
        #expect(html.contains("Soft score without deferrals 0.50"))
        // The model table has a row per profile, with the mean fit.
        #expect(html.contains("<th>Profile</th>"))
        #expect(html.contains("<td>mid-century-modern</td>"))
        #expect(html.contains("<td>none</td>"))
        #expect(html.contains("<th>Mean fit</th>"))
        // A deferred rule is not among the costliest.
        #expect(!html.contains("Soft rules that cost the most</h4><ul><li><b>Wall anchoring</b>"))

        let round = CritiqueRound(
            number: 1,
            reviews: [
                CandidateReviewRecord(
                    candidateID: "mid-century-modern", keep: false, rationale: "Pull the chair in.", proposed: 2,
                    applied: [0],
                    refused: [RefusedEdit(index: 1, reason: .lockedItem, message: "sofa-1 is the person's own.")],
                    issues: [], softScoreBefore: 0.5, softScoreAfter: 0.55, revisionKept: true)
            ])
        var critiqued = outcome(
            profileID: nil, path: "critiqued", report: deferredReport(profileID: "mid-century-modern"),
            fit: fit("mid-century-modern"), critique: [round], rationale: "The floated sofa suits the brief.")
        critiqued.record.model = "critic"
        let critiquedHTML = render(run("critiqued", profiles: ["mid-century-modern", "none"]), [critiqued])
        #expect(critiquedHTML.contains("· chose mid-century-modern</h3>"), "\(critiquedHTML)")
        #expect(critiquedHTML.contains("<h4>The critic's choice</h4><p>The floated sofa suits the brief.</p>"))
        #expect(critiquedHTML.contains("Round 1"))
        #expect(
            critiquedHTML.contains(
                "mid-century-modern: revise, 2 proposed, 1 applied, 1 refused; plain 0.50 → 0.55, kept"),
            "\(critiquedHTML)")
        #expect(critiquedHTML.contains("Pull the chair in."))
        #expect(critiquedHTML.contains("refused lockedItem: sofa-1 is the person&#39;s own."))
        #expect(!critiquedHTML.contains("data-profile"))
    }

    @Test func aReportWithoutProfilesIsUnchanged() {
        let plain = outcome(
            profileID: nil,
            report: RuleReport(findings: [], isValid: true, hardFailureCount: 0, softScore: 0.8, summaries: []))
        let html = render(run(), [plain])
        for absent in [
            "data-profile", "<th>Profile</th>", "<th>Mean fit</th>", "Fit to", "Deferred to the profile",
            "without deferrals", "Round 1", "· no profile", "· chose",
        ] {
            #expect(!html.contains(absent), "\(absent)")
        }
        #expect(
            html.contains(
                "<thead><tr><th>Model</th><th>Path</th><th>Cases</th><th>Passed</th><th>Generated</th>"
                    + "<th>Hard-valid</th><th>Coverage</th><th>Mean soft score</th><th>Median latency</th>"
                    + "<th>Mean tokens in / out</th><th>Timeouts</th><th>Transport errors</th><th>Setup errors</th>"
                    + "<th>Usage limit</th><th>Hard failures</th></tr></thead>"))
        #expect(html.contains("<h3>scripted:one</h3>"))
        #expect(html.contains("<h4>Rationale</h4><p>Sofa faces the TV.</p>"))
    }
}
