import AtelierCore
import AtelierDesigner
import Foundation

/// A blind judge over a profile run (Record of decisions, point 6): for each case and model with a valid layout under
/// every one of the run's profiles and none, one call shows the judge those layouts in a seeded order, made blind by
/// `JudgePrompt.canonical(_:letter:)`, and asks which direction each was made under, as a permutation.
public enum JudgeRun {
    /// Why a run cannot be judged.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Where the judge `judge`'s result for `seed` is written in `source`: `steering/judge-<model>-<seed>.json`, or,
    /// for a subset of the run's labels (`judgedSubset(_:of:)`), `steering/judge-<model>-<seed>--<a>+<b>+<c>.json`,
    /// the labels in the run's order; every name with each character but letters, digits, dots and dashes turned into
    /// `_`. So two subsets of one run, and a subset and the whole run, never share a file.
    public static func resultURL(
        in source: EvalRunStore, judge: String, seed: UInt64, subset: [String]? = nil
    ) -> URL {
        var name = "judge-\(safeName(judge))-\(seed)"
        if let subset { name += "--" + subset.map(safeName).joined(separator: "+") }
        return steeringDirectory(of: source).appending(path: "\(name).json")
    }

    private static func safeName(_ text: String) -> String {
        String(text.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
    }

    /// The labels a judge shows when asked for `requested` of `info`'s run (`eval judge --profiles`), in the run's
    /// order (`RunInfo.profileSet`), or `nil` when `requested` is `nil` or names every label of the run, which is the
    /// whole run. Throws, before any call, when `requested` names a label the run lacks or one twice, or fewer than
    /// two.
    public static func judgedSubset(_ requested: [String]?, of info: RunInfo) throws -> [String]? {
        guard let requested else { return nil }
        let run = info.profileSet
        let names = requested.map { $0.trimmingCharacters(in: .whitespaces) }
        let unknown = names.filter { !run.contains($0) }
        guard unknown.isEmpty else {
            throw Failure(
                description: "The run has no profile \(unknown.map { "'\($0)'" }.joined(separator: ", ")); its "
                    + "profiles are \(run.joined(separator: ", ")).")
        }
        guard Set(names).count == names.count else {
            throw Failure(description: "The subset \(names.joined(separator: ",")) names a profile twice.")
        }
        guard names.count >= 2 else {
            throw Failure(
                description: "The subset \(names.joined(separator: ",")) has \(names.count) profile; a judge needs at "
                    + "least two layouts a case.")
        }
        let subset = run.filter(names.contains)
        return subset == run ? nil : subset
    }

    /// The subsets in `text`, the contents of an `eval judge --profiles-file`: one subset a line, its labels separated
    /// by commas, as `--profiles` takes them; blank lines and everything from a `#` on are ignored.
    public static func subsets(fromFile text: String) -> [[String]] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let labels = content.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
                !$0.isEmpty
            }
            return labels.isEmpty ? nil : labels
        }
    }

    /// Throws what `make` would throw, before any call, because a stored result is in the way: one at the result's
    /// URL without `resume`, or one made of another run, path, labels, prompt template or plan-image setting. Lets a
    /// caller check every subset of one command before it asks any.
    public static func checkStoredResult(
        in source: EvalRunStore, judge: String, seed: UInt64, subset: [String]?, attachPlanImages: Bool, resume: Bool
    ) throws {
        let info = try source.runInfo()
        _ = try storedResult(
            at: resultURL(in: source, judge: judge, seed: seed, subset: subset), resume: resume, judge: judge,
            seed: seed, source: source, path: info.path, labels: subset ?? info.profileSet,
            templateDigest: PromptRecord.digest(JudgePrompt.templateText), attachPlanImages: attachPlanImages)
    }

    /// The run's `steering/` directory, which also holds the judge's prompts under `prompts/`.
    public static func steeringDirectory(of source: EvalRunStore) -> URL {
        source.root.appending(path: "steering")
    }

    /// Judges every case and model of `source` with `judge` and writes the result where `resultURL(in:judge:seed:)`
    /// says, after every case, with the prompts asked under `steering/prompts/`. Returns the result as stored.
    ///
    /// A judge run never discards a stored case result. When a result of the same judge and seed exists, `make` throws
    /// before any call unless `resume` is true. With `resume` it keeps every stored case that counts
    /// (`JudgeCaseResult.counts`: an answer, an answer that is not a permutation, a timeout) and asks only the cases
    /// without one, so a case that failed (`transport`, `setup`, `limit`) or was skipped is tried again; it refuses a
    /// stored result made of another run, path, set of labels, prompt template or plan-image setting. Because the file
    /// is written after each case, a budget stop, a usage limit or a cancellation keeps every call already paid for.
    ///
    /// The layouts are read as `Steering.measure` reads them: on the source's path (`RunInfo.path`), the latest
    /// outcome of each case, model and profile (`none` for no profile), only when hard valid. The labels are the
    /// run's profiles in order (`RunInfo.profileSet`), or the subset `subset` names (`judgedSubset(_:of:)`, decision
    /// 865), each a profile of `playbook` or none; a case and model missing a valid layout for one of them is recorded
    /// as skipped, with the reason, and makes no call. A subset is judged as a run of only those labels would be: the
    /// answer is a permutation of its layouts, chance is computed for its size, and the result, at its own URL,
    /// records the run's labels as well (`JudgeResult.runLabels`). Otherwise the case at
    /// index `i` among the run's cases shows its layouts in `JudgePrompt.order(count:seed:caseIndex:)`'s order, each
    /// made canonical under its letter, with its plan from `planImages` when given (`JudgeResult.attachPlanImages`;
    /// each case records the plans it attached and the prompt as sent). `cases` limits the cases to those IDs; `nil`
    /// takes every one.
    ///
    /// Each call is counted in `ledger` (`CallAccounting.counted(in:)`). An answer that is not a permutation is an
    /// `answer` failure and counts zero correct. The status is that of `EvalRunner.run`: `canceled` when the task was
    /// canceled (the case in progress and the rest get no new result); `stoppedAtBudget` when the ledger refused a call
    /// (likewise); `stoppedAtLimit` when the judge's usage limit was reached (that case is recorded with the limit's
    /// failure, and every later one as not run); `completedWithErrors` when a case ended in a `transport` or `setup`
    /// failure; else `completed`. While the run is in progress the stored status is `nil`. Throws when the source
    /// cannot be read, `subset` names a label the run lacks, one twice or fewer than two, a profile is not in
    /// `playbook`, the labels judged are fewer than two or more than 26, a room cannot be prepared, the judge cannot be made, or a stored result is in the way as above.
    public static func make(
        from source: EvalRunStore, fixtures: FixtureCatalog, playbook: Playbook, judge: ModelDescriptor,
        ledger: BudgetLedger, seed: UInt64, cases: [String]? = nil, subset: [String]? = nil,
        planImages: (any PlanImageProviding)?, resume: Bool = false, commit: String? = nil,
        progress: (JudgeCaseResult) -> Void = { _ in }
    ) async throws -> JudgeResult {
        let info = try source.runInfo()
        let judgedSubset = try judgedSubset(subset, of: info)
        let labelIDs = judgedSubset ?? info.profileSet
        guard (2...26).contains(labelIDs.count) else {
            throw Failure(
                description: "The judge would label \(labelIDs.count) profiles (\(labelIDs.joined(separator: ", "))); "
                    + "it needs from 2 to 26.")
        }
        let labels = try labelIDs.map { id -> JudgePrompt.Label in
            guard id != RunInfo.noProfile else { return JudgePrompt.Label(profile: nil, noneID: RunInfo.noProfile) }
            guard let profile = playbook.profile(id: id) else {
                throw Failure(description: "The run was made under profile '\(id)', which the playbook does not hold.")
            }
            return JudgePrompt.Label(profile: profile, noneID: RunInfo.noProfile)
        }
        let attachPlanImages = planImages != nil
        let templateDigest = PromptRecord.digest(JudgePrompt.templateText)
        let url = resultURL(in: source, judge: judge.name, seed: seed, subset: judgedSubset)
        let stored = try storedResult(
            at: url, resume: resume, judge: judge.name, seed: seed, source: source, path: info.path,
            labels: labelIDs, templateDigest: templateDigest, attachPlanImages: attachPlanImages)
        let call = try JudgeCall(descriptor: judge, accounting: .counted(in: ledger))
        let wanted = cases.map(Set.init)
        let selected = info.cases.enumerated().filter { wanted?.contains($0.element.id) ?? true }
        var models = info.models
        let recorded = source.outcomes().filter { $0.path == info.path }
        for outcome in recorded where !models.contains(outcome.model) { models.append(outcome.model) }
        var latest: [String: CaseOutcome] = [:]
        for outcome in recorded {
            latest[Steering.LayoutReader.key(outcome.caseID, outcome.model, outcome.profileID ?? RunInfo.noProfile)] =
                outcome
        }
        // Every room before the first call, so nothing that can fail later costs a paid answer.
        var rooms: [String: PreparedRoom] = [:]
        for (_, evalCase) in selected where rooms[evalCase.room] == nil {
            rooms[evalCase.room] = try PreparedRoom(fixtures.room(evalCase.room))
        }

        // The stored cases that count are kept; the rest are asked again.
        var results: [String: JudgeCaseResult] = [:]
        for result in stored?.cases ?? [] where result.counts { results[result.key] = result }
        var digests = stored?.prompt.caseDigests ?? [:]
        let caseOrder = Dictionary(
            info.cases.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let modelOrder = Dictionary(
            models.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let steering = EvalRunStore(root: steeringDirectory(of: source))
        try FileManager.default.createDirectory(at: steering.root, withIntermediateDirectories: true)

        /// Writes what there is so far, in the order of the run's cases and then its models.
        func save(status: RunStatus?, text: (key: String, text: String)? = nil) throws {
            let record = PromptRecord(
                templateDigest: templateDigest, caseDigests: digests, commit: commit, recordedAt: Date())
            try steering.writePrompts(
                record, template: JudgePrompt.templateText, texts: text.map { [$0.key: $0.text] } ?? [:])
            let ordered = results.values.sorted {
                (caseOrder[$0.caseID] ?? Int.max, modelOrder[$0.model] ?? Int.max, $0.caseID, $0.model)
                    < (caseOrder[$1.caseID] ?? Int.max, modelOrder[$1.model] ?? Int.max, $1.caseID, $1.model)
            }
            let judged = JudgeResult(
                judge: judge.name, seed: seed, sourceRun: source.root.lastPathComponent, path: info.path,
                labels: labelIDs, runLabels: judgedSubset == nil ? nil : info.profileSet,
                attachPlanImages: attachPlanImages, prompt: record, status: status, cases: ordered)
            try ContractCoding.encoder.encode(judged).write(to: url, options: .atomic)
        }
        func keep(_ result: JudgeCaseResult, text: (key: String, text: String)? = nil) throws {
            results[result.key] = result
            try save(status: nil, text: text)
            progress(result)
        }

        var status = RunStatus.completed
        var limitMessage: String?
        cases: for (caseIndex, evalCase) in selected {
            for model in models {
                if Task.isCancelled {
                    status = .canceled
                    break cases
                }
                var result = JudgeCaseResult(caseID: evalCase.id, model: model, caseIndex: caseIndex)
                if results[result.key] != nil { continue }
                if let limitMessage {
                    result.record = GenerationRecord(
                        model: judge.name, path: JudgeCall.path, startedAt: Date(), latencySeconds: 0,
                        failure: GenerationRecord.Failure(
                            kind: .limit,
                            message: "This case was not judged: the judge reached its usage limit earlier in this "
                                + "run (\(limitMessage)).", beforeModelCall: true))
                    try keep(result)
                    continue
                }
                guard let prepared = rooms[evalCase.room] else { continue }
                var layouts: [Layout] = []
                var missing: [String] = []
                for label in labelIDs {
                    let outcome = latest[Steering.LayoutReader.key(evalCase.id, model, label)]
                    guard let outcome else {
                        missing.append("\(label) (no outcome)")
                        continue
                    }
                    guard outcome.generated, outcome.hardValid else {
                        missing.append("\(label) (\(outcome.generated ? "invalid layout" : "no layout"))")
                        continue
                    }
                    do {
                        let data = try Data(contentsOf: source.layoutURL(for: outcome))
                        layouts.append(
                            try ContractCoding.decoder.decode(Layout.self, from: data).validated(in: prepared.room))
                    } catch {
                        missing.append("\(label) (layout unreadable: \(Steering.describe(error)))")
                    }
                }
                guard missing.isEmpty else {
                    result.skipped =
                        "\(JudgeCaseResult.skippedPrefix) no valid layout for \(missing.joined(separator: ", ")); "
                        + "the judge needs one for each of the \(labelIDs.count) "
                        + (judgedSubset == nil ? "profiles of the run." : "profiles judged.")
                    try keep(result)
                    continue
                }

                let order = JudgePrompt.order(count: labelIDs.count, seed: seed, caseIndex: caseIndex)
                let letters = JudgePrompt.letters(labelIDs.count)
                let shown = letters.indices.map {
                    (letter: letters[$0], layout: JudgePrompt.canonical(layouts[order[$0]], letter: letters[$0]))
                }
                let prompt = JudgePrompt.prompt(
                    room: prepared.room, brief: evalCase.brief, layouts: shown, labels: labels)
                let plans =
                    planImages.map { images in
                        shown.compactMap { images.png(room: prepared.room, layout: $0.layout) }
                    } ?? []
                result.order = order.map { labelIDs[$0] }

                let asked = await call.ask(prompt, letters: letters, labels: labelIDs, plans: plans)
                if asked.refused != nil {
                    status = .stoppedAtBudget
                    break cases
                }
                if Task.isCancelled {
                    status = .canceled
                    break cases
                }
                // The prompt as sent, recorded only for a case that was asked.
                let key = JudgeCaseResult.promptKey(caseID: evalCase.id, model: model)
                let text = "=== instructions ===\n\(prompt.instructions)\n=== prompt ===\n\(asked.sentPrompt)\n"
                digests[key] = PromptRecord.digest(text)
                result.record = asked.record
                result.plansAttached = asked.plansAttached
                if let failure = asked.record.failure, failure.kind == .limit {
                    limitMessage = failure.message
                    status = .stoppedAtLimit
                }
                if let answer = asked.answer {
                    result.answer = answer
                    let byLetter = Dictionary(
                        answer.assignments.map {
                            (
                                $0.layout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                $0.profile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            )
                        }, uniquingKeysWith: { first, _ in first })
                    result.correct =
                        letters.indices.filter {
                            byLetter[letters[$0].lowercased()] == labelIDs[order[$0]].lowercased()
                        }.count
                }
                try keep(result, text: (key, text))
            }
        }
        if status == .completed, results.values.contains(where: { $0.transportFailed || $0.setupFailed }) {
            status = .completedWithErrors
        }
        try save(status: status)
        // As stored, so a caller reads what a later reader of the file will.
        return try load(url)
    }

    /// The stored result at `url` a run may resume, `nil` when there is none; throws when one is there and `resume`
    /// is false, or when it was made of another run, path, labels, prompt template or plan-image setting.
    private static func storedResult(
        at url: URL, resume: Bool, judge: String, seed: UInt64, source: EvalRunStore, path: String, labels: [String],
        templateDigest: String, attachPlanImages: Bool
    ) throws -> JudgeResult? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let name = "steering/\(url.lastPathComponent)"
        guard resume else {
            throw Failure(
                description: "\(name) already holds a result of \(judge) with seed \(seed). Pass --resume to keep its "
                    + "judged cases and ask only the rest, or use another --seed.")
        }
        let stored: JudgeResult
        do {
            stored = try load(url)
        } catch {
            throw Failure(description: "\(name) cannot be read, so it cannot be resumed: \(Steering.describe(error))")
        }
        var differences: [String] = []
        if stored.judge != judge || stored.seed != seed { differences.append("the judge or seed") }
        if stored.sourceRun != source.root.lastPathComponent || stored.path != path { differences.append("the run") }
        if stored.labels != labels { differences.append("the labels") }
        if stored.prompt.templateDigest != templateDigest { differences.append("the prompt template") }
        if stored.attachPlanImages != attachPlanImages { differences.append("the plan-image setting") }
        guard differences.isEmpty else {
            throw Failure(
                description: "\(name) cannot be resumed: it differs from this run in "
                    + "\(differences.joined(separator: ", ")). Use another --seed.")
        }
        return stored
    }

    /// The result written at `url`.
    public static func load(_ url: URL) throws -> JudgeResult {
        try ContractCoding.decoder.decode(JudgeResult.self, from: Data(contentsOf: url))
    }
}

