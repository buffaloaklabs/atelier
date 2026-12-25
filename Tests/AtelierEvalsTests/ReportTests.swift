import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct ReportTests {
    private let started = Date(timeIntervalSince1970: 1_790_000_000)

    private func outcome(
        _ caseID: String,
        model: String,
        passed: Bool = true,
        softScore: Double = 0.85,
        rationale: String? = "Sofa faces the TV.",
        findings: [RuleFinding] = [],
        summaries: [RuleSummary] = [],
        error: String? = nil,
        answer: String? = nil
    ) -> CaseOutcome {
        let failure =
            error.map { transport($0) } ?? answer.map { GenerationRecord.Failure(kind: .answer, message: $0) }
        let generated = failure == nil
        return CaseOutcome(
            caseID: caseID, model: model, path: "direct", generated: generated, hardValid: generated,
            hardFailuresByRule: [:], softScore: generated ? softScore : nil, requiredZonesCovered: generated,
            requiredKindsPresent: generated, missingZones: [], missingKinds: passed ? [] : ["rug"], droppedItems: 0,
            meetsThreshold: generated, passed: passed && generated,
            record: GenerationRecord(
                model: model, path: "direct", startedAt: started, latencySeconds: 12.5, inputTokens: 900,
                outputTokens: 300, rawJSON: answer == nil ? "{}" : "Sure! Here is a cozy layout.", failure: failure),
            report: generated
                ? RuleReport(
                    findings: findings, isValid: true, hardFailureCount: 0, softScore: softScore, summaries: summaries)
                : nil,
            rationale: generated ? rationale : nil)
    }

    private func run(cases: [String] = ["living-rect--a", "living-rect--b"]) -> RunInfo {
        RunInfo(
            name: "20260921-141320-test", startedAt: started, models: ["claude-code:claude-opus-5-5", "pcc"],
            cases: cases.map { livingRectCase($0) }, attachPlanImage: true, status: .completed)
    }

    // MARK: HTML report

    @Test func reportEscapesModelSuppliedText() {
        let hostile = "<script>alert('owned')</script> & \"quoted\""
        let finding = RuleFinding(
            ruleID: "alignment", status: .fail, severity: .soft(weight: 1), itemIDs: ["x"], score: 0,
            message: "\(hostile) is turned 12° from wall-1.")
        let summary = RuleSummary(
            ruleID: "alignment", name: "Aligned to the walls", severity: .soft(weight: 1), status: .fail, score: 0,
            findingCount: 1, failureCount: 1)
        let outcomes = [
            outcome(
                "living-rect--a", model: "claude-code:claude-opus-5-5", rationale: hostile, findings: [finding],
                summaries: [summary]),
            outcome("living-rect--b", model: "pcc", error: "CLI said \(hostile)"),
        ]
        var info = run()
        info.cases[0].brief.text = "Brief with \(hostile)"
        let html = HTMLReport.render(
            run: info, summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
        #expect(!html.contains("<script>alert"))
        #expect(!html.contains("\"quoted\""))
        #expect(html.contains("&lt;script&gt;alert(&#39;owned&#39;)&lt;/script&gt; &amp; &quot;quoted&quot;"))
        #expect(html.components(separatedBy: "<script").count == 2, "only the report's own script")
    }

    @Test func reportContainsOneCardPerOutcome() {
        let outcomes = [
            outcome("living-rect--a", model: "claude-code:claude-opus-5-5"),
            outcome("living-rect--a", model: "pcc", passed: false),
            outcome("living-rect--b", model: "claude-code:claude-opus-5-5"),
            outcome("living-rect--b", model: "pcc", error: "timed out"),
        ]
        let plans = [outcomes[0].fileStem: #"<svg xmlns="http://www.w3.org/2000/svg"><rect/></svg>"#]
        let html = HTMLReport.render(
            run: run(), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: plans)
        #expect(html.components(separatedBy: "<article class=\"card").count - 1 == 4)
        #expect(html.components(separatedBy: "<section class=\"case\"").count - 1 == 2)
        #expect(html.components(separatedBy: "<input type=\"radio\"").count - 1 == 4 * 5)
        #expect(html.components(separatedBy: "<textarea").count - 1 == 4)
        #expect(html.contains("data:image/svg+xml;base64,"))
        #expect(html.contains("Plan unavailable"))
        #expect(html.contains("Export ratings"))
        #expect(html.contains("ratings.json"))
        #expect(html.contains("localStorage"))
        #expect(html.contains("prefers-color-scheme: dark"))
        // One summary row per model, with each rate's denominator.
        #expect(html.components(separatedBy: "<tr class=\"summary-row\"").count - 1 == 2)
        #expect(html.contains("<th>Timeouts</th><th>Transport errors</th><th>Setup errors</th><th>Usage limit</th>"))
        #expect(html.contains("its unusable answers and its calls that ran to the time limit"))
        #expect(html.contains("<td>1 of 1 (100%)</td>"))
    }

    /// A run recorded before `eval run` refused a repeated name can still be reported (decision 1670).
    @Test func aRunThatNamesAModelTwiceHasAReport() throws {
        let outcomes = [outcome("living-rect--a", model: "b"), outcome("living-rect--a", model: "a")]
        var info = run()
        info.models = ["b", "b", "a"]
        let html = HTMLReport.render(
            run: info, summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
        #expect(html.components(separatedBy: "<article class=\"card").count - 1 == 2)
    }

    /// Whatever reads the run after it was stored sees the model once, so a run made from it names it once too.
    @Test func aStoredRunThatNamesAModelTwiceIsReadWithItOnce() throws {
        var info = run()
        info.models = ["b", "a", "b"]
        let read = try ContractCoding.decoder.decode(RunInfo.self, from: ContractCoding.encoder.encode(info))
        #expect(read.models == ["b", "a"])
    }

    @Test func reportOpensWithTheRatingGuideBeforeTheModels() throws {
        let outcomes = [outcome("living-rect--a", model: "m"), outcome("living-rect--b", model: "m")]
        let html = HTMLReport.render(
            run: run(), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
        #expect(html.components(separatedBy: "How to rate these layouts").count - 1 == 1)
        let guide = try #require(html.range(of: "<section class=\"guide prose\"><details open>"))
        let main = try #require(html.range(of: "<main>"))
        let models = try #require(html.range(of: "<h2>Models</h2>"))
        #expect(main.upperBound <= guide.lowerBound && guide.upperBound <= models.lowerBound)
        #expect(html.contains("would you set this room up this way?"))
        #expect(html.contains(".guide { margin-top: 16px;"))
        #expect(html.contains(".guide summary { color: var(--text); }"))
        // Whether the guide was collapsed is remembered per run, beside the ratings.
        #expect(html.contains("\"atelier-guide:\" + document.body.dataset.run"))
        // Two cases are too few for a list of where to start, and the guide is the owner's text as written.
        #expect(!html.contains("A good place to start"))
        let text = HTMLReport.ratingGuide([])
        #expect(text.hasPrefix("<section class=\"guide prose\"><details open><summary>"))
        #expect(text.hasSuffix("</details></section>"))
        #expect(!text.contains("\n\n"))
        #expect(text.contains("</ul>\n<h4>What to put in the notes</h4>"))
    }

    @Test func ratingGuideSuggestsACasePerRoomTypeAndOneWithKeptItems() throws {
        func evalCase(_ id: String, room: String, type: RoomType, keeps: Bool = false) -> EvalCase {
            let kept = PlacedItem(
                id: "kept-sofa", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2, depth: 0.9, height: 0.8),
                position: Vec2(x: 1, z: 1), yawDegrees: 0, locked: true, placedBy: .user)
            return EvalCase(
                id: id, room: room,
                brief: DesignBrief(
                    text: "A room.", roomType: type, requiredZones: [], requiredKinds: [],
                    keptItems: keeps ? [kept] : []),
                minimumSoftScore: 0.7)
        }
        let cases = [
            evalCase("living-rect--a", room: "living-rect", type: .livingRoom),
            evalCase("living-rect--keeps", room: "living-rect", type: .livingRoom, keeps: true),
            evalCase("office-small--a", room: "office-small", type: .homeOffice),
            evalCase("office-small--b", room: "office-small", type: .homeOffice),
            // In the run but with no outcome, so it has no section to link to.
            evalCase("dining-rect--a", room: "dining-rect", type: .diningRoom),
            evalCase("bedroom-rect--a", room: "bedroom-rect", type: .bedroom),
        ]
        var info = run()
        info.cases = cases
        let outcomes = cases.filter { $0.id != "dining-rect--a" }.map { outcome($0.id, model: "m") }
        let html = HTMLReport.render(
            run: info, summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
        let intro = try #require(html.range(of: "A good place to start, cases that cover each kind of room:"))
        let notes = try #require(html.range(of: "<h4>What to put in the notes</h4>"))
        let which = try #require(html.range(of: "<h4>Which layouts to rate</h4>"))
        #expect(which.upperBound <= intro.lowerBound && intro.upperBound <= notes.lowerBound)
        let list = String(html[intro.upperBound..<notes.lowerBound])
        let links = list.matches(of: /href="#([^"]+)"/).map { String($0.1) }
        #expect(links == ["living-rect--a", "living-rect--keeps", "office-small--a", "bedroom-rect--a"])
        for link in links {
            #expect(html.contains("<section class=\"case\" id=\"\(link)\">"), "\(link)")
        }
    }

    @Test func reportShowsKindsInNoZoneAsInformationOnAPassingCard() {
        var passing = outcome("living-rect--a", model: "m")
        passing.unzonedKinds = ["bench"]
        let html = HTMLReport.render(
            run: run(), summaries: EvalMetrics.summarize([passing]), outcomes: [passing], plans: [:])
        #expect(html.contains("In no zone: bench"))
        #expect(!html.contains("<ul class=\"reasons\">"))
    }

    @Test func reportShowsConversionIssuesAndUnusableAnswers() {
        var converted = outcome("living-rect--a", model: "claude-code:claude-opus-5-5")
        converted.droppedItems = 1
        converted.record.issues = [
            ValidationIssue(
                path: "/items/3/kind", problem: "is 'hovercraft', not a known furniture kind; the item was dropped"),
            ValidationIssue(
                path: "/zones/1/focalID", problem: "names unknown item '<b>tv</b>'; the focal point was cleared"),
        ]
        var prose = outcome("living-rect--b", model: "pcc", answer: "could not decode a layout")
        prose.record.rawJSON = "Sure! <b>Sofa</b> by the window."
        let outcomes = [converted, prose]
        let html = HTMLReport.render(
            run: run(), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: [:])
        #expect(html.contains("1 item dropped"))
        #expect(html.contains("/items/3/kind: is &#39;hovercraft&#39;"))
        #expect(html.contains("names unknown item &#39;&lt;b&gt;tv&lt;/b&gt;&#39;"))
        #expect(html.contains("The answer was unusable: could not decode a layout"))
        #expect(
            html.contains(
                "<details class=\"raw\"><summary>The model's answer</summary><pre>Sure! &lt;b&gt;Sofa&lt;/b&gt; by the window.</pre></details>"
            ))
        #expect(html.contains(".card, .card * { overflow-wrap: anywhere; }"))
        // Plans draw in the renderer's light theme whatever the page's theme is.
        #expect(html.contains("img.plan { color-scheme: light; background: #ffffff; }"))
    }

    @Test func reportMakesNoNetworkReferences() {
        let outcomes = [outcome("living-rect--a", model: "pcc")]
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><rect/></svg>"#
        let html = HTMLReport.render(
            run: run(cases: ["living-rect--a"]), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes,
            plans: [outcomes[0].fileStem: svg])
        let namespaces = ["http://www.w3.org/2000/svg", "http://www.w3.org/1999/xlink"]
        var stripped = html
        for namespace in namespaces { stripped = stripped.replacingOccurrences(of: namespace, with: "") }
        #expect(!stripped.contains("http://"))
        #expect(!stripped.contains("https://"))
        #expect(!stripped.contains("<link"))
        #expect(!stripped.contains("src=\"//"))
        #expect(!stripped.contains("@import"))
    }

    @Test func reportListsTheCostliestSoftRules() {
        let summaries = [
            ("alignment", 1.0, 0.9), ("rugSizing", 2.0, 0.0), ("balance", 1.0, 1.0),
            ("primaryWalkway", 3.0, 0.5), ("deadZone", 1.0, 0.2), ("wallAnchoring", 2.0, 0.6),
            ("furnitureScale", 2.0, 0.95),
        ]
        .map { id, weight, score in
            RuleSummary(
                ruleID: RuleID(rawValue: id), name: "Rule \(id)", severity: .soft(weight: weight),
                status: score > 0 ? .pass : .fail, score: score, findingCount: 1, failureCount: score > 0 ? 0 : 1)
        }
        let outcomes = [outcome("living-rect--a", model: "pcc", summaries: summaries)]
        let html = HTMLReport.render(
            run: run(cases: ["living-rect--a"]), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes,
            plans: [:])
        // Cost is weight × (1 − score): rugSizing 2.0, primaryWalkway 1.5, deadZone 0.8, wallAnchoring 0.8,
        // furnitureScale 0.1; alignment (0.1) ties furnitureScale but comes later, and balance costs nothing.
        let order = ["Rule rugSizing", "Rule primaryWalkway", "Rule deadZone", "Rule wallAnchoring"]
        let positions = order.map { html.range(of: $0)?.lowerBound }
        #expect(positions.allSatisfy { $0 != nil })
        #expect(positions.compactMap { $0 } == positions.compactMap { $0 }.sorted())
        #expect(!html.contains("Rule balance"))
    }

    @Test func aDeferredFindingIsNeverARulesWorst() {
        // balance deferred in part keeps a score; its deferred finding must not be shown as its worst.
        let report = RuleReport(
            findings: [
                RuleFinding(
                    ruleID: "balance", status: .deferred, severity: .soft(weight: 1), score: 0.1,
                    message: "Deferred balance finding."),
                RuleFinding(
                    ruleID: "balance", status: .pass, severity: .soft(weight: 1), score: 0.6,
                    message: "Applied balance finding."),
            ], isValid: true, hardFailureCount: 0, softScore: 0.6,
            summaries: [
                RuleSummary(
                    ruleID: "balance", name: "Balance", severity: .soft(weight: 1), status: .pass, score: 0.4,
                    findingCount: 2, failureCount: 0)
            ], profileID: "classical-symmetry", deferrals: [], softScoreWithoutDeferrals: 0.4)
        let costly = HTMLReport.costliestSoftRules(report)
        #expect(costly.count == 1)
        #expect(costly.first?.1?.message == "Applied balance finding.")
    }

    @Test func runnerWritesTheReport() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "report")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        _ = try await EvalRunner(
            cases: [livingRectCase("living-rect--a")], models: [descriptor("m", model: scriptedModel())],
            fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false, planSVG: FakePlanSVG()
        ).run { _ in }
        let html = try String(contentsOf: store.reportURL, encoding: .utf8)
        #expect(html.contains("living-rect--a"))
        #expect(html.contains("data:image/svg+xml;base64,"))
    }

    // MARK: Ratings

    @Test func ratingsRoundTripThroughImport() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EvalRunStore(root: directory)
        try store.append(outcome("living-rect--a", model: "pcc"))
        try store.append(outcome("living-rect--b", model: "pcc"))

        // The shape the report's export button writes.
        let exported = Data(
            """
            [
              {"caseID": "living-rect--a", "model": "pcc", "path": "direct", "stars": 4,
               "notes": "Good flow; the rug is small.", "ratedAt": "2026-09-28T21:04:05.120Z"},
              {"caseID": "living-rect--b", "model": "pcc", "path": "direct", "stars": 0,
               "notes": "Not sure yet.", "ratedAt": "2026-09-28T21:05:00.000Z"}
            ]
            """.utf8)
        let download = directory.appending(path: "download.json")
        try exported.write(to: download)
        try Ratings.import(from: download, into: store)
        var ratings = try Ratings.load(from: store)
        #expect(ratings.map(\.stars) == [4, 0])
        #expect(ratings.first?.notes == "Good flow; the rug is small.")

        // A later export replaces an earlier rating of the same layout and keeps the rest.
        try Data(
            """
            [{"caseID": "living-rect--a", "model": "pcc", "path": "direct", "stars": 5, "notes": "On reflection, great.",
              "ratedAt": "2026-09-29T08:00:00Z"}]
            """.utf8
        ).write(to: download)
        try Ratings.import(from: download, into: store)
        ratings = try Ratings.load(from: store)
        #expect(ratings.count == 2)
        #expect(ratings.first { $0.caseID == "living-rect--a" }?.stars == 5)
    }

    @Test func ratingsForUnknownLayoutsOrOutOfRangeStarsAreRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EvalRunStore(root: directory)
        try store.append(outcome("living-rect--a", model: "pcc"))
        let download = directory.appending(path: "download.json")
        for bad in [
            #"[{"caseID": "living-rect--z", "model": "pcc", "path": "direct", "stars": 3, "notes": "", "ratedAt": "2026-09-28T21:04:05Z"}]"#,
            #"[{"caseID": "living-rect--a", "model": "pcc", "path": "direct", "stars": 6, "notes": "", "ratedAt": "2026-09-28T21:04:05Z"}]"#,
        ] {
            try Data(bad.utf8).write(to: download)
            #expect(throws: RatingsError.self) { try Ratings.import(from: download, into: store) }
        }
        #expect(!FileManager.default.fileExists(atPath: store.ratingsURL.path))
    }

    // MARK: Comparison and summary

    @Test func comparisonFindsFlippedCases() {
        let before = [
            outcome("c1", model: "m", passed: true, softScore: 0.80),
            outcome("c2", model: "m", passed: false, softScore: 0.60),
            outcome("c3", model: "m", passed: true, softScore: 0.90),
            outcome("c1", model: "gone", passed: true),
        ]
        let after = [
            outcome("c1", model: "m", passed: false, softScore: 0.70),
            outcome("c2", model: "m", passed: true, softScore: 0.80),
            outcome("c3", model: "m", passed: true, softScore: 0.90),
            outcome("c1", model: "new", passed: true),
        ]
        let report = RunComparison.compare(before, after)
        let m = report.models.first { $0.model == "m" }
        #expect(m?.nowPassing == ["c2"])
        #expect(m?.nowFailing == ["c1"])
        #expect(m?.passRateBefore == 2.0 / 3)
        #expect(m?.passRateAfter == 2.0 / 3)
        #expect(report.models.map(\.model) == ["gone", "m", "new"])
        #expect(report.models.first { $0.model == "gone" }?.passRateAfter == nil)
        let markdown = report.markdown
        #expect(markdown.contains("| m | direct |"))
        #expect(markdown.contains("now passing: c2"))
        #expect(markdown.contains("now failing: c1"))
    }

    @Test func comparisonUsesOnlyCasesInBothRuns() {
        let before = [
            outcome("c1", model: "m", passed: true), outcome("c2", model: "m", passed: false),
            outcome("old", model: "m", passed: false),
        ]
        let after = [
            outcome("c1", model: "m", passed: true), outcome("c2", model: "m", passed: false),
            outcome("new1", model: "m", passed: true), outcome("new2", model: "m", passed: true),
        ]
        let report = RunComparison.compare(before, after)
        #expect(report.casesOnlyInFirst == ["old"])
        #expect(report.casesOnlyInSecond == ["new1", "new2"])
        let m = report.models.first
        #expect(m?.passRateBefore == 0.5)
        #expect(m?.passRateAfter == 0.5)
        #expect(
            report.markdown.contains(
                "Compared the 2 cases in both runs; left out 1 only in the first run and 2 only in the second."))
    }

    @Test func comparisonPrintsDenominatorsAndCountsOnlyScoredFlips() {
        let before = [
            outcome("c1", model: "m", passed: true), outcome("c2", model: "m", passed: false),
            outcome("c1", model: "gone", passed: true), outcome("c1", model: "flaky", error: "timed out"),
        ]
        let after = [
            // c2 was not scored this time, so it does not count as flipped, whatever it was before.
            outcome("c1", model: "m", passed: true), outcome("c2", model: "m", error: "rate limited"),
            outcome("c1", model: "new", passed: true), outcome("c1", model: "flaky", passed: true),
        ]
        let report = RunComparison.compare(before, after)
        let markdown = report.markdown
        #expect(markdown.contains("| m | direct | 1 of 2 (50%) → 1 of 1 (100%) |"))
        #expect(markdown.contains("| gone | direct | 1 of 1 (100%) → not in this run |"))
        #expect(markdown.contains("| new | direct | not in this run → 1 of 1 (100%) |"))
        #expect(markdown.contains("| flaky | direct | nothing scored → 1 of 1 (100%) |"))
        #expect(report.models.allSatisfy { $0.nowPassing.isEmpty && $0.nowFailing.isEmpty })
        #expect(markdown.contains("No case changed between pass and fail."))
    }

    @Test func comparisonSaysWhetherTheRunsUsedTheSamePrompt() {
        let outcomes = [outcome("living-rect--a", model: "m")]
        func run(_ digests: [String]) -> RunInfo {
            var info = self.run()
            info.prompts = digests.map {
                PromptRecord(
                    templateDigest: $0, caseDigests: [:], commit: nil, recordedAt: Date(timeIntervalSince1970: 0))
            }
            return info
        }
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "b", count: 64)
        let same = RunComparison.compare(outcomes, outcomes, firstRun: run([a]), secondRun: run([a]))
        #expect(same.markdown.contains("Both runs used the same prompt"), "\(same.markdown)")
        let different = RunComparison.compare(outcomes, outcomes, firstRun: run([a]), secondRun: run([b]))
        #expect(different.markdown.contains("different prompts"), "\(different.markdown)")
        #expect(different.markdown.contains("aaaaaaaaaaaa") && different.markdown.contains("bbbbbbbbbbbb"))
        let unknown = RunComparison.compare(outcomes, outcomes, firstRun: run([]), secondRun: run([a]))
        #expect(unknown.markdown.contains("did not record its prompt"), "\(unknown.markdown)")
        let mixed = RunComparison.compare(outcomes, outcomes, firstRun: run([a]), secondRun: run([a, b]))
        #expect(mixed.markdown.contains("more than one prompt"), "\(mixed.markdown)")
    }

    @Test func summaryHardFailuresNameTheirProfile() {
        var plain = outcome("living-rect--a", model: "claude-code:claude-fable-5-2", passed: false)
        plain.hardValid = false
        plain.hardFailuresByRule = ["containment": 1]
        var styled = outcome("living-rect--a", model: "claude-code:claude-fable-5-2", passed: false)
        styled.profileID = "japandi"
        styled.hardValid = false
        styled.hardFailuresByRule = ["passageConnectivity": 2]
        let markdown = EvalSummaryDocument.markdown(
            run: run(), summaries: EvalMetrics.summarize([plain, styled]))
        #expect(markdown.contains("- claude-code:claude-fable-5-2 (direct): containment ×1\n"), "\(markdown)")
        #expect(
            markdown.contains("- claude-code:claude-fable-5-2 (direct, profile japandi): passageConnectivity ×2\n"),
            "\(markdown)")
    }

    @Test func summaryMarkdownHasOneRowPerModel() {
        let outcomes = [
            outcome("living-rect--a", model: "claude-code:claude-opus-5-5"),
            outcome("living-rect--b", model: "claude-code:claude-opus-5-5", passed: false),
            outcome("living-rect--a", model: "pcc"),
            outcome("living-rect--b", model: "pcc", error: "boom"),
        ]
        let markdown = EvalSummaryDocument.markdown(run: run(), summaries: EvalMetrics.summarize(outcomes))
        let rows = markdown.split(separator: "\n").filter { $0.hasPrefix("| ") && !$0.hasPrefix("| Model") }
        #expect(rows.count == 2)
        #expect(rows.contains { $0.hasPrefix("| claude-code:claude-opus-5-5 | direct | 2 | 1 of 2 (50%) |") })
        // pcc's transport failure is its own column, out of the rates.
        #expect(rows.contains { $0.hasPrefix("| pcc | direct | 2 | 1 of 1 (100%) |") })
        #expect(rows.contains { $0.hasSuffix("| 0 | 1 | 0 | 0 |") })
        #expect(markdown.contains("| Timeouts | Transport errors | Setup errors | Usage limit |"))
        #expect(markdown.hasPrefix("# Eval run 20260921-141320-test"))
        #expect(markdown.contains("The run did not record its prompt."))

        var recorded = run()
        recorded.prompts = [
            PromptRecord(
                templateDigest: String(repeating: "c", count: 64), caseDigests: [:], commit: "abcdef0123456789",
                recordedAt: started)
        ]
        let withPrompt = EvalSummaryDocument.markdown(run: recorded, summaries: EvalMetrics.summarize(outcomes))
        #expect(withPrompt.contains("Prompt template `cccccccccccc`, built from commit `abcdef0123456789`."))
    }
}
