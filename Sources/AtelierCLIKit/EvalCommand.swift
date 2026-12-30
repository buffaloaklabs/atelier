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
            Run.self, Report.self, Compare.self, ImportRatings.self, Summary.self, Repair.self, Critique.self,
            Judge.self, Steering.self, Solve.self, Resolve.self, Edits.self, Looks.self,
            RecordManual.self, Ledger.self,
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

                The design playbook's selection for each case's room type, with the owner's personal profile, goes \
                into every prompt unless --playbook off, which measures the planner without it (the prompt as before \
                the playbook). A resume keeps the run's own setting unless --playbook says otherwise. --profile runs \
                each case once per profile named (repeatable; 'none' for no profile), and --profiles all once under \
                each shipped profile and once under none; a profile needs the playbook. Each outcome is \
                scored under its profile and records its fit to it. A resume must use the playbook setting and the \
                profiles the run was started with.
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

        @Option(
            help: ArgumentHelp(
                "Whether the prompts carry the design playbook: on by default, and a resume keeps the run's setting.",
                valueName: "on|off"))
        var playbook: DesignCommand.PlaybookSwitch?

        @Option(
            name: .customLong("profile"),
            help: ArgumentHelp(
                "A design profile to run each case under, one call each; repeatable; 'none' for no profile.",
                valueName: "id"))
        var profileIDs: [String] = []

        @Option(
            name: .customLong("profiles"),
            help: ArgumentHelp(
                "'all': each case under each shipped profile and under none.", valueName: "all"))
        var allProfiles: String?

        @Flag(
            help: ArgumentHelp(
                "Ask the model to propose window coverings for each case's windows and glazed doors; "
                    + "a resume keeps the run's setting."))
        var coverings = false

        @Flag(
            help: ArgumentHelp(
                "Say in the prompts what each case's room looks like, from the finishes, built-ins' included, and "
                    + "window coverings it records; a room that records none has the same prompt. "
                    + "A resume keeps the run's setting."))
        var appearance = false

        @Flag(
            help: ArgumentHelp(
                "Ask the model to propose wall and floor finishes, which turns on --appearance too; "
                    + "a resume keeps the run's setting."))
        var finishes = false

        public init() {}

        public func validate() throws {
            if let allProfiles, allProfiles != "all" {
                throw ArgumentParser.ValidationError("--profiles takes 'all', not '\(allProfiles)'.")
            }
            if allProfiles != nil && !profileIDs.isEmpty {
                throw ArgumentParser.ValidationError("Give --profile or --profiles all, not both.")
            }
            if Set(profileIDs).count != profileIDs.count {
                throw ArgumentParser.ValidationError("--profile names a profile more than once.")
            }
            if Set(modelNames).count != modelNames.count {
                throw ArgumentParser.ValidationError("--models names a model more than once.")
            }
            if playbook == .off && (allProfiles != nil || profileIDs.contains { $0 != RunInfo.noProfile }) {
                throw ArgumentParser.ValidationError("A profile is read from the playbook, so it needs --playbook on.")
            }
        }

        /// The names in `models`, in the order given.
        private var modelNames: [String] {
            models.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }

        /// The playbook setting a run uses: `--playbook` when given, else the resumed run's own setting, else on.
        func playbookSetting(resuming previous: RunInfo?) -> DesignCommand.PlaybookSwitch {
            if let playbook { return playbook }
            if let previous { return previous.usesPlaybook ? .on : .off }
            return .on
        }

        /// The coverings setting a run uses: `--coverings` when given, else the resumed run's own setting, else false.
        func coveringsSetting(resuming previous: RunInfo?) -> Bool {
            if coverings { return true }
            if let previous { return previous.usesCoverings }
            return false
        }

        /// The appearance setting a run uses: `--appearance` when given, else the resumed run's own setting, else false.
        /// `EvalRunner` turns it on for a run asked for finishes.
        func appearanceSetting(resuming previous: RunInfo?) -> Bool {
            appearance || previous?.usesAppearance == true
        }

        /// The finishes setting a run uses: `--finishes` when given, else the resumed run's own setting, else false.
        func finishesSetting(resuming previous: RunInfo?) -> Bool {
            finishes || previous?.usesFinishes == true
        }

        /// The playbook with the owner's override and personal profile when `setting` is on, else `nil`, and the
        /// profile each case is run under (`nil` for none); exit 2 when the playbook cannot be loaded, a profile is not
        /// in it, or a profile is asked for with the playbook off.
        func profiles(
            _ environment: CommandEnvironment, console: Console, setting: DesignCommand.PlaybookSwitch
        ) throws -> (playbook: Playbook?, profileIDs: [String?]) {
            guard setting == .on else {
                if allProfiles != nil || profileIDs.contains(where: { $0 != RunInfo.noProfile }) {
                    console.error("A profile is read from the playbook, but the resumed run was made without it.")
                    throw ExitCode(2)
                }
                return (nil, [nil])
            }
            let loaded: Playbook
            do throws(PlaybookError) {
                loaded = try PlaybookCommand.load(environment.variables)
            } catch {
                console.error("\(error.description) (--playbook off runs without it)")
                throw ExitCode(2)
            }
            let ids: [String?]
            if allProfiles != nil {
                ids = try DesignCommand.shippedProfileIDs(environment, console: console).map { $0 } + [nil]
            } else if !profileIDs.isEmpty {
                ids = profileIDs.map { $0 == RunInfo.noProfile ? nil : $0 }
            } else {
                ids = [nil]
            }
            for case let id? in ids where loaded.profile(id: id) == nil {
                console.error(
                    "No profile with ID '\(id)'; the profiles are \(loaded.profiles.map(\.id).joined(separator: ", "))."
                )
                throw ExitCode(2)
            }
            return (loaded, ids)
        }

        public func run() async throws {
            let status = try await runInterruptibly(console: .standard, signalNumber: SIGINT)
            let code = Self.exitCode(for: status)
            if code != .success { throw code }
        }

        /// `execute`, canceled on `signalNumber` and ended at once by a second one. Throws the exit status of a
        /// canceled run, so tests reach the same path as Ctrl-C with no process exit.
        func runInterruptibly(console: Console, signalNumber: Int32) async throws -> RunStatus {
            let status = try await Interrupt.cancelingOnSignal(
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
            if status == .canceled { throw Self.exitCode(for: status) }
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
            case .canceled: ExitCode(130)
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
            let names = modelNames
            guard !names.isEmpty else { throw ArgumentParser.ValidationError("--models names no model.") }
            let descriptors = try names.map(environment.descriptor)
            let store: EvalRunStore
            let previous: RunInfo?
            if let resume {
                store = EvalRunStore(root: URL(fileURLWithPath: resume))
                guard let info = try? store.runInfo() else {
                    throw ArgumentParser.ValidationError("\(resume) is not an eval run directory (it has no run.json).")
                }
                previous = info
            } else {
                store = try EvalRunStore.newRun(in: environment.dataDirectory, name: name)
                previous = nil
            }
            let setting = playbookSetting(resuming: previous)
            let useCoverings = coveringsSetting(resuming: previous)
            let useAppearance = appearanceSetting(resuming: previous)
            let useFinishes = finishesSetting(resuming: previous)
            let (loadedPlaybook, runProfiles) = try profiles(environment, console: console, setting: setting)
            let ledger = try environment.ledger(cap: cap)
            if path == .intent,
                let warning = EvalRunner.debugSolverWarning(
                    instead: "`swift run --configuration release atelier eval run …` or `just eval-release run …`")
            {
                console.error(warning)
            }
            let profileNote =
                runProfiles == [nil] ? "" : " × \(runProfiles.count) profiles"
            let runner = EvalRunner(
                cases: selected, models: descriptors, fixtures: fixtures, store: store, ledger: ledger,
                attachPlanImage: !noImage, planImages: RenderedPlanImages(), planSVG: RenderedPlanSVG(),
                commit: SourceCommit.current(), allowPromptChange: allowPromptChange, path: path,
                playbook: loadedPlaybook, profileIDs: runProfiles, coverings: useCoverings,
                appearance: useAppearance, finishes: useFinishes)
            let askedNote = [
                ("coverings", runner.coverings), ("appearance", runner.appearance), ("finishes", runner.finishes),
            ]
            .filter(\.1).map { ", \($0.0) on" }.joined()
            console.output(
                "Running \(selected.count) cases × \(descriptors.count) models\(profileNote) on the \(path.rawValue) "
                    + "path, playbook \(setting.rawValue)\(askedNote), in \(store.root.path); ledger "
                    + "\(try await ledger.subscriptionCallsUsed) of \(ledger.cap.map(String.init) ?? "no cap") "
                    + "subscription calls used.")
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

        /// One outcome as a line: case, model, profile (when it has one), verdict, soft score, and what failed.
        static func line(_ outcome: CaseOutcome) -> String {
            var parts = [outcome.caseID, outcome.model]
            if let profileID = outcome.profileID { parts.append("profile \(profileID)") }
            if let reason = outcome.notCritiqued {
                parts.append(
                    "NOT CRITIQUED: \(reason.dropFirst(CritiquedRun.notCritiquedPrefix.count).drop { $0 == " " })")
                return parts.joined(separator: "  ")
            }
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

        /// A plain-text table of the summaries; a path other than `direct`, and a profile, follow the model's name.
        static func table(_ summaries: [ModelSummary]) -> [String] {
            summaries.map { summary in
                let qualifiers = [
                    summary.path == "direct" ? nil : summary.path, summary.profileID.map { "profile \($0)" },
                ]
                .compactMap { $0 }
                return [
                    qualifiers.isEmpty ? summary.model : "\(summary.model) (\(qualifiers.joined(separator: ", ")))",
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

        @Option(help: "Compare only the outcomes made under this profile; none for no profile.")
        var profile: String?

        public init() {}

        public func run() async throws {
            let first = try EvalCommand.store(before)
            let second = try EvalCommand.store(after)
            let firstRun = try? first.runInfo()
            let secondRun = try? second.runInfo()
            var outcomes = (first.outcomes(), second.outcomes())
            if let profile {
                for (store, info) in [(first, firstRun), (second, secondRun)]
                where !(info?.profileSet.contains(profile) ?? false) {
                    let error = RunPoolingError.profileNotRun(run: store.root.lastPathComponent, profile: profile)
                    throw ArgumentParser.ValidationError(error.description)
                }
                outcomes = (
                    outcomes.0.filter { $0.isMade(underProfile: profile) },
                    outcomes.1.filter { $0.isMade(underProfile: profile) }
                )
            }
            let report = RunComparison.compare(outcomes.0, outcomes.1, firstRun: firstRun, secondRun: secondRun)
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
                have different checks, are refused; runs that recorded no prompt pool only with each other. With \
                --profile, only the outcomes made under that profile are kept from each run, and runs that ran it \
                among different profile sets pool.
                """)

        @Argument(help: "The run directories.")
        var runDirectories: [String]

        @Option(help: "The Markdown file to write.")
        var output: String

        @Option(help: "Pool only the outcomes made under this profile; none for no profile.")
        var profile: String?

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
                pooled = try RunPooling.pool(stores, profile: profile)
            } catch {
                throw ArgumentParser.ValidationError(error.description)
            }
            let markdown = EvalSummaryDocument.markdown(
                runs: pooled.runs, summaries: EvalMetrics.summarize(pooled.outcomes), profile: profile)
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
                verdicts this build's rescoring changed, and the summary table. An outcome made under a design \
                profile is rescored and repaired under it, read from the playbook. The source run is not changed, and \
                no call is counted. Exits 0, or 2 on a usage or load error.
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
            // The playbook is read only when an outcome was made under a profile.
            var loadedPlaybook: Playbook?
            if info.profileSet.contains(where: { $0 != RunInfo.noProfile }) {
                do throws(PlaybookError) {
                    loadedPlaybook = try PlaybookCommand.load(environment.variables)
                } catch {
                    throw ArgumentParser.ValidationError(error.description)
                }
            }
            let destination = try EvalRunStore.newRun(in: environment.dataDirectory, name: runName)
            let result: RepairedRun.Result
            do {
                result = try RepairedRun.make(
                    from: source, into: destination, fixtures: fixtures, options: options, planSVG: RenderedPlanSVG(),
                    name: runName, playbook: loadedPlaybook)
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
                let key = "\(outcome.caseID)|\(outcome.model)|\(outcome.profileID ?? "")"
                if outcome.path == "direct" {
                    direct[key] = outcome
                    continue
                }
                guard let before = direct[key] else { continue }
                let profile = outcome.profileID.map { "  profile \($0)" } ?? ""
                var line = "\(outcome.caseID)  \(outcome.model)\(profile)  \(verdict(before)) → \(verdict(outcome))"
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

    /// `atelier eval critique <run-dir> --model <name> [--cases <glob,glob>] [--rounds <n>] [--name <name>]`.
    public struct Critique: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            abstract: "Critique a run's layouts made under each profile into a new run, choosing one per case.",
            discussion: """
                For each case and model of the run (its repaired outcomes when it is a run eval repair made), the \
                candidates are the latest valid layout of each design profile. The critic reviews each, revises them \
                through the validator (move, rotate or remove an item; a revision is kept only when the repaired \
                result is valid and keeps 95% of the candidate's score without deferrals), reviews again while it \
                proposed revisions, up to --rounds rounds, and chooses one. Each case is recorded on the path \
                critiqued with the chosen layout, scored under its profile, the choice's rationale and every round; \
                a case with fewer than two valid candidates is recorded as not critiqued, with the reason. Every \
                call is counted in the budget ledger. With --critic-adds a revision may also add an item, naming its \
                kind and zone, and run.json records criticAdds. When the run was made with --appearance or \
                --finishes, the critic is told what the room looks like too. Writes a new run directory under \
                ATELIER_DATA_DIR/evals; the \
                source run is not changed.

                Exits 0 when every case has a result, 2 on a usage or load error, 3 when the budget stopped the run, \
                4 when a case ended in a transport or setup failure (such as the critic not logged in), 5 when the \
                critic's usage limit stopped it (its \
                remaining cases are recorded as not critiqued), and 130 when interrupted.
                """)

        @Argument(help: "The run directory whose layouts to critique.")
        var runDirectory: String

        @Option(help: "The critic's name, such as claude-code:claude-opus-5-5.")
        var model: String

        @Option(
            help:
                "Which cases to critique: comma-separated globs over case IDs, such as 'living-rect--*,office-small--*'."
        )
        var cases = "*"

        @Option(help: "The most rounds of reviews, from 1 to 3.")
        var rounds: Int = CritiqueLoop.roundLimit

        @Option(help: "A name for the new run directory; defaults to the source's name followed by -critiqued.")
        var name: String?

        @Flag(help: "Do not attach each candidate's plan image to its review.")
        var noImage = false

        @Flag(help: "Let the critic also add an item by kind and zone, placed where the design rules find room.")
        var criticAdds = false

        @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
        var cap: Int?

        public init() {}

        public func validate() throws {
            guard (1...CritiqueLoop.roundLimit).contains(rounds) else {
                throw ArgumentParser.ValidationError("--rounds must be from 1 to \(CritiqueLoop.roundLimit).")
            }
        }

        public func run() async throws {
            let status = try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
            let code = Run.exitCode(for: status)
            if code != .success { throw code }
        }

        /// Critiques the run, printing one line per case and model, the summary table and where the report is;
        /// returns how the run ended.
        func execute(console: Console) async throws -> RunStatus {
            let environment = CommandEnvironment.current
            let source = try EvalCommand.store(runDirectory)
            let info = try source.runInfo()
            let fixtures = try environment.fixtures()
            let selected = info.cases.map(\.id).filter { Run.matches($0, cases: cases) }
            guard !selected.isEmpty else {
                throw ArgumentParser.ValidationError("No case of \(runDirectory) matches '\(cases)'.")
            }
            let critic = try environment.descriptor(model)
            let loadedPlaybook: Playbook
            do throws(PlaybookError) {
                loadedPlaybook = try PlaybookCommand.load(environment.variables)
            } catch {
                throw ArgumentParser.ValidationError(error.description)
            }
            let ledger = try environment.ledger(cap: cap)
            let runName = name ?? "\(info.name)-critiqued"
            let destination = try EvalRunStore.newRun(in: environment.dataDirectory, name: runName)
            console.output(
                "Critiquing \(selected.count) cases of \(source.root.lastPathComponent) with \(model) into "
                    + "\(destination.root.path); ledger \(try await ledger.subscriptionCallsUsed) of "
                    + "\(ledger.cap.map(String.init) ?? "no cap") subscription calls used.")
            do {
                _ = try await CritiquedRun.make(
                    from: source, into: destination, fixtures: fixtures, playbook: loadedPlaybook, critic: critic,
                    ledger: ledger, cases: selected, rounds: rounds,
                    addPlacer: criticAdds ? CritiqueCommand.addPlacer : nil, planSVG: RenderedPlanSVG(),
                    planImages: noImage ? nil : RenderedPlanImages(), commit: SourceCommit.current(), name: runName
                ) { outcome in
                    var line = Run.line(outcome)
                    if let chosen = outcome.report?.profileID ?? (outcome.generated ? RunInfo.noProfile : nil) {
                        line += "  chose \(chosen)"
                    }
                    console.output(line)
                }
            } catch {
                throw ArgumentParser.ValidationError(
                    "Could not critique \(source.root.path): \(String(describing: error))")
            }
            let status = try destination.runInfo().status ?? .completed
            console.output("")
            for line in Run.table(EvalMetrics.summarize(destination.outcomes())) { console.output(line) }
            console.output("")
            console.output("Status: \(status.rawValue).")
            console.output("Report: \(destination.reportURL.path)")
            return status
        }
    }

    /// `atelier eval judge <run-dir> --model <name> [--seed <n>] [--cases <glob,glob>] [--profiles <a,b,none>]…
    /// [--profiles-file <file>]`.
    public struct Judge: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            abstract: "Ask a blind judge which profile each of a run's layouts was made under.",
            discussion: """
                For each case and model of a profile run with a valid layout under every one of its profiles and \
                none, one call shows the judge those layouts, renamed so no ID, name, rationale or style names a \
                profile, in an order drawn from --seed, each as its plan and a placement table, and asks which \
                profile each was made under, as a permutation. An answer that is not a permutation counts zero \
                correct. A case missing a profile's layout is skipped with the reason. Every call is counted in the \
                budget ledger. Writes <run-dir>/steering/judge-<model>-<seed>.json after every case; eval steering --judge \
                reads it. A stored result is never discarded: when that file exists the command refuses unless \
                --resume is given, which keeps every judged case and asks only the rest, a failed case again.

                --profiles judges a subset of the run's profiles instead: each case shows only those layouts, the \
                answer must be a permutation of them, and chance is computed for their number. It is repeatable, \
                and --profiles-file names a file of subsets, one a line (Evals/steering/candidates.txt holds each \
                candidate profile with its nearest profile and none, decision 865); the subsets are judged one after \
                another, each into its own steering/judge-<model>-<seed>--<a>+<b>+<c>.json, the labels in the run's \
                order. A subset naming a profile the run lacks, or fewer than two, is a usage error before any call.

                Exits 0 when every case has a result, 2 on a usage or load error, 3 when the budget stopped the run, \
                4 when a case ended in a transport or setup failure (such as the judge not logged in), 5 when the \
                judge's usage limit stopped it (its remaining cases are recorded as not judged), and 130 when \
                interrupted.
                """)

        @Argument(help: "The profile run directory whose layouts to judge.")
        var runDirectory: String

        @Option(help: "The judge's name, such as claude-code:claude-opus-5-5.")
        var model: String

        @Option(help: "The seed the order of each case's layouts is drawn from.")
        var seed: UInt64 = 1

        @Option(
            help: "Which cases to judge: comma-separated globs over case IDs, such as 'living-rect--*,office-small--*'."
        )
        var cases = "*"

        @Option(
            help: ArgumentHelp(
                "A subset of the run's profiles to judge, comma-separated, such as 'art-deco,classical-symmetry,none'; "
                    + "repeatable.", valueName: "a,b,none"))
        var profiles: [String] = []

        @Option(help: "A file of subsets to judge, one a line as --profiles takes them; '#' starts a comment.")
        var profilesFile: String?

        @Flag(help: "Do not attach the layouts' plan images.")
        var noImage = false

        @Flag(help: "Keep the judged cases of this judge and seed's stored result and ask only the rest.")
        var resume = false

        @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
        var cap: Int?

        public init() {}

        public func run() async throws {
            let status = try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
            let code = Run.exitCode(for: status)
            if code != .success { throw code }
        }

        /// Judges the run, printing one line per case and model, the totals and where the result is; returns how the
        /// run ended.
        func execute(console: Console) async throws -> RunStatus {
            let environment = CommandEnvironment.current
            let source = try EvalCommand.store(runDirectory)
            let info = try source.runInfo()
            let fixtures = try environment.fixtures()
            let selected = info.cases.map(\.id).filter { Run.matches($0, cases: cases) }
            guard !selected.isEmpty else {
                throw ArgumentParser.ValidationError("No case of \(runDirectory) matches '\(cases)'.")
            }
            let judge = try environment.descriptor(model)
            let loadedPlaybook: Playbook
            do throws(PlaybookError) {
                loadedPlaybook = try PlaybookCommand.load(environment.variables)
            } catch {
                throw ArgumentParser.ValidationError(error.description)
            }
            // Every subset is checked, and every stored result in the way found, before the first call.
            let subsets = try judgedSubsets(of: info)
            do {
                for subset in subsets {
                    try JudgeRun.checkStoredResult(
                        in: source, judge: judge.name, seed: seed, subset: subset, attachPlanImages: !noImage,
                        resume: resume)
                }
            } catch let failure as JudgeRun.Failure {
                throw ArgumentParser.ValidationError(failure.description)
            }
            let ledger = try environment.ledger(cap: cap)
            var worst = RunStatus.completed
            for (index, subset) in subsets.enumerated() {
                let labels = subset ?? info.profileSet
                if index > 0 { console.output("") }
                console.output(
                    "Judging \(selected.count) cases of \(source.root.lastPathComponent) with \(model), seed \(seed)"
                        + (subset == nil ? "" : " on \(labels.joined(separator: ", "))") + "; ledger "
                        + "\(try await ledger.subscriptionCallsUsed) of \(ledger.cap.map(String.init) ?? "no cap") "
                        + "subscription calls used.")
                let result: JudgeResult
                do {
                    result = try await JudgeRun.make(
                        from: source, fixtures: fixtures, playbook: loadedPlaybook, judge: judge, ledger: ledger,
                        seed: seed, cases: selected, subset: subset, planImages: noImage ? nil : RenderedPlanImages(),
                        resume: resume, commit: SourceCommit.current()
                    ) { outcome in
                        console.output(Self.line(outcome, labels: labels.count))
                    }
                } catch let failure as JudgeRun.Failure {
                    throw ArgumentParser.ValidationError(failure.description)
                } catch {
                    throw ArgumentParser.ValidationError(
                        "Could not judge \(source.root.path): \(String(describing: error))")
                }
                console.output("")
                console.output(
                    "Correct: \(result.correct) of \(result.judged * result.labels.count) over \(result.judged) "
                        + "cases; expected by chance \(String(format: "%.2f", result.expectedCorrect)), p = "
                        + "\(String(format: "%.4f", result.pValue)).")
                let status = result.status ?? .completed
                console.output("Status: \(status.rawValue).")
                console.output(
                    "Result: \(JudgeRun.resultURL(in: source, judge: judge.name, seed: seed, subset: subset).path)")
                switch status {
                case .completed: continue
                case .completedWithErrors: worst = .completedWithErrors
                default:
                    // A budget stop, a usage limit or an interrupt ends every later subset too.
                    if index + 1 < subsets.count {
                        console.output("The \(subsets.count - index - 1) later subsets were not judged.")
                    }
                    return status
                }
            }
            return worst
        }

        /// The subsets to judge, from `--profiles` and `--profiles-file` in that order, each in the run's order and
        /// named once (`JudgeRun.judgedSubset`); `[nil]`, the whole run, when neither is given.
        func judgedSubsets(of info: RunInfo) throws -> [[String]?] {
            var requested = profiles.map { value in
                value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if let profilesFile {
                let text: String
                do {
                    text = try String(contentsOf: URL(fileURLWithPath: profilesFile), encoding: .utf8)
                } catch {
                    throw ArgumentParser.ValidationError(
                        "Could not read \(profilesFile): \(error.localizedDescription)")
                }
                let subsets = JudgeRun.subsets(fromFile: text)
                guard !subsets.isEmpty else {
                    throw ArgumentParser.ValidationError("\(profilesFile) names no subset.")
                }
                requested += subsets
            }
            guard !requested.isEmpty else { return [nil] }
            var subsets: [[String]?] = []
            for names in requested {
                let subset: [String]?
                do {
                    subset = try JudgeRun.judgedSubset(names, of: info)
                } catch let failure as JudgeRun.Failure {
                    throw ArgumentParser.ValidationError(failure.description)
                }
                if !subsets.contains(subset) { subsets.append(subset) }
            }
            return subsets
        }

        /// One case and model's line: how many it labeled correctly, or why it has no answer.
        static func line(_ result: JudgeCaseResult, labels: Int) -> String {
            let subject = "\(result.caseID)  \(result.model)"
            if let skipped = result.skipped { return "\(subject)  \(skipped)" }
            if let failure = result.record?.failure {
                return "\(subject)  \(failure.kind.rawValue): \(failure.message)"
            }
            return "\(subject)  \(result.correct) of \(labels) correct"
        }
    }

    /// `atelier eval steering <run-dir> [--noise <run-dir>] [--judge <file>]… [--output <file.md>]`.
    public struct Steering: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Measure whether a profile run's profiles steer its layouts, as Markdown tables.",
            discussion: """
                Per model: each profile's fit to its own targets against the same cases' no-profile layouts, each \
                profile's distance from the no-profile layouts against the noise between two no-profile samples \
                (this run's and --noise's), and each case's mean distance between its layouts; with --judge, each \
                blind judge's result against the exact chance level. Reads each case's latest valid layout per \
                profile on the run's own path; a case missing one is left out of that profile's figures and listed. \
                No model call. Prints the tables, or writes them to --output.
                """)

        @Argument(help: "The profile run directory.")
        var runDirectory: String

        @Option(help: "A run of the same cases with no profile, the second no-profile sample.")
        var noise: String?

        @Option(help: "A judge result (eval judge's steering/judge-<model>-<seed>.json); repeatable.")
        var judge: [String] = []

        @Option(help: "The Markdown file to write; printed when omitted.")
        var output: String?

        public init() {}

        public func run() throws {
            try execute(console: .standard)
        }

        func execute(console: Console) throws {
            let environment = CommandEnvironment.current
            let source = try EvalCommand.store(runDirectory)
            let noiseRun = try noise.map(EvalCommand.store)
            let fixtures = try environment.fixtures()
            let loadedPlaybook: Playbook
            do throws(PlaybookError) {
                loadedPlaybook = try PlaybookCommand.load(environment.variables)
            } catch {
                throw ArgumentParser.ValidationError(error.description)
            }
            let judges = try judge.map { path in
                do {
                    return try JudgeRun.load(URL(fileURLWithPath: path))
                } catch {
                    throw ArgumentParser.ValidationError("\(path) is not a judge result: \(error)")
                }
            }
            let report: SteeringReport
            do {
                report = try AtelierEvals.Steering.measure(
                    profileRun: source, noiseRun: noiseRun, playbook: loadedPlaybook, fixtures: fixtures)
            } catch {
                throw ArgumentParser.ValidationError("Could not measure \(source.root.path): \(error)")
            }
            let markdown = AtelierEvals.Steering.markdown(
                report, judges: judges, dataDirectory: environment.dataDirectory)
            guard let output else {
                console.output(markdown)
                return
            }
            let url = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(markdown.utf8).write(to: url, options: .atomic)
            console.output("Wrote \(url.path)")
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
                (just eval-release solve …), since a debug build's solves take about a third longer. Exits 0, or 2 on \
                a usage or load error. With --profile (repeatable) or --profiles all (every loaded profile, then no \
                profile), each case is solved within each profile, and one run is written per profile, its name the \
                run's name with the profile's ID (or none) appended; an unknown profile exits 2.
                """)

        @Option(
            help: "Which cases to solve: comma-separated globs over case IDs, such as 'living-rect--*,office-small--*'."
        )
        var cases = "*"

        @Option(help: "The seed for every random choice; the same seed gives the same layouts.")
        var seed: UInt64 = 1

        @Option(help: "A name for the run directory.")
        var name = SolverRun.path

        @Option(
            name: .customLong("profile"),
            help: ArgumentHelp("A design profile to solve within; repeatable, one run each.", valueName: "id"))
        var profileIDs: [String] = []

        @Option(
            name: .customLong("profiles"),
            help: ArgumentHelp("'all': one run per loaded profile, then one with no profile.", valueName: "all"))
        var allProfiles: String?

        /// The solver's options; every recorded run uses the defaults, and tests small ones.
        var options = SolverOptions()

        private enum CodingKeys: String, CodingKey {
            case cases, seed, name, profileIDs, allProfiles
        }

        public func validate() throws {
            if let allProfiles, allProfiles != "all" {
                throw ArgumentParser.ValidationError("--profiles takes 'all', not '\(allProfiles)'.")
            }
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
            let byProfile = !profileIDs.isEmpty || allProfiles != nil
            var errors = ""
            let profiles: [DesignProfile?]
            do {
                profiles = try SolveCommand.profiles(
                    ids: profileIDs, all: allProfiles != nil, variables: environment.variables, errors: &errors)
            } catch {
                throw ArgumentParser.ValidationError(errors.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let warning = EvalRunner.debugSolverWarning(instead: "`just eval-release solve …`") {
                console.error(warning)
            }
            for profile in profiles {
                let runName = byProfile ? "\(name)-\(profile?.id ?? "none")" : name
                let store = try EvalRunStore.newRun(in: environment.dataDirectory, name: runName)
                console.output(
                    "Solving \(selected.count) hand-written intents with seed \(seed)"
                        + (byProfile ? " within \(profile?.id ?? "no profile")" : "") + " in \(store.root.path).")
                do {
                    _ = try await SolverRun.make(
                        cases: selected, fixtures: fixtures, into: store, seed: seed, planSVG: RenderedPlanSVG(),
                        options: options, profile: profile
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
                and the source run is not changed. A run made with the playbook or profiles is refused. Run it from a release build (just eval-release resolve …), since a \
                debug build's solves take about a third longer. Exits 0, or 2 on a usage or load error.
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
            if let refusal = ResolvedRun.refusal(for: info) {
                throw ArgumentParser.ValidationError("\(runDirectory): \(refusal)")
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
                    + "calls, \(try await ledger.apiCallsUsed) API calls, \(try await ledger.onDeviceCallsUsed) on-device "
                    + "calls (\(ledger.url.path)).")
            guard verbose else { return }
            for entry in try await ledger.entries {
                print(
                    "\(entry.reservedAt.formatted(.iso8601))  \(entry.model)  \(entry.billing.rawValue)  "
                        + "\(entry.outcome.rawValue)\(entry.calls.map { "  ×\($0)" } ?? "")"
                        + "\(entry.note.map { "  \($0)" } ?? "")")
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
