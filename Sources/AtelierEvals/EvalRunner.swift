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
    /// A profile the run is asked to design under is not in its playbook, or there is no playbook to find it in.
    case unknownProfile(id: String, known: [String])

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
        case .unknownProfile(let id, let known):
            known.isEmpty
                ? "Profile '\(id)' needs the playbook, which this run does not use (--playbook on)."
                : "No profile with ID '\(id)'; the profiles are \(known.joined(separator: ", "))."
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
    case canceled

    /// The raw value that runs written before decision 471 stored for `canceled`; read, never written.
    static let legacyCanceledRawValue = "cancelled"

    /// Decodes the raw value, reading the old spelling `cancelled` as `canceled`; encoding writes the raw value, so a
    /// file rewritten after it is read carries only the new spelling (decision 471).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == Self.legacyCanceledRawValue {
            self = .canceled
        } else if let status = RunStatus(rawValue: raw) {
            self = status
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unknown run status '\(raw)'.")
        }
    }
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
    /// The design playbook whose selection and profiles go into every prompt (`--playbook on`); `nil` sends the prompts
    /// as they were before the playbook existed (`--playbook off`).
    public var playbook: Playbook?
    /// The design profile each case is run under, in order, `nil` for none: one call per case, model and profile. The
    /// default, `[nil]`, is a run without profiles, whose outcomes, keys and `run.json` are as before profiles existed.
    public var profileIDs: [String?]
    /// Whether prompts ask the model to propose window coverings (`--coverings`).
    public var coverings: Bool
    /// Whether prompts say what each case's room looks like, from what the room records (`--appearance`; decision
    /// 1269). Always `true` with `finishes`, which brings it (decision 1268). A room with nothing recorded, as every
    /// fixture room is, has the same prompt either way.
    public let appearance: Bool
    /// Whether prompts ask the model to propose wall and floor finishes (`--finishes`; decision 1269).
    public let finishes: Bool
    /// Called with `true` as a solve starts and `false` as it ends, for tests that check solves never overlap.
    var onSolve: (@Sendable (Bool) -> Void)?

    /// Whether the run designs under profiles: every outcome then carries its profile and its fit.
    var runsProfiles: Bool { profileIDs != [nil] }

    /// The line a command prints before an intent-path run in a debug build, whose solves take about a third longer
    /// than a release build's (decision 1524), so their `solverSeconds` are not comparable with anything; `nil` in a release build.
    /// `instead` is how to run the same command in release, such as `` `swift run --configuration release atelier
    /// design …` ``.
    public static func debugSolverWarning(instead: String) -> String? {
        #if DEBUG
            "Warning: this is a debug build, whose solves take about a third longer than a release build's, "
                + "so the solver times it records are not comparable. Run the intent path from a release build: \(instead)."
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
        solverOptions: SolverOptions = SolverOptions(),
        playbook: Playbook? = nil,
        profileIDs: [String?] = [nil],
        coverings askForCoverings: Bool = false,
        appearance askForAppearance: Bool = false,
        finishes askForFinishes: Bool = false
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
        self.playbook = playbook
        self.profileIDs = profileIDs.isEmpty ? [nil] : profileIDs
        coverings = askForCoverings
        // Settled here alone, so a run asked for finishes is one setting however `appearance` was given.
        appearance = askForAppearance || askForFinishes
        finishes = askForFinishes
    }

    /// One case for one model under one profile, not yet run.
    private struct Work: Sendable {
        var evalCase: EvalCase
        var modelIndex: Int
        var attempt: Int
        var profileID: String?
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
    /// attempt; a call that had already produced its layout is stored. The status is `canceled`. A reservation made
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
    /// With a `playbook`, every prompt carries its selection for the case's room type; with `profileIDs` other than
    /// `[nil]`, each case is run once per profile, its brief naming the profile, so the prompt carries the profile
    /// (and the owner's personal profile, which wins over it) as `atelier design --profile` builds it, the layout is
    /// scored under it (with its deferrals; `meetsThreshold` reads the score with them), and the outcome records the
    /// profile and the layout's fit to it (its readings alone under none). A run with the playbook and no profile
    /// records the readings too, so it can be set beside a profile run's outcomes under none. The prompt of a case under a profile is
    /// recorded as `<case>--<profile>`; under none, as the case. Every profile must be in the playbook, or
    /// `EvalRunError.unknownProfile` is thrown before anything is run.
    ///
    /// A rerun must use the settings `run.json` records (`attachPlanImage`, `path`, the playbook, `coverings`,
    /// `appearance`, `finishes` and the profile set; a setting absent from the file reads as off, or as no profile)
    /// and, for every case id it records, the same room, brief, thresholds and checks; otherwise
    /// `EvalRunError.settingDiffers`, `.caseDiffers` or, when the checks differ, `.checksDiffer` is thrown before
    /// anything is run or recorded. `allowPromptChange` does not override `.checksDiffer`. Every pass records the
    /// prompt it uses (`RunInfo.prompts`) and stores its texts. A rerun whose prompt differs from the run's latest
    /// record, in its template or in a recorded case's text, throws `.promptDiffers`, and a rerun of a run that
    /// recorded no prompt throws `.promptUnrecorded`, unless `allowPromptChange` is set; then the new prompt is
    /// recorded after the earlier one.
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
        if let previous {
            for (setting, recorded, requested) in [
                ("playbook", previous.usesPlaybook, playbook != nil), ("coverings", previous.usesCoverings, coverings),
                // Finishes bring the appearance, so a run that differs in both is refused for the finishes.
                ("finishes", previous.usesFinishes, finishes), ("appearance", previous.usesAppearance, appearance),
            ] where recorded != requested {
                throw .settingDiffers(
                    setting: setting, recorded: recorded ? "on" : "off", requested: requested ? "on" : "off")
            }
        }
        let profileNames = profileIDs.map { $0 ?? RunInfo.noProfile }
        if let previous, Set(previous.profileSet) != Set(profileNames) {
            throw .settingDiffers(
                setting: "profiles", recorded: previous.profileSet.joined(separator: ", "),
                requested: profileNames.joined(separator: ", "))
        }
        for case let id? in profileIDs where playbook?.profile(id: id) == nil {
            throw .unknownProfile(id: id, known: playbook?.profiles.map(\.id) ?? [])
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
        for model in models where !mergedModels.contains(model.name) { mergedModels.append(model.name) }

        var rooms: [String: Result<Room, any Error>] = [:]
        for evalCase in cases where rooms[evalCase.room] == nil {
            rooms[evalCase.room] = Result { try fixtures.room(evalCase.room) }
        }
        let prompts = try recordPrompts(previous: previous, rooms: rooms)

        var info = RunInfo(
            name: previous?.name ?? store.root.lastPathComponent, startedAt: previous?.startedAt ?? Date(),
            models: mergedModels, cases: mergedCases, attachPlanImage: attachPlanImage, prompts: prompts,
            path: path.rawValue, playbook: playbook != nil ? true : nil, profiles: runsProfiles ? profileNames : nil,
            includeCoverings: coverings ? true : nil, includeAppearance: appearance ? true : nil,
            includeFinishes: finishes ? true : nil)
        try? store.writeRunInfo(info)

        var queues = models.indices.map { index in
            cases.flatMap { evalCase in
                profileIDs.compactMap { profileID -> Work? in
                    let previous = latest[
                        CaseOutcome.key(
                            caseID: evalCase.id, model: models[index].name, path: path.rawValue, profileID: profileID)]
                    // A case a usage limit stopped runs again as the same attempt.
                    if let previous, previous.limitStopped {
                        return Work(
                            evalCase: evalCase, modelIndex: index, attempt: previous.attempt, profileID: profileID)
                    }
                    if let previous, !previous.needsRetry { return nil }
                    return Work(
                        evalCase: evalCase, modelIndex: index, attempt: (previous?.attempt ?? 0) + 1,
                        profileID: profileID)
                }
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
                            descriptor: models[index], attachPlanImage: attachPlanImage, planImages: planImages,
                            playbook: playbook, coverings: coverings, finishes: finishes))
                case .intent:
                    .intent(
                        try IntentGenerator(
                            descriptor: models[index], attachPlanImage: attachPlanImage, planImages: planImages,
                            playbook: playbook, coverings: coverings, finishes: finishes),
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

        /// Marks the run canceled and drops the work not yet started.
        func cancelRun() {
            canceled = true
            for index in queues.indices { queues[index].removeAll() }
        }

        await withTaskGroup(of: Finished.self) { group in
            while true {
                if Task.isCancelled && !canceled { cancelRun() }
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
                            // With no call in flight the loop ends here, so the cancellation is noted now (decision
                            // 1672).
                            await ledger.release(reservation)
                            cancelRun()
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
                cases.flatMap { evalCase in
                    profileIDs.map {
                        CaseOutcome.key(caseID: evalCase.id, model: model.name, path: path.rawValue, profileID: $0)
                    }
                }
            })
        let failedCalls = store.outcomes().contains {
            keys.contains($0.key) && ($0.transportFailed || $0.setupFailed)
        }
        let status: RunStatus =
            if canceled {
                .canceled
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
        let template =
            path == .intent
            ? IntentPrompt.templateText(coverings: coverings, finishes: finishes)
            : DirectLayoutPrompt.templateText(coverings: coverings, finishes: finishes)
        var texts: [String: String] = [:]
        for evalCase in cases {
            // A case whose room cannot be loaded is not run, so it has no prompt.
            guard case .success(let room)? = rooms[evalCase.room] else { continue }
            for profileID in profileIDs {
                let brief = brief(for: evalCase, profileID: profileID)
                texts[Self.promptKey(caseID: evalCase.id, profileID: profileID)] =
                    path == .intent
                    ? IntentPrompt.caseText(
                        room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
                        appearance: notes(for: room))
                    : DirectLayoutPrompt.caseText(
                        room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
                        appearance: notes(for: room))
            }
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

    /// The key a case's prompt under `profileID` is recorded by: the case's ID, followed by `--<profile>` under one.
    static func promptKey(caseID: String, profileID: String?) -> String {
        profileID.map { "\(caseID)--\($0)" } ?? caseID
    }

    /// The brief a case is run with under `profileID`: the case's own in a run without profiles, else the case's
    /// naming the profile (none for `nil`).
    private func brief(for evalCase: EvalCase, profileID: String?) -> DesignBrief {
        var brief = evalCase.brief
        if runsProfiles { brief.profileID = profileID }
        return brief
    }

    /// What the prompts of `room`'s cases say it looks like with `appearance`; `nil` without. A case has no layout and
    /// no pieces, so the notes come from the room alone, and an image in it is described without a color.
    private func notes(for room: Room) -> AppearanceNotes? {
        appearance ? AppearanceNotes.make(room: room, layout: nil) : nil
    }

    /// `outcome` with the profile its work was run under and, in a run with profiles or the playbook, the layout's fit
    /// to it (its readings alone under none). A run with neither records neither, as before profiles existed.
    private func profiled(_ outcome: CaseOutcome, work: Work, room: Room, layout: Layout?) -> CaseOutcome {
        guard runsProfiles || playbook != nil else { return outcome }
        var outcome = outcome
        outcome.profileID = work.profileID
        if let layout, outcome.generated, let prepared = try? PreparedRoom(room) {
            outcome.fit = ProfileFit.measure(
                layout, in: prepared, profile: work.profileID.flatMap { playbook?.profile(id: $0) })
        }
        return outcome
    }

    private func perform(
        _ work: Work,
        generator: Generator,
        room: Room,
        reservation: BudgetLedger.Reservation
    ) async -> Finished {
        let generated = await generator.generate(
            room: room, brief: brief(for: work.evalCase, profileID: work.profileID), appearance: notes(for: room))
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
        let outcome = profiled(
            CaseOutcome(evalCase: work.evalCase, generated: generated, attempt: work.attempt), work: work, room: room,
            layout: generated.layout)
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
        var outcome = CaseOutcome(
            evalCase: work.evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record),
            attempt: work.attempt)
        if runsProfiles { outcome.profileID = work.profileID }
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: nil, svg: nil)
    }

    /// The outcome of a case that could not be run: its model could not be made or its room could not be loaded. It is a
    /// `setup` failure, so no call was made and none is counted.
    private func failure(_ work: Work, descriptor: ModelDescriptor, error: any Error) -> Finished {
        let record = GenerationRecord(
            model: descriptor.name, path: path.rawValue, startedAt: Date(), latencySeconds: 0,
            failure: GenerationRecord.Failure(kind: .setup, message: String(describing: error)))
        var outcome = CaseOutcome(
            evalCase: work.evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record),
            attempt: work.attempt)
        if runsProfiles { outcome.profileID = work.profileID }
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: nil, svg: nil)
    }
}

