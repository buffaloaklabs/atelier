import AtelierCore
import AtelierDesigner
import Foundation

/// An intent-path run's recorded answers, converted and solved again by this build, with no model call: the intent
/// path measured again after a change to the conversion or the solver, on the same answers.
public enum ResolvedRun {
    /// The path a re-solved outcome is recorded on.
    public static let path = "intent-resolved"

    /// Why a run cannot be re-solved.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Why a run cannot be re-solved yet, or `nil` when it can: a run made with the playbook or under profiles. The
    /// re-solve carries neither a case's profile into the brief, the solve and the outcome, nor the playbook into the
    /// run it writes, so it would solve every answer with no profile and let one case's profile outcomes, which share
    /// a key and a file stem, overwrite each other. A run whose profiles are only `none` is a run with no profile.
    public static func refusal(for info: RunInfo) -> String? {
        guard info.usesPlaybook || info.profileSet != [RunInfo.noProfile] else { return nil }
        return "an intent run made with the playbook or profiles cannot be re-solved yet."
    }

    /// Converts and solves every latest `intent` outcome of `source` again into `destination`, a new, empty run
    /// directory, and writes its `run.json`, `results.jsonl`, layouts, plans (when `planSVG` is given) and
    /// `report.html`. Returns the outcomes in the source's order, calling `progress` with each.
    ///
    /// Each outcome's recorded answer (`record.rawJSON`) is decoded and converted for its case as the source's
    /// `run.json` records it (`GeneratedIntent.recorded(_:room:brief:coverings:finishes:)`), solved with the case's
    /// kept items, `seed` and `options` (the defaults for a run compared with anything), one case at a time, scored and
    /// judged by the case's checks. The outcome keeps the call's record (model, start, latency, tokens, answer) with
    /// the path `intent-resolved` and this solve's `solverSeconds`, and the source's attempt. An outcome whose call
    /// produced no answer is copied with the new path. The new `run.json` copies the source's start, models, cases,
    /// prompts and settings (plan image, coverings, appearance, finishes), names the source in `derivedFrom`, and
    /// records the path `intent-resolved`. No model is called and no ledger is read or written; the source directory is
    /// not changed. A run made with the playbook or under profiles is refused (`refusal(for:)`) before anything is
    /// written.
    public static func make(
        from source: EvalRunStore, into destination: EvalRunStore, fixtures: FixtureCatalog, seed: UInt64 = 1,
        options: SolverOptions = SolverOptions(), planSVG: (any PlanSVGProviding)?, name: String? = nil,
        progress: (CaseOutcome) -> Void = { _ in }
    ) async throws -> [CaseOutcome] {
        let info = try source.runInfo()
        guard info.path == EvalPath.intent.rawValue else {
            throw Failure(
                description: "\(source.root.path) is on the \(info.path) path; only an intent run is re-solved.")
        }
        if let refusal = refusal(for: info) {
            throw Failure(description: "\(source.root.path): \(refusal)")
        }
        var written = RunInfo(
            name: name ?? destination.root.lastPathComponent, startedAt: info.startedAt, models: info.models,
            cases: info.cases, attachPlanImage: info.attachPlanImage, prompts: info.prompts,
            derivedFrom: source.root.lastPathComponent, path: path, includeCoverings: info.includeCoverings,
            includeAppearance: info.includeAppearance, includeFinishes: info.includeFinishes)
        try destination.writeRunInfo(written)
        let cases = Dictionary(info.cases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var rooms: [String: Room] = [:]
        var outcomes: [CaseOutcome] = []
        for recorded in source.outcomes() where recorded.path == EvalPath.intent.rawValue {
            guard let evalCase = cases[recorded.caseID] else {
                throw Failure(
                    description: "\(source.root.path) has an outcome for \(recorded.caseID), not in its run.json.")
            }
            let room: Room
            if let known = rooms[evalCase.room] {
                room = known
            } else {
                room = try fixtures.room(evalCase.room)
                rooms[evalCase.room] = room
            }
            var call = recorded.record
            call.path = path
            let intent = GeneratedIntent.recorded(
                call, room: room, brief: evalCase.brief, coverings: info.usesCoverings,
                finishes: info.usesFinishes)
            let generated = await intent.solved(room: room, options: options, seed: seed).generated
            let outcome = CaseOutcome(evalCase: evalCase, generated: generated, attempt: recorded.attempt)
            if let layout = generated.layout, let report = generated.report {
                try destination.write(
                    layout: layout, svg: planSVG?.svg(room: room, layout: layout, report: report), for: outcome)
            }
            try destination.append(outcome)
            outcomes.append(outcome)
            progress(outcome)
        }
        written.status = .completed
        try destination.writeRunInfo(written)
        try destination.writeReport()
        return outcomes
    }
}
