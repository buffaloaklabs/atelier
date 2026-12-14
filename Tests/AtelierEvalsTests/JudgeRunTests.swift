import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierEvals

/// `JudgeRun` over made-up profile runs, with a scripted judge. No real model is called.
struct JudgeRunTests {
    private let labels = ["japandi", "mid-century-modern", "none"]
    private let variants = ["japandi": "no-lamps", "mid-century-modern": "everything-on-one-side", "none": "good"]

    /// A profile run of `cases` under the three labels, by `models`, each layout valid, except the labels `skip`
    /// leaves out of `case-b`.
    private func run(
        in directory: URL, cases: [String] = ["case-a"], models: [String] = ["planner"], skip: [String] = []
    ) throws -> SteeringRunBuilder {
        let playbook = try shippedPlaybook()
        let run = try SteeringRunBuilder(
            in: directory, name: "profiles", cases: cases, labels: labels, models: models)
        for caseID in cases {
            for model in models {
                for label in labels where !(caseID == "case-b" && skip.contains(label)) {
                    try run.add(caseID, label, variant: variants[label] ?? "good", model: model, playbook: playbook)
                }
            }
        }
        return run
    }

    /// The answer that names every layout's label correctly for the case at `caseIndex` and `seed`, with the first
    /// `swapped` pair of letters exchanged.
    private func answer(seed: UInt64, caseIndex: Int, swapped: Bool = false, labels: [String]? = nil) -> String {
        let labels = labels ?? self.labels
        let order = JudgePrompt.order(count: labels.count, seed: seed, caseIndex: caseIndex)
        var named = order.map { labels[$0] }
        if swapped { named.swapAt(0, 1) }
        let letters = JudgePrompt.letters(labels.count)
        let assignments = zip(letters, named).map { #"{"layout": "\#($0)", "profile": "\#($1)"}"# }
        return #"{"assignments": [\#(assignments.joined(separator: ", "))], "rationale": "The floor gave it away."}"#
    }

    private func judge(
        _ run: SteeringRunBuilder, model: ScriptedLanguageModel, seed: UInt64 = 5, ledger: BudgetLedger? = nil,
        subset: [String]? = nil, planImages: (any PlanImageProviding)? = nil, resume: Bool = false
    ) async throws -> (result: JudgeResult, ledger: BudgetLedger) {
        let ledger = ledger ?? BudgetLedger(url: run.directory.appending(path: "judge-ledger.json"), cap: nil)
        let result = try await JudgeRun.make(
            from: run.store, fixtures: fixtures, playbook: try shippedPlaybook(),
            judge: descriptor("claude-code:judge", model: model), ledger: ledger, seed: seed, cases: nil,
            subset: subset, planImages: planImages, resume: resume)
        return (result, ledger)
    }

    @Test func aPermutationIsScored() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"])
        // Case 0 answered right throughout, case 1 with two labels exchanged.
        let model = ScriptedLanguageModel(responses: [
            answer(seed: 5, caseIndex: 0), answer(seed: 5, caseIndex: 1, swapped: true),
        ])
        let (result, _) = try await judge(run, model: model, planImages: RenderedPlanImages())
        #expect(result.status == .completed)
        #expect(result.labels == labels)
        #expect(result.cases.map(\.correct) == [3, 1])
        #expect(result.judged == 2 && result.correct == 4)
        #expect(abs(result.expectedCorrect - 2) < 1e-12)
        #expect(result.pValue == Steering.pValue(correct: 4, cases: 2, labels: 3))
        #expect(result.cases[0].order == JudgePrompt.order(count: 3, seed: 5, caseIndex: 0).map { labels[$0] })
        // One call per case, each with the three plans attached.
        #expect(model.requests.count == 2)
        #expect(model.requests.allSatisfy { $0.imageCount == 3 && $0.hasSchema })
        #expect(model.requests[0].prompt.contains("### Layout C"))
        // Written where the result says, and read back the same.
        let url = JudgeRun.resultURL(in: run.store, judge: "claude-code:judge", seed: 5)
        #expect(url.lastPathComponent == "judge-claude-code_judge-5.json")
        #expect(try JudgeRun.load(url) == result)
        // The prompt it was asked is recorded.
        #expect(result.prompt.templateDigest == PromptRecord.digest(JudgePrompt.templateText))
        let key = JudgeCaseResult.promptKey(caseID: "case-a", model: "planner")
        let digest = try #require(result.prompt.caseDigests[key])
        let steering = EvalRunStore(root: JudgeRun.steeringDirectory(of: run.store))
        let text = try String(contentsOf: steering.casePromptURL(caseID: key, digest: digest), encoding: .utf8)
        #expect(text.contains(model.requests[0].instructions))
        // What the judge was asked: the plans were asked for and all three attached, and the recorded prompt is the
        // one sent, image note and all.
        #expect(result.attachPlanImages)
        #expect(result.cases.allSatisfy { $0.plansAttached == 3 })
        #expect(text.contains(JudgePrompt.imageNote(letters: ["A", "B", "C"])))
        #expect(text.contains(model.requests[0].prompt))
        // Where the correct labels came from.
        let byLabel = result.correctByLabel
        #expect(byLabel.map(\.label) == labels && byLabel.allSatisfy { $0.of == 2 })
        #expect(byLabel.reduce(0) { $0 + $1.correct } == 4)
        let markdown = Steering.markdown(
            try Steering.measure(
                profileRun: run.store, noiseRun: nil, playbook: try shippedPlaybook(),
                fixtures: fixtures), judges: [result])
        #expect(markdown.contains("## Blind judge"))
        #expect(markdown.contains("| claude-code:judge | 5 | completed | 2 | 4 of 6 |"))
    }

