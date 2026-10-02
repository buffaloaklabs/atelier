import AtelierCore
import AtelierDesigner
import Foundation

/// Draws a layout's plan with its rule report as SVG for the eval report. The plan renderer provides the real one;
/// tests use fakes.
public protocol PlanSVGProviding: Sendable {
    func svg(room: Room, layout: Layout, report: RuleReport) -> String
}

/// Why a run cannot start.
public enum EvalRunError: Error, Equatable, CustomStringConvertible {
    /// The run directory was started with a different value of a setting that shapes every call.
    case settingDiffers(setting: String, recorded: String, requested: String)
    /// A case has the id of one the run recorded, but different content: its outcomes would mix two cases.
    case caseDiffers(id: String, parts: [String])
    /// A case's checks (`parts`, from `expectedRules` and `requiredFocalPoints`) differ from the ones the run recorded,
    /// so its verdicts would come from two sets of checks. `recordedBeforeChecks` when the run was started before cases
    /// recorded their checks. Never overridden: start a new run.
    case checksDiffer(id: String, parts: [String], recordedBeforeChecks: Bool)
    /// The prompt differs from the one the run recorded: its template (digests `recorded` and `current`), or the
    /// prompts of `cases`. Its outcomes would mix two prompts.
    case promptDiffers(recorded: String, current: String, cases: [String])
    /// The run recorded no prompt, having been made before prompts were recorded, so a resume cannot tell whether
    /// the prompt changed.
    case promptUnrecorded

    public var description: String {
        switch self {
        case .settingDiffers(let setting, let recorded, let requested):
            "This run was started with \(setting) = \(recorded), but the rerun asks for \(setting) = \(requested). "
                + "Rerun with \(setting) = \(recorded), or start a new run."
        case .caseDiffers(let id, let parts):
            "Case \(id) differs from the one this run recorded (\(parts.joined(separator: ", "))). Restore it, give the "
                + "changed case a new id, or start a new run."
        case .checksDiffer(let id, let parts, let recordedBeforeChecks):
            (recordedBeforeChecks
                ? "This run was started before cases recorded their checks, so its case \(id) has none. "
                : "")
                + "The checks of case \(id) differ from the ones this run recorded (\(parts.joined(separator: ", "))). "
                + "Verdicts from two sets of checks cannot be mixed in one run: start a new run, or resume this one "
                + "with the build that started it."
        case .promptDiffers(let recorded, let current, let cases):
            (recorded == current
                ? "The prompt of \(cases.joined(separator: ", ")) differs from the one this run recorded. "
                : "The prompt differs from the one this run recorded: template \(PromptRecord.short(recorded)) then, "
                    + "\(PromptRecord.short(current)) now. ")
                + "Its results would mix two prompts. Start a new run, or rerun with --allow-prompt-change to go on "
                + "and record both."
        case .promptUnrecorded:
            "This run did not record its prompt, so whether the prompt has changed is unknown. Start a new run, or "
                + "rerun with --allow-prompt-change to go on and record the current prompt."
        }
    }
}

/// How a run's layouts are made: which of the prompts a model gets, and who places the items.
public enum EvalPath: String, Codable, Sendable, CaseIterable {
    /// The model places every item with coordinates (`DirectLayoutGenerator`).
    case direct
    /// The model states a design intent in the relation vocabulary (`IntentGenerator`), and Core's solver places it.
    case intent
}

/// How a pass over a run ended.
public enum RunStatus: String, Codable, Sendable {
    /// Every outcome is in the store, and no call failed in this pass.
    case completed
    /// The budget ledger refused a call, so some cases were not run; a rerun with a higher cap resumes them.
    case stoppedAtBudget
    /// Every case was run, but some ended in a transport failure (a rerun retries each once, if it has not been
    /// retried yet) or a setup failure (never retried: fix the setup and start a new run), or an outcome could not be
    /// stored. The model's unusable answers are results, not errors.
    case completedWithErrors
    /// A model's usage limit was reached: no further call went to that model, and its remaining cases were recorded
    /// as not run. A resume after the limit resets runs them, without counting a retry.
    case stoppedAtLimit
    /// The run's task was canceled: the calls in flight were stopped (their CLIs terminated), counted, and left without
    /// an outcome, and no other call started. A resume runs every case that has no outcome.
    case cancelled
}

