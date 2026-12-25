import AtelierCore
import AtelierDesigner
import Foundation

/// A run made from another run's layouts by the critique loop (`CritiqueLoop`): for each case and model of the source,
/// the critic reviews the latest valid layout of each design profile, revises them through the validator and chooses
/// one, which is recorded on the `critiqued` path (spec section 8; Record of decisions, point 7).
public enum CritiquedRun {
    /// The path a critiqued outcome is recorded on.
    public static let path = "critiqued"

    /// The start of the reason (`CaseOutcome.notCritiqued`) of a case that was not critiqued because it had fewer
    /// than two valid candidates. Such an outcome has no failure, counts in no rate, and does not make the run end
    /// with errors.
    public static let notCritiquedPrefix = "Not critiqued:"

    /// Why a run cannot be critiqued.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Critiques the candidates of every case and model of `source` into `destination`, a new, empty run directory,
    /// and writes its `run.json` (with the pass's status), `results.jsonl`, layouts, plans (when `planSVG` is given),
    /// prompts and `report.html`. Returns the outcomes as stored, in the order of the source's cases and then its
    /// models, calling `progress` with each as it is made.
    ///
    /// The candidates of a case and model are the source's latest outcome of each profile (`CaseOutcome.profileID`,
    /// `nil` read as none) that is hard valid, each layout validated in the case's room and judged under its profile,
    /// which `playbook` must hold, and named by its profile's ID (`none` for none), in the order of the source's
    /// profiles. They come from the source's
    /// `direct-repaired` outcomes when it has any (a run `atelier eval repair` made), else from those on the source's
    /// path. `cases` limits the cases to those IDs; `nil` takes every one. A case and model with fewer than two
    /// candidates is not critiqued: it is recorded with no layout, no failure and no call, and its reason in
    /// `CaseOutcome.notCritiqued`, starting with `notCritiquedPrefix`.
    ///
    /// Otherwise the loop runs with `rounds` rounds at most (`CritiqueLoop.run`), each call reserved in `ledger`
    /// (`CallAccounting.counted(in:)`), the case's brief and the playbook. Its outcome is recorded on the `critiqued`
    /// path under the source's model name: its layout is the chosen candidate as the loop left it, scored and fitted
    /// under that candidate's profile; its record is the choice call's, with the latency and tokens of every call the
    /// loop made summed and the critic as its model; its rationale is the choice's; and `critique` keeps every round.
    /// When the choice fails or names no candidate, the outcome has no layout and the choice's failure. The outcome's
    /// `profileID` is `nil`, so its key is the case's and model's alone; the chosen profile is in its report and fit.
    ///
    /// The status, written in `run.json`, is that of `EvalRunner.run`: `canceled` when the task was canceled (the
    /// case in progress and the rest get no outcome); `stoppedAtBudget` when the ledger refused a call (likewise);
    /// `stoppedAtLimit` when the critic's usage limit was reached (that case is recorded with the limit's failure,
    /// and every later one as not run); `completedWithErrors` when a case ended in a `transport` or `setup` failure
    /// (the critic not logged in, a refused flag, a prompt too long), as `eval run` counts them; else
    /// `completed`. The prompt template (`CritiquePrompt.templateText`) and each case's text (`CritiquePrompt.caseText`)
    /// are recorded in `run.json` and stored under `prompts/`. With an `addPlacer` the critic may also add an item
    /// (decision 1217), and `run.json` says so in `criticAdds`. When the source was made with `--appearance` or
    /// `--finishes`, each prompt carries the room's `AppearanceNotes`, as the app's critique does (decision 1801). The
    /// source directory is not changed. Throws when the
    /// source cannot be read, a candidate's profile is not in `playbook`, or the critic cannot be made.
    public static func make(
        from source: EvalRunStore, into destination: EvalRunStore, fixtures: FixtureCatalog, playbook: Playbook,
        critic: ModelDescriptor, ledger: BudgetLedger, cases: [String]? = nil,
        rounds: Int = CritiqueLoop.roundLimit, addPlacer: (any CriticAddPlacing)? = nil,
        planSVG: (any PlanSVGProviding)?,
        planImages: (any PlanImageProviding)?, commit: String? = nil, name: String? = nil,
        progress: (CaseOutcome) -> Void = { _ in }
    ) async throws -> [CaseOutcome] {
        let info = try source.runInfo()
        let recorded = source.outcomes()
        let candidatePath = recorded.contains { $0.path == RepairedRun.path } ? RepairedRun.path : info.path
        let wanted = cases.map(Set.init)
        let selectedCases = info.cases.filter { wanted?.contains($0.id) ?? true }
        let byID = Dictionary(selectedCases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var rooms: [String: PreparedRoom] = [:]
        func room(_ id: String) throws -> PreparedRoom {
            if let known = rooms[id] { return known }
            let prepared = try PreparedRoom(fixtures.room(id))
            rooms[id] = prepared
            return prepared
        }

        /// What the critic is told `room` looks like, as `layout` would have it, when the source's designer was told
        /// too; `nil` otherwise. A run holds no images and no pieces, so an image is described without a color.
        func notes(_ room: Room, _ layout: Layout?) -> AppearanceNotes? {
            info.usesAppearance ? AppearanceNotes.make(room: room, layout: layout) : nil
        }

        // The prompt's record, as `EvalRunner` keeps one.
        var texts: [String: String] = [:]
        for evalCase in selectedCases {
            let room = try room(evalCase.room).room
            texts[evalCase.id] = CritiquePrompt.caseText(
                room: room, brief: evalCase.brief, playbook: playbook, allowAdds: addPlacer != nil,
                appearance: notes(room, nil))
        }
        let template = CritiquePrompt.templateText(allowAdds: addPlacer != nil)
        let prompt = PromptRecord(
            templateDigest: PromptRecord.digest(template),
            caseDigests: texts.mapValues(PromptRecord.digest), commit: commit, recordedAt: Date())
        try destination.writePrompts(prompt, template: template, texts: texts)
        var written = RunInfo(
            name: name ?? destination.root.lastPathComponent, startedAt: Date(), models: info.models,
            cases: selectedCases, attachPlanImage: planImages != nil, prompts: [prompt],
            derivedFrom: source.root.lastPathComponent, path: path, playbook: true, profiles: info.profiles,
            includeCoverings: info.includeCoverings, criticAdds: addPlacer == nil ? nil : true,
            includeAppearance: info.includeAppearance, includeFinishes: info.includeFinishes)
        try destination.writeRunInfo(written)

        // Each case and model, in the order of the source's cases and then its models, whatever order its calls
        // finished in.
        var groups: [(caseID: String, model: String, outcomes: [CaseOutcome])] = []
        for outcome in recorded where outcome.path == candidatePath && byID[outcome.caseID] != nil {
            if let index = groups.firstIndex(where: { $0.caseID == outcome.caseID && $0.model == outcome.model }) {
                groups[index].outcomes.append(outcome)
            } else {
                groups.append((outcome.caseID, outcome.model, [outcome]))
            }
        }
        let caseOrder = Dictionary(
            selectedCases.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let modelOrder = Dictionary(
            info.models.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        groups.sort {
            (caseOrder[$0.caseID] ?? Int.max, modelOrder[$0.model] ?? Int.max, $0.model)
                < (caseOrder[$1.caseID] ?? Int.max, modelOrder[$1.model] ?? Int.max, $1.model)
        }

        var loop = try CritiqueLoop(
            descriptor: critic, attachPlanImages: planImages != nil, planImages: planImages, maximumRounds: rounds,
            accounting: .counted(in: ledger))
        loop.addPlacer = addPlacer
        var outcomes: [CaseOutcome] = []
        var status = RunStatus.completed
        var limitMessage: String?
        func keep(_ outcome: CaseOutcome, layout: Layout? = nil, room: PreparedRoom? = nil) throws {
            if let layout, let report = outcome.report, let room {
                try destination.write(
                    layout: layout, svg: planSVG?.svg(room: room.room, layout: layout, report: report), for: outcome)
            }
            try destination.append(outcome)
            outcomes.append(outcome)
            progress(outcome)
        }

        for group in groups {
            guard let evalCase = byID[group.caseID] else { continue }
            if Task.isCancelled {
                status = .canceled
                break
            }
            let prepared = try room(evalCase.room)
            if let limitMessage {
                try keep(
                    failed(
                        evalCase, model: group.model, critic: critic.name, kind: .limit, beforeModelCall: true,
                        message: "This case was not critiqued: the critic reached its usage limit earlier in this "
                            + "run (\(limitMessage))."))
                continue
            }
            var candidates = try self.candidates(
                group.outcomes, from: source, room: prepared, playbook: playbook, order: info.profileSet)
            guard candidates.count >= 2 else {
                let named = candidates.map(\.id).joined(separator: ", ")
                let count = candidates.count == 1 ? "1 valid candidate (\(named))" : "no valid candidate"
                var outcome = CaseOutcome(
                    evalCase: evalCase,
                    generated: GeneratedLayout(
                        layout: nil, report: nil,
                        record: GenerationRecord(
                            model: critic.name, path: path, startedAt: Date(), latencySeconds: 0)))
                outcome.model = group.model
                outcome.notCritiqued =
                    "\(notCritiquedPrefix) \(count); the critique needs at least two, the latest valid layout of each "
                    + "profile."
                try keep(outcome)
                continue
            }

            // Each review describes the room as its candidate would have it, and the choice as it is (decision 1265).
            loop.appearance = notes(prepared.room, nil)
            for index in candidates.indices {
                candidates[index].appearance = notes(prepared.room, candidates[index].layout)
            }
            let critique = await loop.run(
                room: prepared, brief: evalCase.brief, candidates: candidates, playbook: playbook)
            if Task.isCancelled || critique.stopReason == .interrupted {
                status = .canceled
                break
            }
            if critique.stopReason == .accountingRefused {
                status = .stoppedAtBudget
                break
            }
            var record = summed(critique.records, critic: critic.name)
            if critique.stopReason == .usageLimit {
                let failure = critique.records.last?.failure
                limitMessage = failure?.message ?? "usage limit"
                status = .stoppedAtLimit
                record.failure = failure ?? GenerationRecord.Failure(kind: .limit, message: "usage limit")
            } else if critique.stopReason == .invalidCandidates {
                record.failure = GenerationRecord.Failure(
                    kind: .setup, message: critique.stopped ?? "The candidates cannot be reviewed.",
                    beforeModelCall: true)
            } else if critique.chosen == nil, record.failure == nil {
                record.failure = GenerationRecord.Failure(kind: .answer, message: "The critic chose no candidate.")
            }

            guard let chosen = critique.chosen, let chosenID = critique.chosenID, record.failure == nil else {
                var outcome = CaseOutcome(
                    evalCase: evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record))
                outcome.model = group.model
                outcome.critique = critique.rounds
                try keep(outcome)
                continue
            }
            let profile = candidates.first { $0.id == chosenID }?.profile
            let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: chosen, profile: profile)
            var outcome = CaseOutcome(
                evalCase: evalCase, generated: GeneratedLayout(layout: chosen, report: report, record: record))
            outcome.model = group.model
            outcome.rationale = critique.rationale
            outcome.fit = ProfileFit.measure(chosen, in: prepared, profile: profile)
            outcome.critique = critique.rounds
            try keep(outcome, layout: chosen, room: prepared)
        }

        if status == .completed, outcomes.contains(where: { $0.transportFailed || $0.setupFailed }) {
            status = .completedWithErrors
        }
        written.status = status
        try destination.writeRunInfo(written)
        try destination.writeReport()
        // As stored, so a caller reads what a later reader of the run will.
        return destination.outcomes()
    }

    /// The latest hard-valid outcome of each profile among `outcomes` (one case and model), in the order of `order`
    /// (the source's profiles) and then of their IDs, each layout read from `source` and validated in `room`, named by
    /// its profile's ID or `none`.
    static func candidates(
        _ outcomes: [CaseOutcome], from source: EvalRunStore, room: PreparedRoom, playbook: Playbook,
        order: [String]
    ) throws -> [CritiqueCandidate] {
        var latest: [String: CaseOutcome] = [:]
        for outcome in outcomes {
            let id = outcome.profileID ?? RunInfo.noProfile
            if (latest[id]?.attempt ?? 0) <= outcome.attempt { latest[id] = outcome }
        }
        let rank = Dictionary(
            order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let ids = latest.keys.sorted { (rank[$0] ?? Int.max, $0) < (rank[$1] ?? Int.max, $1) }
        return try ids.compactMap { id -> CritiqueCandidate? in
            guard let outcome = latest[id], outcome.generated, outcome.hardValid else { return nil }
            var profile: DesignProfile?
            if let profileID = outcome.profileID {
                guard let found = playbook.profile(id: profileID) else {
                    throw Failure(
                        description: "\(outcome.caseID) by \(outcome.model) was made under profile '\(profileID)', "
                            + "which the playbook does not hold.")
                }
                profile = found
            }
            let data = try Data(contentsOf: source.layoutURL(for: outcome))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: data).validated(in: room.room)
            return CritiqueCandidate(id: id, layout: layout, profile: profile)
        }
    }

    /// The choice call's record (the last call's when there was no choice), on the `critiqued` path, with the latency
    /// and tokens of every call in `records` summed; a record of no call when there were none.
    static func summed(_ records: [GenerationRecord], critic: String) -> GenerationRecord {
        var record =
            records.last { $0.path == "critique-choice" } ?? records.last
            ?? GenerationRecord(model: critic, path: path, startedAt: Date(), latencySeconds: 0)
        record.path = path
        record.latencySeconds = records.reduce(0) { $0 + $1.latencySeconds }
        record.inputTokens = records.reduce(0) { $0 + $1.inputTokens }
        record.cachedInputTokens = records.reduce(0) { $0 + $1.cachedInputTokens }
        record.outputTokens = records.reduce(0) { $0 + $1.outputTokens }
        record.reasoningTokens = records.reduce(0) { $0 + $1.reasoningTokens }
        return record
    }

    /// An outcome with no layout for `evalCase` and the source's `model`, recording `kind` and `message`.
    private static func failed(
        _ evalCase: EvalCase, model: String, critic: String, kind: GenerationRecord.Failure.Kind,
        beforeModelCall: Bool, message: String
    ) -> CaseOutcome {
        let record = GenerationRecord(
            model: critic, path: path, startedAt: Date(), latencySeconds: 0,
            failure: GenerationRecord.Failure(kind: kind, message: message, beforeModelCall: beforeModelCall))
        var outcome = CaseOutcome(
            evalCase: evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record))
        outcome.model = model
        return outcome
    }
}