/// What the judge made of one case and model.
public struct JudgeCaseResult: Codable, Sendable, Equatable {
    /// The start of `skipped`.
    public static let skippedPrefix = "Skipped:"

    public var caseID: String
    /// The planner model whose layouts were judged.
    public var model: String
    /// The case's index among the run's cases, which seeds its order.
    public var caseIndex: Int
    /// The label of the layout shown under each letter, in letter order; empty when the case was not shown.
    public var order: [String]
    /// The judge's answer, when it decoded and was a permutation.
    public var answer: JudgeAnswer?
    /// How many layouts the answer assigned to the label they were made under; 0 without an answer.
    public var correct: Int
    /// The call's record; `nil` when the case was skipped.
    public var record: GenerationRecord?
    /// How many plans the call attached: every layout's, or 0 (no plan images asked for, a judge that cannot see, or
    /// a plan that would not render); `nil` when no call was made.
    public var plansAttached: Int?
    /// Why the case made no call, starting with `skippedPrefix`: a profile without a valid layout. A skipped case is no
    /// error and counts in no figure.
    public var skipped: String?

    public init(
        caseID: String, model: String, caseIndex: Int, order: [String] = [], answer: JudgeAnswer? = nil,
        correct: Int = 0, record: GenerationRecord? = nil, plansAttached: Int? = nil, skipped: String? = nil
    ) {
        self.caseID = caseID
        self.model = model
        self.caseIndex = caseIndex
        self.order = order
        self.answer = answer
        self.correct = correct
        self.record = record
        self.plansAttached = plansAttached
        self.skipped = skipped
    }

