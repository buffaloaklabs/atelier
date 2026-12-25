import AtelierCore
import AtelierDesigner
import Foundation

/// The run's `report.html`, which the owner reads and rates layouts in (spec section 9).
///
/// One self-contained file that works from a `file://` URL: inline CSS and script, no network requests, light and
/// dark themes. Every string that came from a model (names, rationales, rule messages that quote item names, errors)
/// is HTML-escaped. Plans are embedded as `data:` images rather than inline SVG, so nothing inside a plan can run as
/// script whatever text it carries.
public enum HTMLReport {
    /// The report for `run`: the rating guide, the summary table, then one section per case with one card per outcome. `plans` holds
    /// each plan's SVG keyed by its outcome's `fileStem`; a card whose plan is missing says the plan is unavailable.
    public static func render(
        run: RunInfo,
        summaries: [ModelSummary],
        outcomes: [CaseOutcome],
        plans: [String: String]
    ) -> String {
        let byCase = Dictionary(grouping: outcomes, by: \.caseID)
        var caseIDs = run.cases.map(\.id).filter { byCase[$0] != nil }
        caseIDs += byCase.keys.filter { !caseIDs.contains($0) }.sorted()
        var html = """
            <!doctype html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>Eval run \(escape(run.name))</title>
            <style>\(style)</style>
            </head>
            <body data-run="\(escape(run.name))">
            <header class="bar">
            <div><h1>Eval run \(escape(run.name))</h1>
            <p class="muted">\(escape(runLine(run)))</p></div>
            <div class="actions"><span id="rated" class="muted"></span>
            <button id="export" type="button">Export ratings</button></div>
            </header>
            <main>
            \(ratingGuide(startingCases(run, caseIDs: caseIDs)))
            <section><h2>Models</h2>
            \(summaryTable(summaries))
            </section>

            """
        // A run recorded before `eval run` refused a repeated model may name one twice (decision 1670).
        let order = Dictionary(
            run.models.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var index = 0
        for caseID in caseIDs {
            let evalCase = run.cases.first { $0.id == caseID }
            html += caseHeader(caseID, evalCase)
            let profiles = Dictionary(
                (run.profiles ?? []).enumerated().map { ($0.element, $0.offset) },
                uniquingKeysWith: { first, _ in first })
            let rank = { (outcome: CaseOutcome) in profiles[outcome.profileID ?? RunInfo.noProfile] ?? Int.max }
            let cards = (byCase[caseID] ?? []).sorted {
                (order[$0.model] ?? Int.max, $0.model, $0.path, rank($0), $0.profileID ?? "")
                    < (order[$1.model] ?? Int.max, $1.model, $1.path, rank($1), $1.profileID ?? "")
            }
            for outcome in cards {
                html += card(
                    outcome, index: index, minimumSoftScore: evalCase?.minimumSoftScore, plan: plans[outcome.fileStem])
                index += 1
            }
            html += "</div>\n</section>\n"
        }
        html += "</main>\n<script>\(script)</script>\n</body>\n</html>\n"
        return html
    }

    // MARK: Parts

    /// The guide to rating layouts that opens the report, the owner's text. With `startingCases`, a list of links to
    /// them goes before "What to put in the notes".
    static func ratingGuide(_ startingCases: [String]) -> String {
        var start = ""
        if !startingCases.isEmpty {
            start =
                "<p>A good place to start, cases that cover each kind of room:</p>\n<ul>\n"
                + startingCases.map { "<li><a href=\"#\(escape($0))\">\(escape($0))</a></li>\n" }.joined() + "</ul>\n"
        }
        return ratingGuideBeforeNotes + start + ratingGuideFromNotes
    }

    /// The rating guide up to the "What to put in the notes" heading, verbatim.
    private static let ratingGuideBeforeNotes = """
        <section class="guide prose"><details open><summary><strong>How to rate these layouts</strong></summary>
        <p>Rate the room, not the model and not the drawing. The question for every layout is: <strong>would you set this room up this way?</strong></p>
        <h4>What the stars mean</h4>
        <ul>
        <li><strong>5</strong>: I would set the room up this way.</li>
        <li><strong>4</strong>: Good. I would change one small thing.</li>
        <li><strong>3</strong>: It works, but something is off.</li>
        <li><strong>2</strong>: I would not live with this. It has a real problem.</li>
        <li><strong>1</strong>: Unusable, or it makes no sense.</li>
        </ul>
        <h4>Which layouts to rate</h4>
        <ul>
        <li>Start with layouts marked PASS. The rules already know what is wrong with a FAIL.</li>
        <li>Rate every PASS within a case before moving to the next case, so you compare answers to the same brief.</li>
        <li>Rate a FAIL only when it looks fine to you. That means a rule is too strict, which is worth knowing.</li>
        <li>Twenty ratings across six or more cases is enough to be useful. You do not need to rate everything.</li>
        </ul>

        """

    /// The rating guide from the "What to put in the notes" heading on, verbatim.
    private static let ratingGuideFromNotes = """
        <h4>What to put in the notes</h4>
        <p>The notes matter more than the stars. Say what is wrong in a few words, and name the item by its label on the plan.</p>
        <ul>
        <li>A PASS that looks wrong: "sofa-1 is turned a few degrees for no reason", "armchair-2 has its back to the room", "too much furniture".</li>
        <li>Something missing: "nowhere to put a drink by armchair-1", "no light by the reading chair".</li>
        <li>A rule that is too strict or too loose: "this walkway is fine at this width", "the TV is too far from the sofa and nothing flagged it".</li>
        <li>What you like, when a layout does something the others do not.</li>
        </ul>
        <h4>What to ignore</h4>
        <ul>
        <li>Style, color and materials. The plans show none.</li>
        <li>Exact furniture sizes. They are generic sizes for each kind of piece.</li>
        <li>The model's name, as far as you can. Read its rationale after you have decided, not before.</li>
        <li>The soft score. It is what your ratings will be compared with.</li>
        </ul>
        <h4>Reading a plan</h4>
        <ul>
        <li>The triangle on an item marks its front. A sofa's triangle points where a person sitting on it looks.</li>
        <li>The rulers are in meters. Wall lengths are in feet and inches.</li>
        <li>Solid red marks what makes a layout invalid. Dashed amber marks a softer problem.</li>
        </ul>
        <h4>When you are done</h4>
        <p>Your ratings are kept in this browser as you go. Press <strong>Export ratings</strong> to download <code>ratings.json</code>, then import it with <code>atelier eval import-ratings</code>.</p>
        </details></section>
        """

    /// The cases the guide suggests starting with, in run order, from `caseIDs` (the cases the report has a section
    /// for): the first case of each room type, and for a room type that has a case with kept items, the first such case
    /// too when it is not that first case. None when the report has fewer than four cases.
    static func startingCases(_ run: RunInfo, caseIDs: [String]) -> [String] {
        guard caseIDs.count >= 4 else { return [] }
        let cases = caseIDs.compactMap { id in run.cases.first { $0.id == id } }
        var types: [RoomType] = []
        for evalCase in cases where !types.contains(evalCase.roomType) { types.append(evalCase.roomType) }
        var chosen = Set<String>()
        for type in types {
            let ofType = cases.filter { $0.roomType == type }
            chosen.insert(ofType[0].id)
            if let keeping = ofType.first(where: { !$0.brief.keptItems.isEmpty }), keeping.id != ofType[0].id {
                chosen.insert(keeping.id)
            }
        }
        return caseIDs.filter(chosen.contains)
    }

    private static func runLine(_ run: RunInfo) -> String {
        let status = run.status.map { " Status: \(words($0))." } ?? ""
        return "Started \(run.startedAt.formatted(.iso8601)). \(run.cases.count) cases, \(run.models.count) models; "
            + "plan image \(run.attachPlanImage ? "attached" : "not attached").\(status)"
    }

    private static func words(_ status: RunStatus) -> String {
        switch status {
        case .completed: "completed"
        case .stoppedAtBudget: "stopped at the budget cap"
        case .stoppedAtLimit: "stopped by a model's usage limit"
        case .completedWithErrors: "completed with errors"
        case .canceled: "canceled"
        }
    }

    private static func summaryTable(_ summaries: [ModelSummary]) -> String {
        // A run with profiles has a row per model, path and profile, and two more columns; one without has neither.
        let profiled = summaries.contains { $0.profileID != nil || $0.meanFitShare != nil }
        var rows = """
            <p class="muted">Rates count only the outcomes that are the model's doing: its layouts, its unusable answers \
            and its calls that ran to the time limit (Timeouts). Transport and setup errors, and cases a usage limit \
            stopped, are counted apart.</p>
            <div class="table-wrap"><table>
            <thead><tr><th>Model</th><th>Path</th>\(profiled ? "<th>Profile</th>" : "")<th>Cases</th><th>Passed</th>\
            <th>Generated</th><th>Hard-valid</th><th>Coverage</th><th>Mean soft score</th>\
            \(profiled ? "<th>Mean fit</th>" : "")<th>Median latency</th><th>Mean tokens in / out</th>\
            <th>Timeouts</th><th>Transport errors</th><th>Setup errors</th><th>Usage limit</th><th>Hard failures</th>\
            </tr></thead>
            <tbody>

            """
        for summary in summaries {
            let failures = summary.hardFailuresByRule.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                .map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
            var cells = [
                escape(summary.model), escape(summary.path), "\(summary.cases)",
                EvalMetrics.rateText(summary.passed, of: summary.scored),
                EvalMetrics.rateText(summary.generated, of: summary.scored),
                EvalMetrics.rateText(summary.hardValid, of: summary.scored),
                EvalMetrics.rateText(summary.covered, of: summary.scored),
                summary.meanSoftScore.map { String(format: "%.2f", $0) } ?? "—",
                summary.medianLatencySeconds.map { String(format: "%.1f s", $0) } ?? "—",
                "\(Int(summary.meanInputTokens.rounded())) / \(Int(summary.meanOutputTokens.rounded()))",
                "\(summary.timeouts)", "\(summary.transportErrors)", "\(summary.setupErrors)",
                "\(summary.stoppedByLimit)", failures.isEmpty ? "—" : escape(failures),
            ]
            if profiled {
                cells.insert(summary.meanFitShare.map(percent) ?? "—", at: 8)
                cells.insert(escape(summary.profileID ?? RunInfo.noProfile), at: 2)
            }
            rows += "<tr class=\"summary-row\">" + cells.map { "<td>\($0)</td>" }.joined() + "</tr>\n"
        }
        return rows + "</tbody></table></div>"
    }

    private static func caseHeader(_ caseID: String, _ evalCase: EvalCase?) -> String {
        var html =
            "<section class=\"case\" id=\"\(escape(caseID))\">\n<div class=\"prose\"><h2>\(escape(caseID))</h2>\n"
        if let evalCase {
            let brief = evalCase.brief
            html += "<p class=\"brief\">\(escape(brief.text))</p>\n<p class=\"muted\">Room \(escape(evalCase.room)). "
            html += "Zones: \(escape(brief.requiredZones.map(\.rawValue).joined(separator: ", "))). "
            html += "Kinds: \(escape(brief.requiredKinds.map(\.rawValue).joined(separator: ", "))). "
            if !brief.keptItems.isEmpty {
                html += "Keeps: \(escape(brief.keptItems.map(\.name).joined(separator: ", "))). "
            }
            html += "Minimum soft score \(String(format: "%.2f", evalCase.minimumSoftScore)).</p>\n"
        }
        return html + "</div>\n<div class=\"grid\">\n"
    }

    private static func card(_ outcome: CaseOutcome, index: Int, minimumSoftScore: Double?, plan: String?) -> String {
        let verdict = outcome.passed ? "pass" : "fail"
        let profileAttribute = outcome.profileID.map { " data-profile=\"\(escape($0))\"" } ?? ""
        var html = """
            <article class="card \(verdict)" data-case="\(escape(outcome.caseID))" \
            data-model="\(escape(outcome.model))" data-path="\(escape(outcome.path))"\(profileAttribute)>
            <header><h3>\(escape(outcome.model))\(outcome.path == "direct" ? "" : " (\(escape(outcome.path)))")\
            \(escape(profileLabel(outcome)))</h3>\
            <span class="badge \(verdict)">\(verdict.uppercased())</span></header>

            """
        if let plan {
            let data = Data(plan.utf8).base64EncodedString()
            html += "<img class=\"plan\" alt=\"Plan of \(escape(outcome.caseID)) by \(escape(outcome.model))\" "
            html += "src=\"data:image/svg+xml;base64,\(data)\">\n"
        } else {
            html += "<div class=\"plan placeholder\">Plan unavailable: no plan was drawn for this layout.</div>\n"
        }
        if let fit = outcome.fit { html += fitTable(fit) }
        if let report = outcome.report { html += deferrals(report) }
        let reasons = reasons(for: outcome, minimumSoftScore: minimumSoftScore)
        if !reasons.isEmpty {
            html += "<ul class=\"reasons\">" + reasons.map { "<li>\(escape($0))</li>" }.joined() + "</ul>\n"
        }
        if outcome.record.failure?.kind == .answer {
            html += "<details class=\"raw\"><summary>The model's answer</summary><pre>"
            html += escape(outcome.record.rawJSON.isEmpty ? "(empty)" : outcome.record.rawJSON) + "</pre></details>\n"
        }
        html += facts(outcome)
        if let repair = outcome.repair { html += "<p class=\"repair\">\(escape(repairSentence(repair)))</p>\n" }
        if !outcome.record.issues.isEmpty {
            html += "<details class=\"issues\"><summary>Conversion issues</summary><ul>"
            html += outcome.record.issues.map { "<li>\(escape("\($0.path): \($0.problem)"))</li>" }.joined()
            html += "</ul></details>\n"
        }
        if let report = outcome.report {
            let hard = report.findings.filter { $0.severity == .hard && $0.status == .fail }
            if !hard.isEmpty {
                html += "<h4>Hard failures</h4><ul>"
                html += hard.map { "<li><b>\(escape($0.ruleID.rawValue))</b>: \(escape($0.message))</li>" }.joined()
                html += "</ul>\n"
            }
            let costly = costliestSoftRules(report)
            if !costly.isEmpty {
                html += "<h4>Soft rules that cost the most</h4><ul>"
                for (summary, finding) in costly {
                    let score = String(format: "%.2f", summary.score ?? 0)
                    let weight = String(format: "%g", summary.severity.weight ?? 0)
                    html += "<li><b>\(escape(summary.name))</b> \(score) (weight \(weight))"
                    if let finding { html += ": \(escape(finding.message))" }
                    html += "</li>"
                }
                html += "</ul>\n"
            }
        }
        if let rationale = outcome.rationale {
            let title = outcome.critique == nil ? "Rationale" : "The critic's choice"
            html += "<h4>\(title)</h4><p>\(escape(rationale))</p>\n"
        }
        if let rounds = outcome.critique { html += critique(rounds) }
        if outcome.generated {
            html +=
                "<p class=\"muted\"><a href=\"layouts/\(escape(outcome.fileStem)).layout.json\">Layout JSON</a></p>\n"
        }
        html += "<fieldset class=\"rating\"><legend>Rating</legend>"
        for stars in 1...5 {
            html +=
                "<label><input type=\"radio\" name=\"rating-\(index)\" value=\"\(stars)\"><span>\(stars)</span></label>"
        }
        html += "</fieldset>\n<label class=\"notes\">Notes<textarea rows=\"3\"></textarea></label>\n</article>\n"
        return html
    }

    /// Why the outcome failed, one check per line; empty when it passed.
    private static func reasons(for outcome: CaseOutcome, minimumSoftScore: Double?) -> [String] {
        guard !outcome.passed else { return [] }
        guard outcome.generated else {
            if let reason = outcome.notCritiqued { return [reason] }
            guard let failure = outcome.record.failure else { return ["No layout."] }
            switch failure.kind {
            case .transport: return ["The call failed (attempt \(outcome.attempt)): \(failure.message)"]
            case .timeout: return ["The call ran to the time limit: \(failure.message)"]
            case .limit: return ["Stopped by the model's usage limit: \(failure.message)"]
            case .answer: return ["The answer was unusable: \(failure.message)"]
            case .setup: return ["The call could not be made as set up: \(failure.message)"]
            }
        }
        var reasons: [String] = []
        if !outcome.hardValid {
            let failures = outcome.hardFailuresByRule.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }
            reasons.append("Hard rules failed: \(failures.joined(separator: ", "))")
        }
        if !outcome.missingZones.isEmpty {
            reasons.append("Missing zones: \(outcome.missingZones.joined(separator: ", "))")
        }
        if !outcome.missingKinds.isEmpty {
            reasons.append("Missing kinds: \(outcome.missingKinds.joined(separator: ", "))")
        }
        if !outcome.missingFocalPoints.isEmpty {
            reasons.append("Missing focal points: \(outcome.missingFocalPoints.joined(separator: "; "))")
        }
        if !outcome.missingRules.isEmpty {
            reasons.append("Expected rules that did not apply: \(outcome.missingRules.joined(separator: ", "))")
        }
        if !outcome.meetsThreshold, let score = outcome.softScore {
            let minimum = minimumSoftScore.map { String(format: " below the minimum %.2f", $0) } ?? " below the minimum"
            reasons.append("Soft score \(String(format: "%.2f", score))\(minimum)")
        }
        return reasons
    }