/// Runs every case against every model on one path, scores each layout, and stores the outcomes (spec section 9).
public struct EvalRunner: Sendable {
    public var cases: [EvalCase]
    public var models: [ModelDescriptor]
    public var fixtures: FixtureCatalog
    public var store: EvalRunStore
    public var ledger: BudgetLedger
    public var attachPlanImage: Bool
    public var planImages: (any PlanImageProviding)?
    /// Draws each layout's plan for the report; nil stores no plan, and the report says the plan is unavailable.
    public var planSVG: (any PlanSVGProviding)?
    /// The commit the CLI was built from, when known, recorded with the prompt.
    public var commit: String?
    /// Whether a resume may go on with a prompt that differs from the run's, or of a run that recorded none.
    public var allowPromptChange: Bool
    /// Which path makes the layouts; a run keeps one path, and a resume must use the one `run.json` records.
    public var path: EvalPath
    /// The solver's options on the intent path. Every eval run uses the defaults; tests use small ones, since a debug
    /// build solves far more slowly.
    public var solverOptions: SolverOptions
    /// Called with `true` as a solve starts and `false` as it ends, for tests that check solves never overlap.
    var onSolve: (@Sendable (Bool) -> Void)?

    /// The line a command prints before an intent-path run in a debug build, whose solves run about twenty times slower
    /// than a release build's, so their `solverSeconds` are not comparable with anything; `nil` in a release build.
    /// `instead` is how to run the same command in release, such as `` `swift run --configuration release atelier
    /// design …` ``.
    public static func debugSolverWarning(instead: String) -> String? {
        #if DEBUG
            "Warning: this is a debug build, which solves about twenty times slower than a release build, so the "
                + "solver times it records are not comparable. Run the intent path from a release build: \(instead)."
        #else
            nil
        #endif
    }

    public init(
        cases: [EvalCase],
        models: [ModelDescriptor],
        fixtures: FixtureCatalog,
        store: EvalRunStore,
        ledger: BudgetLedger,
        attachPlanImage: Bool,
        planImages: (any PlanImageProviding)? = nil,
        planSVG: (any PlanSVGProviding)? = nil,
        commit: String? = nil,
        allowPromptChange: Bool = false,
        path: EvalPath = .direct,
        solverOptions: SolverOptions = SolverOptions()
    ) {
        self.cases = cases
        self.models = models
        self.fixtures = fixtures
        self.store = store
        self.ledger = ledger
        self.attachPlanImage = attachPlanImage
        self.planImages = planImages
        self.planSVG = planSVG
        self.commit = commit
        self.allowPromptChange = allowPromptChange
        self.path = path
        self.solverOptions = solverOptions
    }

    /// One case for one model, not yet run.
    private struct Work: Sendable {
        var evalCase: EvalCase
        var modelIndex: Int
        var attempt: Int
    }

    /// A finished case: its outcome, and the layout and plan to store with it.
    private struct Finished: Sendable {
        var modelIndex: Int
        var outcome: CaseOutcome
        var layout: Layout?
        var svg: String?
        /// Whether the call was stopped because the run was canceled; its outcome is not stored.
        var interrupted = false
    }