    /// The key of the case's prompt in the result's `PromptRecord`: `<case>--<model>`, the model's name made safe for
    /// a path as `CaseOutcome.fileStem` makes it.
    public static func promptKey(caseID: String, model: String) -> String {
        let safe = String(model.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
        return "\(caseID)--\(safe)"
    }

    /// What identifies a case result within a judge result: its case and planner model.
    public var key: String { "\(caseID)|\(model)" }

    public var transportFailed: Bool { record?.failure?.kind == .transport }
    public var setupFailed: Bool { record?.failure?.kind == .setup }
    public var limitStopped: Bool { record?.failure?.kind == .limit }

    /// Whether the case counts in the judge's figures: a call the judge answered, well or not, or ran to the time
    /// limit. A skipped case, and a transport, setup or usage-limit failure, say nothing about the judge.
    public var counts: Bool {
        record != nil && skipped == nil && !transportFailed && !setupFailed && !limitStopped
    }
}

/// A blind judge's result over one profile run.
public struct JudgeResult: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    /// The judge model's registry name.
    public var judge: String
    public var seed: UInt64
    /// The profile run's directory name and path.
    public var sourceRun: String
    public var path: String
    /// The run's profiles, `none` for no profile, in order, or the subset of them judged: the labels the judge
    /// assigned.
    public var labels: [String]
    /// Every profile of the run, in order, when `labels` is a subset of them (`eval judge --profiles`); `nil` when the
    /// whole run was judged, and in a result written before subsets existed.
    public var runLabels: [String]?
    /// Whether plan images were asked for (`eval judge` without `--no-image`); each case's `plansAttached` says
    /// whether they were attached.
    public var attachPlanImages: Bool
    /// The prompt template's digest and each case's prompt's digest, by `JudgeCaseResult.promptKey`.
    public var prompt: PromptRecord
    /// How the last pass ended; `nil` while it is running, or when it ended before it could say.
    public var status: RunStatus?
    public var cases: [JudgeCaseResult]
    /// How many cases count (`JudgeCaseResult.counts`).
    public var judged: Int
    /// The correct labels over the counted cases.
    public var correct: Int
    /// The number correct expected by chance over the counted cases.
    public var expectedCorrect: Double
    /// The chance of at least `correct` correct by chance (`Steering.pValue`).
    public var pValue: Double