    private static func facts(_ outcome: CaseOutcome) -> String {
        var facts: [String] = []
        if let score = outcome.softScore { facts.append("Soft score \(String(format: "%.2f", score))") }
        let record = outcome.record
        facts.append(String(format: "%.1f s", record.latencySeconds))
        if record.inputTokens > 0 || record.outputTokens > 0 {
            facts.append("\(record.inputTokens) in / \(record.outputTokens) out tokens")
        }
        if outcome.droppedItems > 0 { facts.append(count(outcome.droppedItems, "item") + " dropped") }
        if !outcome.unzonedKinds.isEmpty { facts.append("In no zone: " + outcome.unzonedKinds.joined(separator: ", ")) }
        if !record.issues.isEmpty { facts.append(count(record.issues.count, "conversion issue")) }
        return "<p class=\"facts muted\">\(escape(facts.joined(separator: " · ")))</p>\n"
    }

    /// The profile a card names after its model and path: ` · <profile>`, or ` · no profile`, for an outcome of a run
    /// made with profiles; ` · chose <profile>` for a critiqued one; empty otherwise.
    static func profileLabel(_ outcome: CaseOutcome) -> String {
        if outcome.critique != nil {
            guard outcome.generated else { return "" }
            return " · chose \(outcome.report?.profileID ?? RunInfo.noProfile)"
        }
        if let profileID = outcome.profileID { return " · \(profileID)" }
        return outcome.fit != nil ? " · no profile" : ""
    }