/// What makes one call's layout on the runner's path.
private enum Generator: Sendable {
    case direct(DirectLayoutGenerator)
    case intent(
        IntentGenerator, options: SolverOptions, gate: SolveGate, onSolve: (@Sendable (Bool) -> Void)?)

    /// The layout for `brief` in `room`: the model's own on the direct path, the solver's placing of the model's intent
    /// on the intent path. `appearance` is what the prompt says the room looks like, which differs by case, so it is
    /// given to a copy of the model's generator.
    func generate(room: Room, brief: DesignBrief, appearance: AppearanceNotes?) async -> GeneratedLayout {
        switch self {
        case .direct(var generator):
            generator.appearance = appearance
            return await generator.generate(room: room, brief: brief)
        case .intent(var generator, let options, let gate, let onSolve):
            generator.appearance = appearance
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

/// Lets one solve run at a time, in the order they asked: the model calls of a run overlap, its solves do not. `eval run`
/// keeps one per run; the studio shares `shared` across the process (decision 374).
public actor SolveGate {
    /// The studio's gate, one per process.
    public static let shared = SolveGate()

    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Returns once no other solve holds the gate; the caller must `release()` it. The wait cannot be canceled: a
    /// canceled solve queued here waits for the one ahead of it, which is itself canceled and returns between stages.
    public func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the gate to the next waiting solve, or frees it.
    public func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }

    /// Runs `work` holding the gate: acquires it, runs `work` outside the actor, since an actor is reentrant across a
    /// suspension and a solve awaited inside it would let the next one in, and releases it.
    public nonisolated func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        await acquire()
        let result = await work()
        await release()
        return result
    }
}
