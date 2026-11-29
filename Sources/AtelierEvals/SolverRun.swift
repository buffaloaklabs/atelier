import AtelierCore
import AtelierDesigner
import Foundation

/// The solver on the hand-written intents, with no model: the control of the comparison between paths. It separates
/// what the solver gets wrong from what a model's intent gets wrong.
public enum SolverRun {
    /// The path a hand-intent outcome is recorded on.
    public static let path = "solver-hand-intent"
    /// The model name a hand-intent outcome is recorded under: no model made it.
    public static let model = "none"

    /// Solves each case's hand-written intent (`FixtureCatalog.intent(_:)`, named as the case) with the case's kept
    /// items, in the case's room, and records the best layout in `store`, a new, empty run directory: its `run.json`
    /// (path `solver-hand-intent`, model `none`, no prompt), `results.jsonl`, layouts, plans (when `planSVG` is given)
    /// and `report.html`. Returns the outcomes in the order of `cases`, calling `progress` with each.
    ///
    /// Each case is solved with `seed` and `options` (the defaults for a run that is compared with anything), one after
    /// another, so each solve has the whole machine. The best layout is scored with `RuleCatalog.standard` and judged
    /// by the case's checks; its record carries the solve's time as both `latencySeconds` and `solverSeconds`, no
    /// tokens, and what the solver reported as issues (each unplaced item at `/items/<item ID>`, each note at
    /// `/solver`). A case the solver returns no layout for is recorded as not generated, an `answer` failure whose
    /// message gives the solver's reasons. No model is called and no ledger is read or written.
    ///
    /// Under `profile`, each case is solved within it (`SolverInput.profile`) and the best layout scored with it, so
    /// the report carries its deferrals and the score without them; the layout's provenance names it. Until outcomes
    /// carry a profile of their own, a run holds one profile's solves, and the caller names it after the profile.
    ///
    /// Throws, before anything is recorded for the case, when its room or intent cannot be loaded; outcomes already
    /// stored stay.
    public static func make(
        cases: [EvalCase], fixtures: FixtureCatalog, into store: EvalRunStore, seed: UInt64,
        planSVG: (any PlanSVGProviding)?, options: SolverOptions = SolverOptions(), name: String? = nil,
        profile: DesignProfile? = nil, progress: (CaseOutcome) -> Void = { _ in }
    ) async throws -> [CaseOutcome] {
        var info = RunInfo(
            name: name ?? store.root.lastPathComponent, startedAt: Date(), models: [model], cases: cases,
            attachPlanImage: false, path: path)
        try store.writeRunInfo(info)
        var prepared: [String: PreparedRoom] = [:]
        var outcomes: [CaseOutcome] = []
        for evalCase in cases {
            let room: PreparedRoom
            if let known = prepared[evalCase.room] {
                room = known
            } else {
                room = try PreparedRoom(fixtures.room(evalCase.room))
                prepared[evalCase.room] = room
            }
            let intent = try fixtures.intent(evalCase.id)
            let startedAt = Date()
            let input = SolverInput(
                room: room, intent: intent, keptItems: evalCase.brief.keptItems, seed: seed, createdAt: startedAt,
                options: options, profile: profile)
            let clock = ContinuousClock()
            let start = clock.now
            let output = await LayoutSolver.solve(input)
            let elapsed = clock.now - start
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18

            var record = GenerationRecord(
                model: model, path: path, startedAt: startedAt, latencySeconds: seconds, solverSeconds: seconds)
            record.issues += output.unplaced.map { ValidationIssue(path: "/items/\($0.itemID)", problem: $0.reason) }
            record.issues += output.notes.map { ValidationIssue(path: "/solver", problem: $0) }
            let generated: GeneratedLayout
            if let best = output.layouts.first {
                let report = RuleCatalog.standard.evaluate(prepared: room, layout: best.layout, profile: profile)
                generated = GeneratedLayout(
                    layout: best.layout, report: report, record: record, solverDroppedItemIDs: best.droppedItemIDs)
            } else {
                record.failure = GenerationRecord.Failure(
                    kind: .answer,
                    message: "The solver placed no layout: \(GeneratedIntent.reasons(output, intent: intent))")
                generated = GeneratedLayout(layout: nil, report: nil, record: record)
            }
            let outcome = CaseOutcome(evalCase: evalCase, generated: generated)
            if let layout = generated.layout, let report = generated.report {
                let svg = planSVG?.svg(room: room.room, layout: layout, report: report)
                try store.write(layout: layout, svg: svg, for: outcome)
            }
            try store.append(outcome)
            outcomes.append(outcome)
            progress(outcome)
        }
        info.status = .completed
        try store.writeRunInfo(info)
        try store.writeReport()
        return outcomes
    }
}