    /// The layout's fit to its profile: a heading with how many targets it meets, then one row per reading with a
    /// value or a target (measure, value, target, inside).
    static func fitTable(_ fit: ProfileFit) -> String {
        let title =
            fit.profileID.map { "Fit to \(escape($0)): \(fit.inside) of \(fit.targeted) targets met" }
            ?? "Tendency readings (no profile)"
        var html = "<h4>\(title)</h4>\n<div class=\"table-wrap\"><table class=\"fit\">"
        html += "<thead><tr><th>Measure</th><th>Value</th><th>Target</th><th>Inside</th></tr></thead><tbody>"
        for reading in fit.readings where reading.value != nil || reading.target != nil {
            let value = reading.value.map { String(format: "%.2f", $0) } ?? "—"
            let inside = reading.inside.map { $0 ? "yes" : "no" } ?? "—"
            html += "<tr><td>\(reading.measure.rawValue)</td><td>\(value)</td>"
            html += "<td>\(reading.target.map(targetText) ?? "—")</td><td>\(inside)</td></tr>"
        }
        return html + "</tbody></table></div>\n"
    }

    /// A target's bounds in words: `at least 0.65`, `at most 1.00`, `0.45 to 0.70`.
    private static func targetText(_ target: Tendency) -> String {
        let format = { (value: Double) in String(format: "%.2f", value) }
        switch (target.minimum, target.maximum) {
        case (let minimum?, let maximum?):
            return minimum == maximum ? format(minimum) : "\(format(minimum)) to \(format(maximum))"
        case (let minimum?, nil): return "at least \(format(minimum))"
        case (nil, let maximum?): return "at most \(format(maximum))"
        case (nil, nil): return "—"
        }
    }