    @Test func aNonPermutationScoresZeroAndIsAnAnswerFailure() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory)
        let twice = #"""
            {"assignments": [{"layout": "A", "profile": "none"}, {"layout": "B", "profile": "none"},
            {"layout": "C", "profile": "japandi"}], "rationale": "Two look plain."}
            """#
        let model = ScriptedLanguageModel(responses: [twice])
        let (result, ledger) = try await judge(run, model: model)
        let outcome = try #require(result.cases.first)
        #expect(outcome.answer == nil && outcome.correct == 0)
        #expect(outcome.record?.failure?.kind == .answer)
        #expect(outcome.record?.failure?.message.contains("more than once") == true)
        // It counts, with zero correct, and is no error of the run.
        #expect(outcome.counts)
        #expect(result.judged == 1 && result.correct == 0 && result.pValue == 1)
        #expect(result.status == .completed)
        #expect(try await ledger.entries.map(\.outcome) == [.succeeded])
    }

    @Test func everyJudgeCallIsInTheLedger() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"], models: ["planner-one", "planner-two"])
        let model = ScriptedLanguageModel { _ in .text(#"{"assignments": [], "rationale": ""}"#) }
        let (result, ledger) = try await judge(run, model: model)
        #expect(result.cases.count == 4)
        let entries = try await ledger.entries
        #expect(entries.count == model.requests.count && entries.count == 4)
        #expect(entries.allSatisfy { $0.model == "claude-code:judge" && $0.outcome == .succeeded })

        // A spent budget stops the run before the call it refused, and says so.
        let capped = BudgetLedger(url: directory.appending(path: "capped.json"), cap: 2)
        let stopped = try await judge(run, model: model, seed: 6, ledger: capped)
        #expect(stopped.result.status == .stoppedAtBudget)
        #expect(stopped.result.cases.count == 2)
        #expect(try await capped.subscriptionCallsUsed == 2)

        // A usage limit is released, ends the run, and records every later case as not judged.
        let limited = ScriptedLanguageModel { _ in .failure(UsageLimit()) }
        let limit = try await judge(
            run, model: limited, seed: 7,
            ledger: BudgetLedger(
                url: directory.appending(path: "limit.json"), cap: nil))
        #expect(limit.result.status == .stoppedAtLimit)
        #expect(limited.requests.count == 1)
        #expect(limit.result.cases.count == 4 && limit.result.cases.allSatisfy(\.limitStopped))
        #expect(limit.result.judged == 0)
        #expect(try await limit.ledger.entries.isEmpty)

        // A transport failure is counted as failed and ends the run with errors.
        let failing = ScriptedLanguageModel { _ in .failure(ModelFailure()) }
        let errors = try await judge(
            run, model: failing, seed: 8,
            ledger: BudgetLedger(
                url: directory.appending(path: "errors.json"), cap: nil))
        #expect(errors.result.status == .completedWithErrors)
        #expect(errors.result.judged == 0)
        #expect(try await errors.ledger.entries.map(\.outcome) == [.failed, .failed, .failed, .failed])
    }

    @Test func aCaseMissingALabelIsSkippedWithItsReason() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"], skip: ["mid-century-modern"])
        let model = ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 0)])
        let (result, ledger) = try await judge(run, model: model)
        #expect(model.requests.count == 1)
        #expect(try await ledger.entries.count == 1)
        let skipped = try #require(result.cases.last)
        #expect(skipped.caseID == "case-b" && skipped.record == nil && skipped.order.isEmpty)
        #expect(skipped.skipped?.hasPrefix(JudgeCaseResult.skippedPrefix) == true)
        #expect(skipped.skipped?.contains("mid-century-modern (no outcome)") == true)
        #expect(!skipped.counts)
        #expect(result.status == .completed)
        #expect(result.judged == 1 && result.correct == 3)
        let markdown = Steering.markdown(
            try Steering.measure(
                profileRun: run.store, noiseRun: nil, playbook: try shippedPlaybook(),
                fixtures: fixtures), judges: [result])
        #expect(markdown.contains("- case-b by planner: Skipped:"))
    }

    @Test func aCanceledJudgeRunEndsCanceledWithNoCall() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory)
        let model = ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 0)])
        let ledger = BudgetLedger(url: directory.appending(path: "judge-ledger.json"), cap: nil)
        let playbook = try shippedPlaybook()
        let store = run.store
        let result = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await JudgeRun.make(
                from: store, fixtures: fixtures, playbook: playbook, judge: descriptor("judge", model: model),
                ledger: ledger, seed: 5, cases: nil, planImages: nil)
        }.value
        #expect(result.status == .canceled && result.cases.isEmpty)
        #expect(model.requests.isEmpty)
        #expect(try await ledger.entries.isEmpty)
    }

    @Test func aStoredResultIsNeverDiscarded() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory)
        _ = try await judge(run, model: ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 0)]))
        let url = JudgeRun.resultURL(in: run.store, judge: "claude-code:judge", seed: 5)
        let before = try Data(contentsOf: url)
        // The same judge and seed again, without resume: refused before any call, the file as it was.
        let again = ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 0)])
        await #expect {
            _ = try await judge(run, model: again)
        } throws: { error in
            (error as? JudgeRun.Failure)?.description.contains("--resume") == true
        }
        #expect(again.requests.isEmpty)
        #expect(try Data(contentsOf: url) == before)
        // A resume under another plan-image setting is refused too: its cases were asked something else.
        await #expect(throws: JudgeRun.Failure.self) {
            _ = try await judge(run, model: again, planImages: RenderedPlanImages(), resume: true)
        }
        #expect(again.requests.isEmpty)
    }

    @Test func aResumeAsksOnlyTheCasesWithoutAResult() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"])
        let first = ScriptedLanguageModel { request in
            request.prompt.contains("Case case-b") ? .failure(ModelFailure()) : .text(answer(seed: 5, caseIndex: 0))
        }
        let (failed, _) = try await judge(run, model: first)
        #expect(failed.status == .completedWithErrors)
        #expect(failed.cases.map(\.transportFailed) == [false, true])

        let second = ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 1, swapped: true)])
        let (resumed, ledger) = try await judge(run, model: second, resume: true)
        // Only the failed case is asked again; the judged one is kept as stored.
        #expect(second.requests.count == 1)
        #expect(second.requests[0].prompt.contains("Case case-b"))
        // The first pass's two calls and the resume's one, in the same ledger.
        #expect(try await ledger.entries.count == 3)
        #expect(resumed.cases.first == failed.cases.first)
        #expect(resumed.cases.map(\.correct) == [3, 1])
        #expect(resumed.status == .completed && resumed.judged == 2 && resumed.correct == 4)
        // Both cases' prompts are on record.
        #expect(Set(resumed.prompt.caseDigests.keys) == ["case-a--planner", "case-b--planner"])
        #expect(resumed.prompt.caseDigests["case-a--planner"] == failed.prompt.caseDigests["case-a--planner"])

        // A third pass with nothing left to ask makes no call.
        let third = ScriptedLanguageModel(responses: [])
        let (done, _) = try await judge(run, model: third, resume: true)
        #expect(third.requests.isEmpty && done.cases == resumed.cases)
    }

    @Test func aStopPartWayKeepsWhatWasPaidFor() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"])
        let model = ScriptedLanguageModel(responses: [answer(seed: 5, caseIndex: 0), answer(seed: 5, caseIndex: 1)])
        let capped = BudgetLedger(url: directory.appending(path: "capped.json"), cap: 1)
        let (stopped, _) = try await judge(run, model: model, ledger: capped)
        #expect(stopped.status == .stoppedAtBudget)
        // The paid case is on disk, and only its prompt is recorded: the refused case was never asked.
        let url = JudgeRun.resultURL(in: run.store, judge: "claude-code:judge", seed: 5)
        let stored = try JudgeRun.load(url)
        #expect(stored.cases.map(\.caseID) == ["case-a"] && stored.cases[0].correct == 3)
        #expect(Array(stored.prompt.caseDigests.keys) == ["case-a--planner"])

        let (resumed, ledger) = try await judge(run, model: model, resume: true)
        #expect(model.requests.count == 2)
        #expect(try await ledger.entries.count == 1)
        #expect(resumed.status == .completed && resumed.cases.map(\.caseID) == ["case-a", "case-b"])
        #expect(resumed.correct == 6)
    }

    @Test func aSubsetIsJudgedAgainstItsOwnChanceIntoItsOwnFile() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory, cases: ["case-a", "case-b"])
        // Named out of the run's order: judged in the run's order.
        let pair = ["japandi", "none"]
        let model = ScriptedLanguageModel(responses: [
            answer(seed: 5, caseIndex: 0, labels: pair), answer(seed: 5, caseIndex: 1, swapped: true, labels: pair),
        ])
        let (result, _) = try await judge(run, model: model, subset: ["none", "japandi"])
        #expect(result.status == .completed)
        #expect(result.labels == pair && result.runLabels == labels)
        // Two layouts a call, and the answer a permutation of the two.
        #expect(model.requests.count == 2)
        #expect(model.requests.allSatisfy { $0.prompt.contains("### Layout B") && !$0.prompt.contains("### Layout C") })
        #expect(result.cases.allSatisfy { Set($0.order) == Set(pair) })
        #expect(result.cases.map(\.correct) == [2, 0])
        // Chance for two labels a case, not three.
        #expect(abs(result.expectedCorrect - 2) < 1e-12)
        #expect(result.pValue == Steering.pValue(correct: 2, cases: 2, labels: 2))
        #expect(result.pValue != Steering.pValue(correct: 2, cases: 2, labels: 3))
        // Its own file, named for the subset, and the whole run's untouched.
        let url = JudgeRun.resultURL(in: run.store, judge: "claude-code:judge", seed: 5, subset: pair)
        #expect(url.lastPathComponent == "judge-claude-code_judge-5--japandi+none.json")
        #expect(try JudgeRun.load(url) == result)
        let whole = JudgeRun.resultURL(in: run.store, judge: "claude-code:judge", seed: 5)
        #expect(!FileManager.default.fileExists(atPath: whole.path))

        // Another subset and the whole run, same judge and seed, each beside it.
        let other = ["mid-century-modern", "none"]
        let (second, _) = try await judge(
            run,
            model: ScriptedLanguageModel(responses: [
                answer(seed: 5, caseIndex: 0, labels: other), answer(seed: 5, caseIndex: 1, labels: other),
            ]), subset: other)
        #expect(second.labels == other && second.correct == 4)
        let (full, _) = try await judge(
            run,
            model: ScriptedLanguageModel(responses: [
                answer(seed: 5, caseIndex: 0), answer(seed: 5, caseIndex: 1),
            ]))
        #expect(full.labels == labels && full.runLabels == nil)
        #expect(try JudgeRun.load(url) == result)
        // A whole-run result is written as before subsets: no runLabels key.
        #expect(!(try String(contentsOf: whole, encoding: .utf8)).contains("runLabels"))

        // The subset's result is in the way of itself, and resumes as itself.
        let again = ScriptedLanguageModel(responses: [])
        await #expect(throws: JudgeRun.Failure.self) {
            _ = try await judge(run, model: again, subset: pair)
        }
        #expect(throws: JudgeRun.Failure.self) {
            try JudgeRun.checkStoredResult(
                in: run.store, judge: "claude-code:judge", seed: 5, subset: pair, attachPlanImages: false,
                resume: false)
        }
        let (resumed, _) = try await judge(run, model: again, subset: pair, resume: true)
        #expect(again.requests.isEmpty && resumed.cases == result.cases)

        // The steering report gives each its own row against its own chance.
        let markdown = Steering.markdown(
            try Steering.measure(
                profileRun: run.store, noiseRun: nil, playbook: try shippedPlaybook(), fixtures: fixtures),
            judges: [full, result, second])
        #expect(markdown.contains("| claude-code:judge | 5 | completed | 2 | 6 of 6 |"), "\(markdown)")
        #expect(markdown.contains("| claude-code:judge | 5 | completed | 2 | 2 of 4 |"), "\(markdown)")
        #expect(markdown.contains("| `japandi`, `none` (2 of 3) |"), "\(markdown)")
        #expect(markdown.contains("### claude-code:judge, seed 5 on `mid-century-modern`, `none`:"), "\(markdown)")
        let p = String(format: "%.4f", Steering.pValue(correct: 2, cases: 2, labels: 2))
        #expect(markdown.contains("| 2.00 | \(p) | `japandi`, `none` (2 of 3) |"), "\(markdown)")
    }

    @Test func aBadSubsetIsRefusedBeforeAnyCall() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let run = try run(in: directory)
        let model = ScriptedLanguageModel(responses: [])
        for subset in [["art-deco", "none"], ["japandi"], ["japandi", "japandi", "none"], []] {
            await #expect(throws: JudgeRun.Failure.self) {
                _ = try await judge(run, model: model, subset: subset)
            }
        }
        #expect(model.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: JudgeRun.steeringDirectory(of: run.store).path))
        // Every label of the run, in any order, is the whole run.
        let info = try run.store.runInfo()
        #expect(try JudgeRun.judgedSubset(["none", "japandi", "mid-century-modern"], of: info) == nil)
        #expect(try JudgeRun.judgedSubset(nil, of: info) == nil)
    }

    @Test func aSubsetsFileIsOneSubsetALine() {
        let text = "# a comment\n\nart-deco, classical-symmetry ,none  # trailing\n  \nretro,mid-century-modern,none\n"
        #expect(
            JudgeRun.subsets(fromFile: text) == [
                ["art-deco", "classical-symmetry", "none"], ["retro", "mid-century-modern", "none"],
            ])
    }

    /// `Evals/steering/candidates.txt` (decision 865): each of the twelve candidates of decision 851 once, against one
    /// of the four profiles that shipped before them and none.
    @Test func theCandidatesFileJudgesEachCandidateAgainstAnEarlierProfileAndNone() throws {
        let text = try String(
            contentsOf: repositoryRoot.appending(path: "Evals/steering/candidates.txt"), encoding: .utf8)
        let subsets = JudgeRun.subsets(fromFile: text)
        let earlier: Set = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern"]
        let candidates = [
            "art-deco", "coastal", "farmhouse", "industrial", "mediterranean", "minimalist", "modern", "retro",
            "rustic", "scandinavian", "traditional", "transitional",
        ]
        #expect(subsets.map { $0[0] } == candidates)
        #expect(subsets.allSatisfy { $0.count == 3 && earlier.contains($0[1]) && $0[2] == RunInfo.noProfile })
        let playbook = try shippedPlaybook()
        #expect(Set(playbook.profiles.map(\.id)) == earlier.union(candidates))
        // A run of every shipped profile and none takes each line as a subset of three.
        let info = RunInfo(
            name: "all", startedAt: Date(), models: [], cases: [], attachPlanImage: false, status: .completed,
            playbook: true, profiles: playbook.profiles.map(\.id) + [RunInfo.noProfile])
        for subset in subsets {
            #expect(try JudgeRun.judgedSubset(subset, of: info)?.count == 3)
        }
    }
}