    public init(
        schemaVersion: Int = 1, judge: String, seed: UInt64, sourceRun: String, path: String, labels: [String],
        runLabels: [String]? = nil, attachPlanImages: Bool, prompt: PromptRecord, status: RunStatus?,
        cases: [JudgeCaseResult]
    ) {
        self.schemaVersion = schemaVersion
        self.judge = judge
        self.seed = seed
        self.sourceRun = sourceRun
        self.path = path
        self.labels = labels
        self.runLabels = runLabels
        self.attachPlanImages = attachPlanImages
        self.prompt = prompt
        self.status = status
        self.cases = cases
        let counted = cases.filter(\.counts)
        judged = counted.count
        correct = counted.reduce(0) { $0 + $1.correct }
        expectedCorrect = Steering.chance(cases: counted.count, labels: labels.count).expected
        pValue = Steering.pValue(correct: correct, cases: counted.count, labels: labels.count)
    }

    /// For each label, in order, how many counted cases the judge labeled correctly where that label's layout was:
    /// where the correct labels came from.
    public var correctByLabel: [(label: String, correct: Int, of: Int)] {
        labels.map { label in
            var correct = 0
            var of = 0
            for result in cases where result.counts {
                guard let index = result.order.firstIndex(of: label) else { continue }
                of += 1
                let letter = JudgePrompt.letters(result.order.count)[index].lowercased()
                let named = result.answer?.assignments.first {
                    $0.layout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == letter
                }?.profile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if named == label.lowercased() { correct += 1 }
            }
            return (label, correct, of)
        }
    }
}