    /// The findings the profile deferred, each with what it would have scored, and the soft score without them;
    /// nothing for a report with no deferral.
    static func deferrals(_ report: RuleReport) -> String {
        guard let deferrals = report.deferrals, !deferrals.isEmpty else { return "" }
        var html = "<h4>Deferred to the profile</h4><ul class=\"deferrals\">"
        for deferral in deferrals {
            let items = deferral.itemIDs.isEmpty ? "" : " (\(deferral.itemIDs.joined(separator: ", ")))"
            let score = deferral.score.map { String(format: "would have scored %.2f", $0) } ?? "would have scored —"
            let share = deferral.share.map { ", \(percent($0)) of it deferred" } ?? ""
            html += "<li><b>\(escape(deferral.ruleID.rawValue))</b>\(escape(items)): \(score)\(share), left to "
            html += "\(escape(deferral.dimension.rawValue))</li>"
        }
        html += "</ul>\n"
        if let plain = report.softScoreWithoutDeferrals {
            html += "<p class=\"muted\">Soft score without deferrals \(String(format: "%.2f", plain)).</p>\n"
        }
        return html
    }

    /// A critiqued outcome's rounds: each review with what it proposed, what became of it, its rationale, and each
    /// refusal with its reason.
    static func critique(_ rounds: [CritiqueRound]) -> String {
        var html = "<details class=\"critique\" open><summary>Critique: \(count(rounds.count, "round"))</summary>"
        for round in rounds {
            html += "<h4>Round \(round.number)</h4><ul>"
            for review in round.reviews {
                if let failure = review.failure {
                    html += "<li>\(escape("\(review.candidateID): no review (\(failure.kind.rawValue)): "))"
                    html += "\(escape(failure.message))</li>"
                    continue
                }
                var line =
                    "\(review.candidateID): \(review.keep ? "keep" : "revise"), \(review.proposed) proposed, "
                    + "\(review.applied.count) applied, \(review.refused.count) refused"
                if let after = review.softScoreAfter {
                    line += String(format: "; plain %.2f → %.2f", review.softScoreBefore, after)
                    line += review.revisionKept ? ", kept" : ", not kept"
                }
                html += "<li>\(escape(line))<br>\(escape(review.rationale))"
                var notes = review.refused.map { "refused \($0.reason.rawValue): \($0.message)" }
                notes += review.issues.map { "issue \($0.description)" }
                if let rejection = review.repairRejection { notes.append("repair rejected it: \(rejection)") }
                if let sentence = review.worsenedIgnoreSentence { notes.append(sentence) }
                if !notes.isEmpty {
                    html += "<ul>" + notes.map { "<li>\(escape($0))</li>" }.joined() + "</ul>"
                }
                html += "</li>"
            }
            html += "</ul>"
        }
        return html + "</details>\n"
    }

