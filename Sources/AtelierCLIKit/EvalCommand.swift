import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation
import Synchronization

/// `atelier eval`: run the eval cases against models and read the results (spec section 9).
public struct EvalCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "eval",
        abstract: "Run the eval cases against models, and report, compare and summarize runs.",
        discussion: """
            Runs live under ATELIER_DATA_DIR/evals (default ~/Library/Application Support/Atelier/evals), never in \
            the repo. Every model call is counted in ATELIER_DATA_DIR/evals/ledger.json, and subscription calls stop \
            at ATELIER_EVAL_CALL_CAP (default 100).
            """,
        subcommands: [
            Run.self, Report.self, Compare.self, ImportRatings.self, Summary.self, Repair.self, Solve.self,
            Resolve.self, RecordManual.self, Ledger.self,
        ]
    )

    public init() {}

    /// `atelier eval run`.
    public struct Run: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            abstract: "Run eval cases against models on the direct or intent path and write the HTML report.",
            discussion: """
                Exits 0 when every case and model has a result, 3 when the budget stopped the run, 4 when some \
                calls failed for transport or setup reasons, 5 when a model's usage limit stopped its part of the \
                run (its remaining cases are recorded as not run; --resume runs them after the limit resets, without \
                counting a retry), and 130 when interrupted. Ctrl-C terminates the CLIs of \
                the calls in flight, which stay counted but get no result, and ends the run; a second Ctrl-C quits at \
                once. --resume on the same run directory runs only what is missing and retries each transport \
                failure once. --path intent asks each model for a design intent in the relation vocabulary and has \
                the solver place it; a resume must use the path the run was started with.
                """
        )

        @Option(
            help: "Which cases to run: comma-separated globs over case IDs, such as 'living-rect--*,office-small--*'.")
        var cases = "*"

        @Option(help: "Comma-separated model names, such as claude-code:claude-opus-5-5,codex:gpt-6-astra.")
        var models: String

        @Option(help: "A name for the run directory.")
        var name = "run"

        @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
        var cap: Int?

        @Flag(help: "Do not attach the plan image to the prompts.")
        var noImage = false

        @Option(
            help: """
                How layouts are made: direct (the model places every item) or intent (the model states a design \
                intent and the solver places it).
                """)
        var path: EvalPath = .direct

        @Option(help: "Resume the run in this directory instead of starting a new one.")
        var resume: String?

        @Flag(
            help: """
                With --resume, go on although the prompt differs from the one the run recorded, or the run recorded \
                none; the run then records both prompts. It does not let a resume go on when a case's checks differ.
                """)
        var allowPromptChange = false

        public init() {}

        public func run() async throws {
            let status = try await runInterruptibly(console: .standard, signalNumber: SIGINT)
            let code = Self.exitCode(for: status)
            if code != .success { throw code }
        }

        /// `execute`, canceled on `signalNumber` and ended at once by a second one. Throws the exit status of a
        /// canceled run, so tests reach the same path as Ctrl-C with no process exit.
        func runInterruptibly(console: Console, signalNumber: Int32) async throws -> RunStatus {
            let status = try await Interrupt.cancellingOnSignal(
                signalNumber,
                onSignal: {
                    console.error(
                        "Interrupted: terminating the calls in flight and ending the run. Press Ctrl-C again to quit "
                            + "at once.")
                },
                onRepeat: {
                    console.error("Interrupted again: quitting.")
                    Interrupt.quit(status: 130)
                },
                { try await execute(console: console) })
            if status == .cancelled { throw Self.exitCode(for: status) }
            return status
        }

        /// Whether `id` matches one of the comma-separated globs in `cases`.
        static func matches(_ id: String, cases: String) -> Bool {
            cases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .contains { fnmatch($0, id, 0) == 0 }
        }

        /// The exit status for how a run ended.
        static func exitCode(for status: RunStatus) -> ExitCode {
            switch status {
            case .completed: .success
            case .stoppedAtBudget: ExitCode(3)
            case .completedWithErrors: ExitCode(4)
            case .stoppedAtLimit: ExitCode(5)
            case .cancelled: ExitCode(130)
            }
        }

        /// Runs the cases and prints one line per outcome, a summary table and where the report is.
        func execute(console: Console) async throws -> RunStatus {
            let environment = CommandEnvironment.current
            let fixtures = try environment.fixtures()
            let all = try EvalSuite.load(
                from: environment.evalsDirectory(fixtures: fixtures).appending(path: "cases"), fixtures: fixtures)
            let selected = all.filter { Self.matches($0.id, cases: cases) }
            guard !selected.isEmpty else {
                throw ArgumentParser.ValidationError("No eval case matches '\(cases)'.")
            }
            let names = models.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !names.isEmpty else { throw ArgumentParser.ValidationError("--models names no model.") }
            let descriptors = try names.map(environment.descriptor)
            let store: EvalRunStore
            if let resume {
                store = EvalRunStore(root: URL(fileURLWithPath: resume))
                guard (try? store.runInfo()) != nil else {
                    throw ArgumentParser.ValidationError("\(resume) is not an eval run directory (it has no run.json).")
                }
            } else {
                store = try EvalRunStore.newRun(in: environment.dataDirectory, name: name)
            }
            let ledger = try environment.ledger(cap: cap)
            if path == .intent,
                let warning = EvalRunner.debugSolverWarning(
                    instead: "`swift run --configuration release atelier eval run …` or `just eval-release run …`")
            {
                console.error(warning)
            }
            console.output(
                "Running \(selected.count) cases × \(descriptors.count) models on the \(path.rawValue) path in "
                    + "\(store.root.path); ledger "
                    + "\(try await ledger.subscriptionCallsUsed) of \(ledger.cap.map(String.init) ?? "no cap") "
                    + "subscription calls used.")
            let runner = EvalRunner(
                cases: selected, models: descriptors, fixtures: fixtures, store: store, ledger: ledger,
                attachPlanImage: !noImage, planImages: RenderedPlanImages(), planSVG: RenderedPlanSVG(),
                commit: SourceCommit.current(), allowPromptChange: allowPromptChange, path: path)
            let status: RunStatus
            let limitsReported = Mutex(Set<String>())
            do {
                status = try await runner.run { outcome in
                    // The vendor's message, with its reset time, is printed once per model.
                    if outcome.limitStopped, limitsReported.withLock({ $0.insert(outcome.model).inserted }) {
                        console.error(
                            "\(outcome.model) reached its usage limit: \(outcome.record.failure?.message ?? "")")
                        console.error(
                            "No further calls go to \(outcome.model) in this run. After the limit resets, "
                                + "--resume \(store.root.path) runs its remaining cases without counting a retry.")
                    }
                    console.output(Self.line(outcome))
                }
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            console.output("")
            for line in Self.table(EvalMetrics.summarize(store.outcomes())) { console.output(line) }
            console.output("")
            console.output("Status: \(status.rawValue).")
            console.output(
                "Ledger: \(try await ledger.subscriptionCallsUsed) of \(ledger.cap.map(String.init) ?? "no cap") "
                    + "subscription calls, \(try await ledger.privateCloudComputeCallsUsed) Private Cloud Compute "
                    + "calls.")
            console.output("Report: \(store.reportURL.path)")
            return status
        }

        /// One outcome as a line: case, model, verdict, soft score, and what failed.
        static func line(_ outcome: CaseOutcome) -> String {
            var parts = [outcome.caseID, outcome.model]
            if outcome.limitStopped {
                parts.append("NOT RUN: usage limit")
                return parts.joined(separator: "  ")
            }
            if let failure = outcome.record.failure {
                parts.append("ERROR \(failure.kind.rawValue): \(failure.message.prefix(300))")
                return parts.joined(separator: "  ")
            }
            parts.append(outcome.passed ? "PASS" : "FAIL")
            parts.append(outcome.softScore.map { String(format: "soft %.2f", $0) } ?? "soft —")
            if !outcome.hardFailuresByRule.isEmpty {
                parts.append(
                    "hard: "
                        + outcome.hardFailuresByRule.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }
                        .joined(separator: ", "))
            }
            if !outcome.missingZones.isEmpty {
                parts.append("missing zones: " + outcome.missingZones.joined(separator: ", "))
            }
            if !outcome.missingKinds.isEmpty {
                parts.append("missing kinds: " + outcome.missingKinds.joined(separator: ", "))
            }
            if !outcome.unzonedKinds.isEmpty {
                parts.append("in no zone: " + outcome.unzonedKinds.joined(separator: ", "))
            }
            if !outcome.missingFocalPoints.isEmpty {
                parts.append("missing focal points: " + outcome.missingFocalPoints.joined(separator: "; "))
            }
            if !outcome.missingRules.isEmpty {
                parts.append("expected rules not applied: " + outcome.missingRules.joined(separator: ", "))
            }
            parts.append(String(format: "%.0f s", outcome.record.latencySeconds))
            return parts.joined(separator: "  ")
        }

        /// A plain-text table of the summaries; a path other than `direct` follows the model's name.
        static func table(_ summaries: [ModelSummary]) -> [String] {
            summaries.map { summary in
                [
                    summary.path == "direct" ? summary.model : "\(summary.model) (\(summary.path))",
                    "passed \(EvalMetrics.rateText(summary.passed, of: summary.scored))",
                    "hard-valid \(EvalMetrics.rateText(summary.hardValid, of: summary.scored))",
                    "soft \(summary.meanSoftScore.map { String(format: "%.2f", $0) } ?? "—")",
                    "timeouts \(summary.timeouts)", "transport errors \(summary.transportErrors)",
                    "setup errors \(summary.setupErrors)", "usage limit \(summary.stoppedByLimit)",
                ].joined(separator: "  ")
            }
        }
    }

    /// `atelier eval report <run-dir>`.
    public struct Report: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Rewrite a run's report.html.")

        @Argument(help: "The run directory.")
        var runDirectory: String

        public init() {}

        public func run() async throws {
            let store = try EvalCommand.store(runDirectory)
            try store.writeReport()
            print(store.reportURL.path)
        }
    }

    /// `atelier eval compare <run-dir> <run-dir>`.
    public struct Compare: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Compare two runs over the cases they share, as Markdown.")

        @Argument(help: "The earlier run directory.")
        var before: String

        @Argument(help: "The later run directory.")
        var after: String

        public init() {}

        public func run() async throws {
            let first = try EvalCommand.store(before)
            let second = try EvalCommand.store(after)
            let report = RunComparison.compare(
                first.outcomes(), second.outcomes(), firstRun: try? first.runInfo(), secondRun: try? second.runInfo())
            print(report.markdown, terminator: "")
        }
    }

    /// `atelier eval import-ratings <run-dir> <ratings.json>`.
    public struct ImportRatings: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "import-ratings", abstract: "Import the ratings exported from a run's report.")

        @Argument(help: "The run directory.")
        var runDirectory: String

        @Argument(help: "The ratings file the report exported.")
        var ratings: String

        public init() {}

        public func run() async throws {
            let store = try EvalCommand.store(runDirectory)
            try Ratings.import(from: URL(fileURLWithPath: ratings), into: store)
            print("Imported \(try Ratings.load(from: store).count) ratings into \(store.ratingsURL.path)")
        }
    }

    /// `atelier eval summary <run-dir> [<run-dir>…] --output <file.md>`.
    public struct Summary: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Write a run's summary, or several runs' pooled, as Markdown, the start of a docs/evals/ record.",
            discussion: """
                Several runs are pooled: every sample counts. Runs whose latest prompts differ, or whose shared cases \
                have different checks, are refused; runs that recorded no prompt pool only with each other.
                """)

        @Argument(help: "The run directories.")
        var runDirectories: [String]

        @Option(help: "The Markdown file to write.")
        var output: String

        public init() {}

        public func validate() throws {
            guard !runDirectories.isEmpty else {
                throw ArgumentParser.ValidationError("Name at least one run directory.")
            }
        }

        public func run() async throws {
            let stores = try runDirectories.map(EvalCommand.store)
            let pooled: (runs: [RunInfo], outcomes: [CaseOutcome])
            do {
                pooled = try RunPooling.pool(stores)
            } catch {
                throw ArgumentParser.ValidationError(error.description)
            }
            let markdown = EvalSummaryDocument.markdown(
                runs: pooled.runs, summaries: EvalMetrics.summarize(pooled.outcomes))
            let url = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(markdown.utf8).write(to: url, options: .atomic)
            print("Wrote \(url.path)")
        }
    }

    /// `atelier eval repair <run-dir> [--name <name>]`.
    public struct Repair: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Repair a run's recorded layouts into a new run, with no model call.",
            discussion: """
                Writes a new run directory under ATELIER_DATA_DIR/evals holding, for each recorded outcome, the layout \
                rescored by this build (path direct) and repaired (path direct-repaired), each judged against the case \
                as the source run recorded it. Prints each case and model's verdict before and after repair, the \
                verdicts this build's rescoring changed, and the summary table. The source run is not changed, and no \
                call is counted. Exits 0, or 2 on a usage or load error.
                """)

        @Argument(help: "The run directory whose layouts to repair.")
        var runDirectory: String

        @Option(help: "A name for the new run directory; defaults to the source's name followed by -repaired.")
        var name: String?

        public init() {}

        public func run() throws {
            try execute(console: .standard)
        }

        /// The standard options, judging one candidate per processor, since the run's repairs are made one after another.
        var options: RepairOptions {
            RepairOptions(batchSize: max(ProcessInfo.processInfo.activeProcessorCount, 1))
        }

        func execute(console: Console) throws {
            let environment = CommandEnvironment.current
            let source = try EvalCommand.store(runDirectory)
            let fixtures = try environment.fixtures()
            let info = try source.runInfo()
            let runName = name ?? "\(info.name)-repaired"
            let destination = try EvalRunStore.newRun(in: environment.dataDirectory, name: runName)
            let result: RepairedRun.Result
            do {
                result = try RepairedRun.make(
                    from: source, into: destination, fixtures: fixtures, options: options, planSVG: RenderedPlanSVG(),
                    name: runName)
            } catch {
                throw ArgumentParser.ValidationError(
                    "Could not repair \(source.root.path): \(String(describing: error))")
            }
            console.output("Repaired \(source.root.lastPathComponent) into \(destination.root.path).")
            for line in Self.lines(result.outcomes) { console.output(line) }
            console.output("")
            if result.verdictChanges.isEmpty {
                console.output("Verdicts that changed on rescoring: none.")
            } else {
                console.output("Verdicts that changed on rescoring (\(result.verdictChanges.count)):")
                for change in result.verdictChanges {
                    console.output(
                        "  \(change.caseID)  \(change.model)  recorded \(change.recorded) → \(change.rescored)")
                }
            }
            console.output("")
            for line in Run.table(EvalMetrics.summarize(result.outcomes)) { console.output(line) }
            console.output("Report: \(destination.reportURL.path)")
        }

        /// One line per case and model: the rescored verdict, the repaired one, and what repair did.
        static func lines(_ outcomes: [CaseOutcome]) -> [String] {
            var direct: [String: CaseOutcome] = [:]
            var lines: [String] = []
            for outcome in outcomes {
                let key = "\(outcome.caseID)|\(outcome.model)"
                if outcome.path == "direct" {
                    direct[key] = outcome
                    continue
                }
                guard let before = direct[key] else { continue }
                var line = "\(outcome.caseID)  \(outcome.model)  \(verdict(before)) → \(verdict(outcome))"
                if let repair = outcome.repair {
                    if let rejection = repair.rejection {
                        line += "  rejected: \(rejection.prefix(200))"
                    } else {
                        line +=
                            "  moved \(repair.itemsMoved), turned \(repair.itemsSnapped), "
                            + "\(Length.feetAndInches(repair.totalDisplacement))"
                        if !repair.softLosses.isEmpty {
                            line += ", lowered " + repair.softLosses.joined(separator: "; ")
                        }
                    }
                }
                lines.append(line)
            }
            return lines
        }

        private static func verdict(_ outcome: CaseOutcome) -> String {
            outcome.passed ? "PASS" : "FAIL (\(RepairedRun.verdict(of: outcome)))"
        }
    }

    /// `atelier eval solve [--cases <glob,glob>] [--seed <n>] [--name <name>]`.
    public struct Solve: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Solve the cases' hand-written intents into a new run, with no model call.",
            discussion: """
                The control for the intent path: each case's hand-written intent goes through the solver with the \
                case's kept items, and the best layout is scored and recorded under model none on the path \
                solver-hand-intent, its solve time as its latency. Writes a new run directory under \
                ATELIER_DATA_DIR/evals; no call is made or counted. Run it from a release build \
                (just eval-release solve …), since a debug build solves about twenty times slower. Exits 0, or 2 on \
                a usage or load error.
                """)

        @Option(
            help: "Which cases to solve: comma-separated globs over case IDs, such as 'living-rect--*,office-small--*'."
        )
        var cases = "*"

        @Option(help: "The seed for every random choice; the same seed gives the same layouts.")
        var seed: UInt64 = 1

        @Option(help: "A name for the run directory.")
        var name = SolverRun.path

        /// The solver's options; every recorded run uses the defaults, and tests small ones.
        var options = SolverOptions()

        private enum CodingKeys: String, CodingKey {
            case cases, seed, name
        }

        public init() {}

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            let environment = CommandEnvironment.current
            let fixtures = try environment.fixtures()
            let all = try EvalSuite.load(
                from: environment.evalsDirectory(fixtures: fixtures).appending(path: "cases"), fixtures: fixtures)
            let selected = all.filter { Run.matches($0.id, cases: cases) }
            guard !selected.isEmpty else {
                throw ArgumentParser.ValidationError("No eval case matches '\(cases)'.")
            }
            if let warning = EvalRunner.debugSolverWarning(instead: "`just eval-release solve …`") {
                console.error(warning)
            }
            let store = try EvalRunStore.newRun(in: environment.dataDirectory, name: name)
            console.output("Solving \(selected.count) hand-written intents with seed \(seed) in \(store.root.path).")
            do {
                _ = try await SolverRun.make(
                    cases: selected, fixtures: fixtures, into: store, seed: seed, planSVG: RenderedPlanSVG(),
                    options: options
                ) { outcome in
                    var line = Run.line(outcome)
                    if let seconds = outcome.record.solverSeconds, outcome.record.failure != nil {
                        line += String(format: "  %.1f s", seconds)
                    }
                    console.output(line)
                }
            } catch {
                throw ArgumentParser.ValidationError("Could not solve the intents: \(String(describing: error))")
            }
            console.output("")
            for line in Run.table(EvalMetrics.summarize(store.outcomes())) { console.output(line) }
            console.output("Report: \(store.reportURL.path)")
        }
    }

    /// `atelier eval resolve <run-dir> [--name <name>] [--seed <n>]`.
    public struct Resolve: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Convert and solve an intent run's recorded answers again with this build, with no model call.",
            discussion: """
                Writes a new run directory under ATELIER_DATA_DIR/evals on the path intent-resolved: each recorded \
                answer of the source run (an intent-path run) converted for its case as the source recorded it, \
                solved with the case's kept items and the default options, scored and judged. Each outcome keeps the \
                original call's record (model, latency, tokens) with the new solver time. No call is made or counted, \
                and the source run is not changed. Run it from a release build (just eval-release resolve …), since a \
                debug build solves about twenty times slower. Exits 0, or 2 on a usage or load error.
                """)

        @Argument(help: "The intent-path run directory whose answers to solve again.")
        var runDirectory: String

        @Option(
            help:
                "A name for the new run directory; defaults to the source's name, without its timestamp, then -resolved."
        )
        var name: String?

        @Option(help: "The seed for every random choice; the same seed gives the same layouts.")
        var seed: UInt64 = 1

        /// The solver's options; every recorded run uses the defaults, and tests small ones.
        var options = SolverOptions()

        private enum CodingKeys: String, CodingKey {
            case runDirectory, name, seed
        }

        public init() {}

        public func run() async throws {
            try await execute(console: .standard)
        }

        /// The new run's default name: the source's, without the timestamp its directory name starts with (the new
        /// directory gets its own), followed by `-resolved`.
        static func defaultName(source: String) -> String {
            let stamp = /^\d{8}-\d{6}-/
            return source.replacing(stamp, with: "", maxReplacements: 1) + "-resolved"
        }

        func execute(console: Console) async throws {
            let environment = CommandEnvironment.current
            let source = try EvalCommand.store(runDirectory)
            let fixtures = try environment.fixtures()
            let info = try source.runInfo()
            guard info.path == EvalPath.intent.rawValue else {
                throw ArgumentParser.ValidationError(
                    "\(runDirectory) is on the \(info.path) path; eval resolve takes an intent-path run.")
            }
            if let warning = EvalRunner.debugSolverWarning(instead: "`just eval-release resolve …`") {
                console.error(warning)
            }
            let destination = try EvalRunStore.newRun(
                in: environment.dataDirectory, name: name ?? Self.defaultName(source: info.name))
            console.output(
                "Solving \(source.root.lastPathComponent)'s recorded intents again into \(destination.root.path).")
            do {
                _ = try await ResolvedRun.make(
                    from: source, into: destination, fixtures: fixtures, seed: seed, options: options,
                    planSVG: RenderedPlanSVG()
                ) { outcome in
                    var line = Run.line(outcome)
                    if let seconds = outcome.record.solverSeconds {
                        line += String(format: "  solver %.1f s", seconds)
                    }
                    console.output(line)
                }
            } catch {
                throw ArgumentParser.ValidationError(
                    "Could not solve \(source.root.path) again: \(String(describing: error))")
            }
            console.output("")
            for line in Run.table(EvalMetrics.summarize(destination.outcomes())) { console.output(line) }
            console.output("Report: \(destination.reportURL.path)")
        }
    }

    /// `atelier eval record-manual`.
    public struct RecordManual: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "record-manual",
            abstract: "Count in the ledger a model call made by hand, outside the runner.",
            discussion: "The call is counted even past the cap, since it has already been made."
        )

        @Option(help: "The model's name, such as codex:gpt-6-astra; its billing comes from the registry.")
        var model: String

        @Option(help: "Why and how the call was made.")
        var note: String

        @Option(help: "When the call was made, in ISO 8601; defaults to now.")
        var date: String?

        public init() {}

        public func run() async throws {
            try await run(console: .standard)
        }

        func run(console: Console) async throws {
            let environment = CommandEnvironment.current
            let descriptor = try environment.descriptor(model)
            var when = Date()
            if let date {
                guard let parsed = try? Date(date, strategy: .iso8601) else {
                    throw ArgumentParser.ValidationError("--date must be ISO 8601, such as 2026-09-28T04:30:00Z.")
                }
                when = parsed
            }
            let ledger = try environment.ledger(cap: nil)
            try await ledger.recordManual(model: model, billing: descriptor.billing, note: note, at: when)
            console.output(
                "Recorded. Ledger: \(try await ledger.subscriptionCallsUsed) subscription calls, "
                    + "\(try await ledger.privateCloudComputeCallsUsed) Private Cloud Compute calls, "
                    + "\(try await ledger.apiCallsUsed) API calls.")
        }
    }

    /// `atelier eval ledger`.
    public struct Ledger: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Print the budget ledger's counts, and each call with --verbose.")

        @Flag(help: "List every counted call.")
        var verbose = false

        public init() {}

        public func run() async throws {
            let ledger = try CommandEnvironment.current.ledger(cap: nil)
            print(
                "\(try await ledger.subscriptionCallsUsed) of \(ledger.cap.map(String.init) ?? "no cap") "
                    + "subscription calls, \(try await ledger.privateCloudComputeCallsUsed) Private Cloud Compute "
                    + "calls, \(try await ledger.apiCallsUsed) API calls (\(ledger.url.path)).")
            guard verbose else { return }
            for entry in try await ledger.entries {
                print(
                    "\(entry.reservedAt.formatted(.iso8601))  \(entry.model)  \(entry.billing.rawValue)  "
                        + "\(entry.outcome.rawValue)\(entry.note.map { "  \($0)" } ?? "")")
            }
        }
    }

    /// The run in `path`, which must hold a `run.json`.
    static func store(_ path: String) throws -> EvalRunStore {
        let store = EvalRunStore(root: URL(fileURLWithPath: path))
        guard (try? store.runInfo()) != nil else {
            throw ArgumentParser.ValidationError("\(path) is not an eval run directory (it has no run.json).")
        }
        return store
    }
}

extension EvalPath: ExpressibleByArgument {}