    /// Runs every case and model the store has no outcome for, and stores each outcome as it arrives, calling
    /// `progress` with it.
    ///
    /// A rerun of the same store resumes: an outcome is final unless its call had a `transport` failure on its first
    /// attempt, in which case it is tried once more. A model's unusable answer (an `answer` failure) is a result and is
    /// never retried. Every attempt stays in `results.jsonl`; `EvalRunStore.outcomes()` returns the latest.
    ///
    /// Each model runs up to its descriptor's `concurrency` calls at once, and the models run side by side. Every call
    /// is reserved in the ledger before it starts. When the ledger refuses one, no further call to a model with that
    /// billing starts; the calls in flight finish and are stored, and the status is `stoppedAtBudget`. A call that
    /// fails, a model that cannot be made and a room that cannot be loaded each become an outcome with
    /// `record.failure` set, and the run goes on. The status is `completedWithErrors` when any case and model ends with
    /// a transport or setup failure or an outcome could not be stored.
    ///
    /// Canceling the calling task stops the run promptly: no new call is reserved or started, and the calls in flight
    /// are canceled too, which terminates their CLIs. A call stopped that way stays counted in the ledger (the model
    /// may have done work) but gets no outcome, like a case that never started, so a resume runs it again as the same
    /// attempt; a call that had already produced its layout is stored. The status is `cancelled`. A reservation made
    /// just as the task was canceled is released, not counted. Layouts are scored inside the child tasks, off the
    /// caller's actor, once each. At the end, `report.html` is written from every outcome the store holds.
    ///
    /// On the intent path each call makes a `GeneratedIntent`, and Core solves it (`GeneratedIntent.solved`, seed 1,
    /// `solverOptions`, the case's kept items). The model calls run as concurrently as on the direct path, but the
    /// solves run one at a time across the whole run, each at the full width `solverOptions.workers` gives it, so
    /// `solverSeconds` measures a solve on the whole machine and never two solves sharing it; the best layout is scored
    /// and recorded with path `intent`. An intent that does not convert, or that the solver places no layout for, is an
    /// `answer` failure whose message gives the conversion's issues or the solver's reasons, and `record.solverSeconds`
    /// is set whenever the solver ran.
    ///
    /// A rerun must use the settings `run.json` records (`attachPlanImage` and `path`) and, for every case id it
    /// records, the same room, brief, thresholds and checks; otherwise `EvalRunError.settingDiffers`, `.caseDiffers`
    /// or, when the checks differ, `.checksDiffer` is thrown before anything is run or recorded. `allowPromptChange`
    /// does not override `.checksDiffer`. Every pass records the prompt it uses (`RunInfo.prompts`) and stores its
    /// texts. A rerun whose prompt differs from the run's latest record, in its template or in a recorded case's text,
    /// throws `.promptDiffers`, and a rerun of a run that recorded no prompt throws `.promptUnrecorded`, unless
    /// `allowPromptChange` is set; then the new prompt is recorded after the earlier one.
    public func run(progress: @Sendable (CaseOutcome) -> Void) async throws(EvalRunError) -> RunStatus {
        let latest = Dictionary(store.outcomes().map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let previous = try? store.runInfo()
        if let previous, previous.attachPlanImage != attachPlanImage {
            throw .settingDiffers(
                setting: "attachPlanImage", recorded: "\(previous.attachPlanImage)", requested: "\(attachPlanImage)")
        }
        if let previous, previous.path != path.rawValue {
            throw .settingDiffers(setting: "path", recorded: previous.path, requested: path.rawValue)
        }
        // `run.json` records every case in full, so a rerun's case is compared with the recorded one field by field.
        for evalCase in cases {
            guard let recorded = previous?.cases.first(where: { $0.id == evalCase.id }), recorded != evalCase else {
                continue
            }
            let parts = [
                ("schemaVersion", recorded.schemaVersion != evalCase.schemaVersion),
                ("room", recorded.room != evalCase.room), ("brief", recorded.brief != evalCase.brief),
                ("minimumSoftScore", recorded.minimumSoftScore != evalCase.minimumSoftScore),
                ("expectedRules", recorded.expectedRules != evalCase.expectedRules),
                ("requiredFocalPoints", recorded.requiredFocalPoints != evalCase.requiredFocalPoints),
            ].filter(\.1).map(\.0)
            if parts.contains("expectedRules") || parts.contains("requiredFocalPoints") {
                // A run that recorded no prompt was written before this wave, when cases had no checks either.
                throw .checksDiffer(
                    id: evalCase.id, parts: parts, recordedBeforeChecks: previous?.prompts.isEmpty ?? false)
            }
            throw .caseDiffers(id: evalCase.id, parts: parts)
        }
        // A rerun may bring other models or cases; the run's record keeps everything it has run.
        var mergedCases = previous?.cases ?? []
        for evalCase in cases {
            if let index = mergedCases.firstIndex(where: { $0.id == evalCase.id }) {
                mergedCases[index] = evalCase
            } else {
                mergedCases.append(evalCase)
            }
        }
        var mergedModels = previous?.models ?? []
        mergedModels += models.map(\.name).filter { !mergedModels.contains($0) }

        var rooms: [String: Result<Room, any Error>] = [:]
        for evalCase in cases where rooms[evalCase.room] == nil {
            rooms[evalCase.room] = Result { try fixtures.room(evalCase.room) }
        }
        let prompts = try recordPrompts(previous: previous, rooms: rooms)

        var info = RunInfo(
            name: previous?.name ?? store.root.lastPathComponent, startedAt: previous?.startedAt ?? Date(),
            models: mergedModels, cases: mergedCases, attachPlanImage: attachPlanImage, prompts: prompts,
            path: path.rawValue)
        try? store.writeRunInfo(info)

        var queues = models.indices.map { index in
            cases.compactMap { evalCase -> Work? in
                let previous = latest[
                    CaseOutcome.key(caseID: evalCase.id, model: models[index].name, path: path.rawValue)]
                // A case a usage limit stopped runs again as the same attempt.
                if let previous, previous.limitStopped {
                    return Work(evalCase: evalCase, modelIndex: index, attempt: previous.attempt)
                }
                if let previous, !previous.needsRetry { return nil }
                return Work(evalCase: evalCase, modelIndex: index, attempt: (previous?.attempt ?? 0) + 1)
            }
        }
        let solveGate = SolveGate()
        let generators = models.indices.map { index -> Result<Generator, any Error>? in
            guard !queues[index].isEmpty else { return nil }
            return Result {
                switch path {
                case .direct:
                    .direct(
                        try DirectLayoutGenerator(
                            descriptor: models[index], attachPlanImage: attachPlanImage, planImages: planImages))
                case .intent:
                    .intent(
                        try IntentGenerator(
                            descriptor: models[index], attachPlanImage: attachPlanImage, planImages: planImages),
                        options: solverOptions, gate: solveGate, onSolve: onSolve)
                }
            }
        }
        var inFlight = Array(repeating: 0, count: models.count)
        // The models whose usage limit was reached in this pass.
        var limited = Set<Int>()
        var stoppedAtBudget = false
        var canceled = false
        var storeFailed = false
        func keep(_ finished: Finished) {
            guard !finished.interrupted else { return }
            do {
                if let layout = finished.layout {
                    try store.write(layout: layout, svg: finished.svg, for: finished.outcome)
                }
                try store.append(finished.outcome)
            } catch {
                storeFailed = true
            }
            progress(finished.outcome)
        }

        await withTaskGroup(of: Finished.self) { group in
            while true {
                if Task.isCancelled && !canceled {
                    canceled = true
                    for index in queues.indices { queues[index].removeAll() }
                }
                for index in models.indices {
                    let descriptor = models[index]
                    while inFlight[index] < max(1, descriptor.concurrency), !queues[index].isEmpty {
                        let work = queues[index].removeFirst()
                        let generator: Generator
                        let room: Room
                        do {
                            generator = try generators[index]!.get()
                            room = try rooms[work.evalCase.room]!.get()
                        } catch {
                            keep(failure(work, descriptor: descriptor, error: error))
                            continue
                        }
                        let reservation: BudgetLedger.Reservation
                        do {
                            reservation = try await ledger.reserve(model: descriptor.name, billing: descriptor.billing)
                        } catch {
                            // The ledger refuses this billing from now on; an unusable ledger refuses everything.
                            stoppedAtBudget = true
                            var capReached = false
                            if case BudgetError.capReached = error { capReached = true }
                            for other in models.indices where !capReached || models[other].billing == descriptor.billing
                            {
                                queues[other].removeAll()
                            }
                            continue
                        }
                        if Task.isCancelled {
                            await ledger.release(reservation)
                            queues[index].insert(work, at: 0)
                            break
                        }
                        inFlight[index] += 1
                        group.addTask {
                            // A child task inherits the run's cancellation, which stops the call and terminates its
                            // CLI.
                            await perform(work, generator: generator, room: room, reservation: reservation)
                        }
                    }
                }
                guard let finished = await group.next() else { break }
                inFlight[finished.modelIndex] -= 1
                keep(finished)
                if !finished.interrupted, finished.outcome.limitStopped, limited.insert(finished.modelIndex).inserted {
                    // No further call to this model: its remaining cases are recorded as not run.
                    let remaining = queues[finished.modelIndex]
                    queues[finished.modelIndex].removeAll()
                    for work in remaining {
                        keep(notRun(work, descriptor: models[finished.modelIndex]))
                    }
                }
            }
        }

        let keys = Set(
            models.flatMap { model in
                cases.map { CaseOutcome.key(caseID: $0.id, model: model.name, path: path.rawValue) }
            })
        let failedCalls = store.outcomes().contains {
            keys.contains($0.key) && ($0.transportFailed || $0.setupFailed)
        }
        let status: RunStatus =
            if canceled {
                .cancelled
            } else if stoppedAtBudget {
                .stoppedAtBudget
            } else if !limited.isEmpty {
                .stoppedAtLimit
            } else if failedCalls || storeFailed {
                .completedWithErrors
            } else {
                .completed
            }
        info.status = status
        try? store.writeRunInfo(info)
        try? store.writeReport()
        return status
    }

    /// The run's prompt records after this pass, with the prompt texts stored; throws when the prompt differs from the
    /// one a resumed run recorded and that is not allowed.
    private func recordPrompts(
        previous: RunInfo?,
        rooms: [String: Result<Room, any Error>]
    ) throws(EvalRunError) -> [PromptRecord] {
        let template = path == .intent ? IntentPrompt.templateText : DirectLayoutPrompt.templateText
        var texts: [String: String] = [:]
        for evalCase in cases {
            // A case whose room cannot be loaded is not run, so it has no prompt.
            guard case .success(let room)? = rooms[evalCase.room] else { continue }
            texts[evalCase.id] =
                path == .intent
                ? IntentPrompt.caseText(room: room, brief: evalCase.brief)
                : DirectLayoutPrompt.caseText(room: room, brief: evalCase.brief)
        }
        var current = PromptRecord(
            templateDigest: PromptRecord.digest(template), caseDigests: texts.mapValues(PromptRecord.digest),
            commit: commit, recordedAt: Date())
        var records = previous?.prompts ?? []
        if previous != nil, records.isEmpty, !allowPromptChange {
            throw .promptUnrecorded
        }
        if let last = records.last {
            let changedCases = current.casesDiffering(from: last)
            if last.templateDigest == current.templateDigest && changedCases.isEmpty {
                // The same prompt: add the digests of cases this pass brings.
                records[records.count - 1].caseDigests.merge(current.caseDigests) { recorded, _ in recorded }
                current = records[records.count - 1]
            } else if !allowPromptChange {
                throw .promptDiffers(
                    recorded: last.templateDigest, current: current.templateDigest, cases: changedCases)
            } else {
                records.append(current)
            }
        } else {
            records.append(current)
        }
        try? store.writePrompts(current, template: template, texts: texts)
        return records
    }

    private func perform(
        _ work: Work,
        generator: Generator,
        room: Room,
        reservation: BudgetLedger.Reservation
    ) async -> Finished {
        let generated = await generator.generate(room: room, brief: work.evalCase.brief)
        // A call that failed while the run was being canceled was stopped by the cancellation: it says nothing about
        // the model or the service.
        let interrupted = Task.isCancelled && generated.record.failure != nil
        if generated.record.failure?.beforeModelCall == true {
            // No request reached the model, so nothing was spent.
            await ledger.release(reservation)
        } else {
            let kind = generated.record.failure?.kind
            // A solve that ran means the model answered: its call succeeded, whatever became of the solve, even when a
            // canceled run stopped it.
            let answered = generated.record.solverSeconds != nil
            await ledger.settle(reservation, succeeded: answered || (kind != .transport && kind != .timeout))
        }
        let outcome = CaseOutcome(evalCase: work.evalCase, generated: generated, attempt: work.attempt)
        var svg: String?
        if let layout = generated.layout, let report = generated.report, let planSVG {
            svg = planSVG.svg(room: room, layout: layout, report: report)
        }
        return Finished(
            modelIndex: work.modelIndex, outcome: outcome, layout: generated.layout, svg: svg, interrupted: interrupted)
    }

    /// The outcome of a case not run because its model's usage limit was reached earlier in the run.
    private func notRun(_ work: Work, descriptor: ModelDescriptor) -> Finished {
        let record = GenerationRecord(
            model: descriptor.name, path: path.rawValue, startedAt: Date(), latencySeconds: 0,
            failure: GenerationRecord.Failure(
                kind: .limit,
                message: "This case was not run: the model reached its usage limit earlier in this run. A resume runs "
                    + "it after the limit resets, without counting a retry.",
                beforeModelCall: true))
        let outcome = CaseOutcome(
            evalCase: work.evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record),
            attempt: work.attempt)
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: nil, svg: nil)
    }

    /// The outcome of a case that could not be run: its model could not be made or its room could not be loaded. It is a
    /// `setup` failure, so no call was made and none is counted.
    private func failure(_ work: Work, descriptor: ModelDescriptor, error: any Error) -> Finished {
        let record = GenerationRecord(
            model: descriptor.name, path: path.rawValue, startedAt: Date(), latencySeconds: 0,
            failure: GenerationRecord.Failure(kind: .setup, message: String(describing: error)))
        let outcome = CaseOutcome(
            evalCase: work.evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record),
            attempt: work.attempt)
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: nil, svg: nil)
    }
}

/// What makes one call's layout on the runner's path.
private enum Generator: Sendable {
    case direct(DirectLayoutGenerator)
    case intent(
        IntentGenerator, options: SolverOptions, gate: SolveGate, onSolve: (@Sendable (Bool) -> Void)?)

    /// The layout for `brief` in `room`: the model's own on the direct path, the solver's placing of the model's intent
    /// on the intent path.
    func generate(room: Room, brief: DesignBrief) async -> GeneratedLayout {
        switch self {
        case .direct(let generator):
            return await generator.generate(room: room, brief: brief)
        case .intent(let generator, let options, let gate, let onSolve):
            let intent = await generator.generate(room: room, brief: brief)
            guard intent.intent != nil, intent.record.failure == nil else {
                return await intent.solved(room: room, options: options).generated
            }
            await gate.acquire()
            onSolve?(true)
            let solved = await intent.solved(room: room, options: options)
            onSolve?(false)
            await gate.release()
            return solved.generated
        }
    }
}

/// Lets one solve run at a time, in the order they asked: the model calls of a run overlap, its solves do not.
actor SolveGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Returns once no other solve holds the gate; the caller must `release()` it.
    func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the gate to the next waiting solve, or frees it.
    func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