    /// What repair did to a recorded layout, in a sentence with lengths in feet and inches, and each soft finding it
    /// lowered.
    static func repairSentence(_ repair: RepairSummary) -> String {
        let seconds = String(format: "%.2f s", repair.seconds)
        if let rejection = repair.rejection {
            return "Repair rejected the layout (\(seconds)): \(rejection)"
        }
        guard repair.itemsMoved > 0 || repair.itemsSnapped > 0 else {
            return "Repair left the layout as it was (\(seconds))."
        }
        let after = repair.softScoreAfter.map { String(format: "%.2f", $0) } ?? "—"
        return "Repair moved \(count(repair.itemsMoved, "item")) (\(Length.feetAndInches(repair.totalDisplacement)) in "
            + "all) and turned \(count(repair.itemsSnapped, "item")) (at most "
            + "\(String(format: "%.1f", repair.largestRotation))°); soft score "
            + "\(String(format: "%.2f", repair.softScoreBefore)) → \(after); \(seconds)."
            + (repair.softLosses.isEmpty ? "" : " Lowered: " + repair.softLosses.joined(separator: "; ") + ".")
    }

    /// Up to five soft rules, most costly first, where a rule's cost is its weight times (1 − its score), each with
    /// its lowest-scoring finding that is applicable and neither deferred nor ignored (a deferred finding is listed
    /// with the deferrals, never as a rule's worst). Rules that cost nothing are left out; ties keep catalog order.
    static func costliestSoftRules(_ report: RuleReport) -> [(RuleSummary, RuleFinding?)] {
        let costs = report.summaries.enumerated().compactMap { index, summary -> (Int, Double, RuleSummary)? in
            guard let weight = summary.severity.weight, let score = summary.score else { return nil }
            let cost = weight * (1 - score)
            return cost > 1e-9 ? (index, cost, summary) : nil
        }
        return costs.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(5).map { _, _, summary in
            let worst = report.findings.filter {
                $0.ruleID == summary.ruleID && $0.status != .notApplicable && $0.status != .deferred
                    && $0.status != .ignored
            }
            .min { ($0.score ?? 1) < ($1.score ?? 1) }
            return (summary, worst)
        }
    }

