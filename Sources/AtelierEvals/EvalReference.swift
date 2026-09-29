import AtelierCore
import AtelierDesigner
import Foundation

/// The hand-authored layout that passes an eval case, kept at `Evals/reference/<case>.layout.json`. It shows the case
/// can be passed: a model that cannot reach the case's minimum is judged against a layout that does.
///
/// A reference holds the brief's kept items where the brief puts them, and the designer's items and zones around them,
/// as the direct path's conversion would return them.
public enum EvalReference {
    /// The reference file for `caseID` in `directory`.
    public static func url(for caseID: String, in directory: URL) -> URL {
        directory.appending(path: "\(caseID).layout.json")
    }

    /// The reference layout for `evalCase`, decoded and validated in `room`.
    public static func load(for evalCase: EvalCase, from directory: URL, room: Room) throws -> Layout {
        let data = try Data(contentsOf: url(for: evalCase.id, in: directory))
        return try ContractCoding.decoder.decode(Layout.self, from: data).validated(in: room)
    }

    /// The outcome the harness would record for `layout` as a model's answer to `evalCase`.
    public static func outcome(of layout: Layout, for evalCase: EvalCase, in room: Room) -> CaseOutcome {
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let record = GenerationRecord(
            model: "reference", path: "direct", startedAt: Date(timeIntervalSince1970: 0), latencySeconds: 0)
        return CaseOutcome(
            evalCase: evalCase, generated: GeneratedLayout(layout: layout, report: report, record: record))
    }

    /// Why `layout` does not pass `evalCase`, or nothing when it does: a kept item missing or moved, a failing hard
    /// rule, a required zone or kind missing, a required kind in no zone, an expected rule that did not apply, or a
    /// soft score under the case's minimum (with the soft rules that lost
    /// score, for whoever is authoring the layout).
    public static func problems(with layout: Layout, for evalCase: EvalCase, in room: Room) -> [String] {
        var problems: [String] = []
        for kept in evalCase.brief.keptItems {
            guard let placed = layout.items.first(where: { $0.id == kept.id }) else {
                problems.append("kept item \(kept.id) is missing")
                continue
            }
            if placed.kind != kept.kind || placed.size != kept.size || placed.position != kept.position
                || placed.yawDegrees != kept.yawDegrees || placed.elevation != kept.elevation
                || placed.mount != kept.mount
            {
                problems.append("kept item \(kept.id) is not where the brief puts it")
            }
        }
        let outcome = outcome(of: layout, for: evalCase, in: room)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        for finding in report.findings where finding.severity == .hard && finding.status == .fail {
            problems.append("\(finding.ruleID) fails: \(finding.message)")
        }
        if !outcome.missingZones.isEmpty {
            problems.append("no zone with items for " + outcome.missingZones.joined(separator: ", "))
        }
        if !outcome.missingKinds.isEmpty {
            problems.append("no item of kind " + outcome.missingKinds.joined(separator: ", "))
        }
        if !outcome.unzonedKinds.isEmpty {
            problems.append("every item of kind " + outcome.unzonedKinds.joined(separator: ", ") + " is in no zone")
        }
        for focalPoint in outcome.missingFocalPoints {
            problems.append("no zone with items is \(focalPoint)")
        }
        if !outcome.missingRules.isEmpty {
            problems.append("not judged by expected rules " + outcome.missingRules.joined(separator: ", "))
        }
        if !outcome.meetsThreshold {
            let lost = report.summaries.compactMap { summary -> String? in
                guard let score = summary.score, score < 1 else { return nil }
                return "\(summary.ruleID) \(String(format: "%.2f", score))"
            }
            problems.append(
                String(
                    format: "soft score %.3f is under the minimum %.2f (%@)", report.softScore,
                    evalCase.minimumSoftScore, lost.joined(separator: ", ")))
        }
        if problems.isEmpty && !outcome.passed {
            problems.append("the case's checks do not pass")
        }
        return problems
    }
}