    // MARK: Text

    /// `text` safe inside HTML text and double- or single-quoted attributes.
    static func escape(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            default: escaped.append(character)
            }
        }
        return escaped
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    /// `1 item`, `2 items`.
    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }

    // MARK: Style and script

    private static let style = """
        :root { color-scheme: light dark; --bg: #f7f6f3; --surface: #ffffff; --text: #1f1d1a; --muted: #6b665f;
          --border: #e3dfd8; --pass: #1d6b3a; --pass-bg: #dcf2e3; --fail: #a4262c; --fail-bg: #fbe3e3;
          --accent: #3b5bdb; --plan-bg: #ffffff; }
        @media (prefers-color-scheme: dark) { :root { --bg: #171614; --surface: #222120; --text: #eeebe6;
          --muted: #a39e96; --border: #3a3733; --pass: #7ad39a; --pass-bg: #1b3a26; --fail: #f19a9e;
          --fail-bg: #45191c; --accent: #9db0ff; --plan-bg: #f4f2ee; } }
        * { box-sizing: border-box; }
        body { margin: 0; background: var(--bg); color: var(--text); line-height: 1.5;
          font: 15px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; }
        main { max-width: 1440px; margin: 0 auto; padding: 0 16px 48px; }
        .prose { max-width: 72ch; }
        .muted { color: var(--muted); }
        h1 { font-size: 1.25rem; margin: 0; } h2 { font-size: 1.15rem; margin: 2rem 0 0.25rem; }
        h3 { font-size: 1rem; margin: 0; overflow-wrap: anywhere; } h4 { font-size: 0.9rem; margin: 0.75rem 0 0.25rem; }
        .bar { position: sticky; top: 0; z-index: 1; display: flex; flex-wrap: wrap; gap: 8px 16px;
          justify-content: space-between; align-items: center; padding: 12px 16px; background: var(--surface);
          border-bottom: 1px solid var(--border); }
        .bar p { margin: 0; font-size: 0.85rem; }
        .actions { display: flex; gap: 12px; align-items: center; }
        button { font: inherit; padding: 6px 14px; border-radius: 8px; border: 1px solid var(--accent);
          background: var(--accent); color: var(--surface); cursor: pointer; }
        .table-wrap { overflow-x: auto; max-width: 100%; }
        table { border-collapse: collapse; font-size: 0.85rem; min-width: 100%; }
        th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid var(--border); white-space: nowrap; }
        .brief { font-size: 1rem; margin: 0.25rem 0; }
        .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 380px), 1fr)); gap: 16px;
          margin-top: 12px; }
        .card { background: var(--surface); border: 1px solid var(--border); border-radius: 12px; padding: 14px;
          min-width: 0; font-size: 0.9rem; }
        .card.fail { border-left: 4px solid var(--fail); } .card.pass { border-left: 4px solid var(--pass); }
        .card header { display: flex; justify-content: space-between; gap: 8px; align-items: baseline; }
        .card ul { margin: 0.25rem 0; padding-left: 1.2rem; } .card p { margin: 0.25rem 0; }
        .badge { font-size: 0.75rem; font-weight: 600; padding: 2px 8px; border-radius: 999px; }
        .badge.pass { color: var(--pass); background: var(--pass-bg); }
        .badge.fail { color: var(--fail); background: var(--fail-bg); }
        .card, .card * { overflow-wrap: anywhere; }
        img.plan { color-scheme: light; background: #ffffff; }
        .plan { display: block; width: 100%; height: auto; margin: 10px 0; border-radius: 8px;
          background: var(--plan-bg); border: 1px solid var(--border); }
        .placeholder { padding: 48px 12px; text-align: center; color: var(--muted); background: var(--bg); }
        .reasons { color: var(--fail); }
        details { margin: 0.25rem 0; } summary { cursor: pointer; color: var(--muted); }
        pre { white-space: pre-wrap; font-size: 0.8rem; background: var(--bg); padding: 8px; border-radius: 6px;
          max-height: 16rem; overflow: auto; }
        .rating { border: 0; padding: 0; margin: 12px 0 4px; display: flex; gap: 6px; align-items: center; }
        .rating legend { float: left; margin-right: 6px; color: var(--muted); }
        .rating input { position: absolute; opacity: 0; }
        .rating span { display: inline-block; min-width: 32px; padding: 4px 0; text-align: center; border-radius: 6px;
          border: 1px solid var(--border); cursor: pointer; }
        .rating input:checked + span { background: var(--accent); color: var(--surface); border-color: var(--accent); }
        .rating input:focus-visible + span { outline: 2px solid var(--accent); outline-offset: 2px; }
        .notes { display: block; color: var(--muted); }
        textarea { display: block; width: 100%; margin-top: 4px; font: inherit; color: var(--text);
          background: var(--bg); border: 1px solid var(--border); border-radius: 8px; padding: 6px; }
        a { color: var(--accent); }
        .guide { margin-top: 16px; padding: 12px 16px; background: var(--surface); border: 1px solid var(--border); border-radius: 12px; }
        .guide summary { color: var(--text); } .guide ul { margin: 0.25rem 0; padding-left: 1.2rem; }
        """

    private static let script = """
        (function () {
          var key = "atelier-ratings:" + document.body.dataset.run;
          var guide = document.querySelector("section.guide details");
          var guideKey = "atelier-guide:" + document.body.dataset.run;
          if (guide) {
            try { if (localStorage.getItem(guideKey) === "closed") { guide.open = false; } } catch (error) { }
            guide.addEventListener("toggle", function () {
              try { localStorage.setItem(guideKey, guide.open ? "open" : "closed"); } catch (error) { }
            });
          }
          var saved = {};
          try { saved = JSON.parse(localStorage.getItem(key) || "{}") || {}; } catch (error) { saved = {}; }
          var cards = Array.prototype.slice.call(document.querySelectorAll("article.card"));
          function id(card) {
            var parts = [card.dataset.case, card.dataset.model, card.dataset.path];
            if (card.dataset.profile) { parts.push(card.dataset.profile); }
            return parts.join("|");
          }
          function persist() {
            try { localStorage.setItem(key, JSON.stringify(saved)); } catch (error) { }
            var rated = cards.filter(function (card) { var entry = saved[id(card)]; return entry && entry.stars > 0; });
            document.getElementById("rated").textContent = rated.length + " of " + cards.length + " rated";
          }
          function record(card, change) {
            var entry = Object.assign({ stars: 0, notes: "" }, saved[id(card)], change);
            entry.ratedAt = new Date().toISOString();
            saved[id(card)] = entry;
            persist();
          }
          cards.forEach(function (card) {
            var entry = saved[id(card)];
            var notes = card.querySelector("textarea");
            if (entry) {
              var radio = card.querySelector('input[type="radio"][value="' + entry.stars + '"]');
              if (radio) { radio.checked = true; }
              notes.value = entry.notes || "";
            }
            card.addEventListener("change", function (event) {
              if (event.target.type === "radio") { record(card, { stars: Number(event.target.value) }); }
            });
            notes.addEventListener("input", function () { record(card, { notes: notes.value }); });
          });
          document.getElementById("export").addEventListener("click", function () {
            var ratings = [];
            cards.forEach(function (card) {
              var entry = saved[id(card)];
              if (!entry || (!entry.stars && !entry.notes)) { return; }
              var rating = { caseID: card.dataset.case, model: card.dataset.model, path: card.dataset.path,
                stars: entry.stars || 0, notes: entry.notes || "", ratedAt: entry.ratedAt };
              if (card.dataset.profile) { rating.profileID = card.dataset.profile; }
              ratings.push(rating);
            });
            var blob = new Blob([JSON.stringify(ratings, null, 2)], { type: "application/json" });
            var link = document.createElement("a");
            link.href = URL.createObjectURL(blob);
            link.download = "ratings.json";
            document.body.appendChild(link);
            link.click();
            link.remove();
            setTimeout(function () { URL.revokeObjectURL(link.href); }, 1000);
          });
          persist();
        })();
        """
}
