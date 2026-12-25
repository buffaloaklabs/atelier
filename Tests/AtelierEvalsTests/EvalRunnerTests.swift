import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import AtelierEvals

/// An SVG provider that draws nothing but says what it was given.
struct FakePlanSVG: PlanSVGProviding {
    func svg(room: Room, layout: Layout, report: RuleReport) -> String {
        "<svg xmlns=\"http://www.w3.org/2000/svg\"><title>\(room.id) \(layout.items.count) items, "
            + "\(report.findings.count) findings</title></svg>"
    }
}

struct EvalRunnerTests {
    private func runner(
        cases: [EvalCase],
        models: [ModelDescriptor],
        store: EvalRunStore,
        ledger: BudgetLedger,
        planSVG: (any PlanSVGProviding)? = FakePlanSVG()
    ) -> EvalRunner {
        EvalRunner(
            cases: cases, models: models, fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false,
            planSVG: planSVG)
    }

    @Test func runnerScoresEachCaseAndWritesItsFiles() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "smoke")
        let ledger = BudgetLedger(url: directory.appending(path: "evals/ledger.json"), cap: 10)
        let model = scriptedModel()
        let seen = Mutex<[String]>([])
        let status = try await runner(
            cases: [livingRectCase("living-rect--a"), livingRectCase("living-rect--b")],
            models: [descriptor("scripted:one", model: model)], store: store, ledger: ledger
        ).run { outcome in seen.withLock { $0.append(outcome.caseID) } }

        #expect(status == .completed)
        #expect(seen.withLock { $0.sorted() } == ["living-rect--a", "living-rect--b"])
        let outcomes = store.outcomes()
        #expect(outcomes.count == 2)
        for outcome in outcomes {
            #expect(outcome.generated && outcome.hardValid, "\(outcome.caseID)")
            #expect(outcome.model == "scripted:one")
            #expect(outcome.path == "direct")
            let layoutData = try Data(contentsOf: store.layoutURL(for: outcome))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: layoutData)
            #expect(layout.items.count == 5)
            let svg = try String(contentsOf: store.planURL(for: outcome), encoding: .utf8)
            #expect(svg.contains("living-rect 5 items"))
        }
        #expect(store.layoutURL(for: outcomes[0]).lastPathComponent.hasSuffix("--scripted_one.layout.json"))
        #expect(try await ledger.subscriptionCallsUsed == 2)
        let info = try store.runInfo()
        #expect(info.models == ["scripted:one"])
        #expect(info.cases.map(\.id) == ["living-rect--a", "living-rect--b"])
        #expect(info.status == .completed)
    }

    @Test func rerunMergesModelsAndCasesIntoTheRunInfo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "merge")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        _ = try await runner(
            cases: [livingRectCase("living-rect--a")], models: [descriptor("m1", model: scriptedModel())], store: store,
            ledger: ledger
        ).run { _ in }
        let startedAt = try store.runInfo().startedAt
        _ = try await runner(
            cases: [livingRectCase("living-rect--b"), livingRectCase("living-rect--a")],
            models: [descriptor("m2", model: scriptedModel())], store: store, ledger: ledger
        ).run { _ in }
        let info = try store.runInfo()
        #expect(info.models == ["m1", "m2"])
        #expect(info.cases.map(\.id) == ["living-rect--a", "living-rect--b"])
        #expect(info.startedAt == startedAt)
    }

    @Test func rerunWithADifferentPlanImageSettingIsRefused() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "settings")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b")]
        _ = try await EvalRunner(
            cases: [cases[0]], models: [descriptor("m", model: scriptedModel())], fixtures: fixtures, store: store,
            ledger: ledger, attachPlanImage: false
        ).run { _ in }
        let model = scriptedModel()
        let rerun = EvalRunner(
            cases: cases, models: [descriptor("m", model: model)], fixtures: fixtures, store: store, ledger: ledger,
            attachPlanImage: true)
        await #expect {
            _ = try await rerun.run { _ in }
        } throws: { error in
            guard case EvalRunError.settingDiffers(let setting, let recorded, let requested) = error else {
                return false
            }
            return setting == "attachPlanImage" && recorded == "false" && requested == "true"
                && "\(error)".contains("false") && "\(error)".contains("true")
        }
        #expect(model.requests.isEmpty)
        #expect(try store.runInfo().attachPlanImage == false)
        #expect(try await ledger.subscriptionCallsUsed == 1)
    }

    @Test func rerunWithAChangedCaseIsRefused() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "changed-case")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let original = livingRectCase("living-rect--a")
        _ = try await runner(
            cases: [original], models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
        ).run { _ in }
        var changed = original
        changed.brief.text = "A different brief."
        changed.minimumSoftScore = 0.9
        let model = scriptedModel()
        await #expect {
            _ = try await runner(
                cases: [changed], models: [descriptor("m", model: model)], store: store, ledger: ledger
            )
            .run { _ in }
        } throws: { error in
            guard case EvalRunError.caseDiffers(let id, let parts) = error else { return false }
            return id == "living-rect--a" && parts == ["brief", "minimumSoftScore"]
                && "\(error)".contains("living-rect--a")
        }
        #expect(model.requests.isEmpty)
        #expect(try store.runInfo().cases == [original])

        // The same case, unchanged, reruns.
        _ = try await runner(cases: [original], models: [descriptor("m", model: model)], store: store, ledger: ledger)
            .run { _ in }
    }

    @Test func runRecordsItsPromptAndCommit() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "prompt")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        var runner = runner(
            cases: [livingRectCase("living-rect--a"), livingRectCase("living-rect--b")],
            models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger)
        runner.commit = "0123456789abcdef"
        _ = try await runner.run { _ in }

        let prompts = try store.runInfo().prompts
        #expect(prompts.count == 1)
        let prompt = try #require(prompts.first)
        #expect(prompt.commit == "0123456789abcdef")
        #expect(prompt.templateDigest == PromptRecord.digest(DirectLayoutPrompt.templateText))
        #expect(prompt.templateDigest.count == 64)
        let template = try String(contentsOf: store.promptTemplateURL(for: prompt), encoding: .utf8)
        #expect(template == DirectLayoutPrompt.templateText)
        #expect(template.contains(DirectLayoutPrompt.instructions))
        #expect(template.contains(DirectLayoutPrompt.schemaText))
        #expect(prompt.caseDigests.keys.sorted() == ["living-rect--a", "living-rect--b"])
        let room = try fixtures.room("living-rect")
        let caseText = DirectLayoutPrompt.caseText(room: room, brief: livingRectCase("living-rect--a").brief)
        #expect(prompt.caseDigests["living-rect--a"] == PromptRecord.digest(caseText))
        let stored = try String(
            contentsOf: store.casePromptURL(
                caseID: "living-rect--a", digest: try #require(prompt.caseDigests["living-rect--a"])),
            encoding: .utf8)
        #expect(stored == caseText)
    }

    /// Rewrites the run's latest prompt record with `change`, as a run made with another prompt would have left it.
    private func alterRecordedPrompt(_ store: EvalRunStore, _ change: (inout PromptRecord) -> Void) throws {
        var info = try store.runInfo()
        change(&info.prompts[info.prompts.count - 1])
        try store.writeRunInfo(info)
    }

    @Test func resumeWithAChangedPromptIsRefusedUnlessAllowed() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "changed-prompt")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL")]
        _ = try await runner(
            cases: cases, models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
        )
        .run { _ in }
        let current = try #require(try store.runInfo().prompts.last)
        try alterRecordedPrompt(store) { $0.templateDigest = String(repeating: "0", count: 64) }

        let model = scriptedModel()
        await #expect {
            _ = try await runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
                .run { _ in }
        } throws: { error in
            guard case EvalRunError.promptDiffers = error else { return false }
            let text = "\(error)"
            return text.contains("000000000000") && text.contains(String(current.templateDigest.prefix(12)))
                && text.contains("--allow-prompt-change")
        }
        #expect(model.requests.isEmpty)

        // A changed case prompt is refused too, and names the case.
        try alterRecordedPrompt(store) {
            $0.templateDigest = current.templateDigest
            $0.caseDigests["living-rect--b"] = String(repeating: "1", count: 64)
        }
        await #expect {
            _ = try await runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
                .run { _ in }
        } throws: { error in
            guard case EvalRunError.promptDiffers(_, _, let changed) = error else { return false }
            return changed == ["living-rect--b"]
        }
        #expect(model.requests.isEmpty)

        // Allowed, the resume runs and records the prompt it used beside the earlier one.
        var allowed = runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
        allowed.allowPromptChange = true
        _ = try await allowed.run { _ in }
        #expect(model.requests.count == 1)
        let prompts = try store.runInfo().prompts
        #expect(prompts.count == 2)
        #expect(prompts.last?.caseDigests == current.caseDigests)
    }

    @Test func resumeOfARunThatRecordedNoPromptIsRefusedUnlessAllowed() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "no-prompt")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL")]
        _ = try await runner(
            cases: cases, models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
        )
        .run { _ in }
        var info = try store.runInfo()
        info.prompts = []
        try store.writeRunInfo(info)

        let model = scriptedModel()
        await #expect {
            _ = try await runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
                .run { _ in }
        } throws: { error in
            guard case EvalRunError.promptUnrecorded = error else { return false }
            return "\(error)".contains("--allow-prompt-change")
        }
        #expect(model.requests.isEmpty)
        var allowed = runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
        allowed.allowPromptChange = true
        _ = try await allowed.run { _ in }
        #expect(model.requests.count == 1)
        #expect(try store.runInfo().prompts.count == 1)
    }

    @Test func runInfoWrittenBeforePromptsWereRecordedDecodes() throws {
        let info = RunInfo(
            name: "old", startedAt: Date(timeIntervalSince1970: 0), models: [], cases: [], attachPlanImage: false)
        var object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(info)) as? [String: Any])
        object["prompts"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        #expect(try ContractCoding.decoder.decode(RunInfo.self, from: older) == info)
    }

    @Test func resumeWithChangedChecksIsRefusedEvenWhenAPromptChangeIsAllowed() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "changed-checks")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let original = livingRectCase("living-rect--a")
        _ = try await runner(
            cases: [original], models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
        )
        .run { _ in }
        var changed = original
        changed.expectedRules = ["tvViewingDistance"]
        changed.requiredFocalPoints = [RequiredFocalPoint(purpose: .media, focalPoint: .opening(id: "window-1"))]
        let model = scriptedModel()
        for allow in [false, true] {
            var rerun = runner(cases: [changed], models: [descriptor("m", model: model)], store: store, ledger: ledger)
            rerun.allowPromptChange = allow
            await #expect {
                _ = try await rerun.run { _ in }
            } throws: { error in
                guard case EvalRunError.checksDiffer(let id, let parts, let recordedBeforeChecks) = error else {
                    return false
                }
                let text = "\(error)"
                return id == "living-rect--a" && parts == ["expectedRules", "requiredFocalPoints"]
                    && !recordedBeforeChecks && text.contains("expectedRules, requiredFocalPoints")
                    && text.contains("two sets of checks") && text.contains("start a new run")
                    && !text.contains("--allow-prompt-change")
            }
        }
        #expect(model.requests.isEmpty)
    }

    @Test func resumeOfARunWrittenBeforeChecksWereRecordedIsRefusedAndSaysSo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "before-checks")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        var current = livingRectCase("living-rect--a")
        current.expectedRules = ["tvViewingDistance"]
        // A `run.json` from before this wave: its cases have neither list, and it recorded no prompt.
        var older = current
        older.expectedRules = []
        try store.writeRunInfo(
            RunInfo(name: "old", startedAt: Date(), models: ["m"], cases: [older], attachPlanImage: false))
        let model = scriptedModel()
        var rerun = runner(cases: [current], models: [descriptor("m", model: model)], store: store, ledger: ledger)
        rerun.allowPromptChange = true
        await #expect {
            _ = try await rerun.run { _ in }
        } throws: { error in
            guard case EvalRunError.checksDiffer(_, let parts, let recordedBeforeChecks) = error else { return false }
            return parts == ["expectedRules"] && recordedBeforeChecks
                && "\(error)".contains("was started before cases recorded their checks")
        }
        #expect(model.requests.isEmpty)
    }

    @Test func aChangedBriefStillNamesItsPart() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "brief")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let original = livingRectCase("living-rect--a")
        _ = try await runner(
            cases: [original], models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
        )
        .run { _ in }
        var changed = original
        changed.room = "living-narrow"
        await #expect {
            _ = try await runner(
                cases: [changed], models: [descriptor("m", model: scriptedModel())], store: store, ledger: ledger
            )
            .run { _ in }
        } throws: { error in
            guard case EvalRunError.caseDiffers(_, let parts) = error else { return false }
            return parts == ["room"]
        }
    }

    @Test func runnerRecordsFailureAndContinues() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "failure")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let model = scriptedModel()
        let status = try await runner(
            cases: [
                livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL"),
                livingRectCase("living-rect--c"),
            ],
            models: [descriptor("scripted:one", model: model, concurrency: 1)], store: store, ledger: ledger
        ).run { _ in }

        #expect(status == .completedWithErrors)
        let outcomes = Dictionary(uniqueKeysWithValues: store.outcomes().map { ($0.caseID, $0) })
        #expect(outcomes.count == 3)
        let failed = try #require(outcomes["living-rect--b"])
        #expect(!failed.generated && !failed.passed)
        #expect(failed.record.failure?.kind == .transport)
        #expect(failed.record.failure?.message.contains("rate limited") == true)
        #expect(!FileManager.default.fileExists(atPath: store.layoutURL(for: failed).path))
        #expect(outcomes["living-rect--a"]?.generated == true)
        #expect(outcomes["living-rect--c"]?.generated == true)
        #expect(model.requests.count == 3)
        #expect(try await ledger.subscriptionCallsUsed == 3)
    }

    @Test func modelThatCannotBeMadeFailsItsCasesOnly() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "unmakeable")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let broken = ModelDescriptor(name: "broken", billing: .subscription, concurrency: 1) { throw ModelFailure() }
        let status = try await runner(
            cases: [livingRectCase("living-rect--a")],
            models: [broken, descriptor("scripted:one", model: scriptedModel())], store: store, ledger: ledger
        ).run { _ in }
        #expect(status == .completedWithErrors)
        let outcomes = store.outcomes()
        #expect(outcomes.count == 2)
        #expect(outcomes.first { $0.model == "broken" }?.record.failure?.message.contains("rate limited") == true)
        #expect(try await ledger.subscriptionCallsUsed == 1)
    }

    @Test func rerunSkipsCompletedOutcomes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "resume")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL")]

        let first = scriptedModel()
        #expect(
            try await runner(cases: cases, models: [descriptor("m", model: first)], store: store, ledger: ledger).run {
                _ in
            } == .completedWithErrors)
        #expect(first.requests.count == 2)

        // The rerun makes only the call that failed; the case that has a layout is not asked again.
        let second = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        #expect(
            try await runner(cases: cases, models: [descriptor("m", model: second)], store: store, ledger: ledger).run {
                _ in
            } == .completed)
        #expect(second.requests.count == 1)
        #expect(second.requests.first?.prompt.contains("FAIL") == true)
        let outcomes = store.outcomes()
        #expect(outcomes.map(\.caseID).sorted() == ["living-rect--a", "living-rect--b"])
        #expect(outcomes.allSatisfy { $0.generated })

        // A third run has nothing left to do.
        let third = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        #expect(
            try await runner(cases: cases, models: [descriptor("m", model: third)], store: store, ledger: ledger).run {
                _ in
            } == .completed)
        #expect(third.requests.isEmpty)
        #expect(try await ledger.subscriptionCallsUsed == 3)
    }

    /// The number of lines in the run's `results.jsonl`.
    private func attemptLines(_ store: EvalRunStore) throws -> Int {
        try String(contentsOf: store.resultsURL, encoding: .utf8).split(separator: "\n").count
    }

    @Test func answerFailuresAreResultsAndAreNotRetried() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "answers")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "PROSE")]
        func model() -> ScriptedLanguageModel {
            ScriptedLanguageModel { request in
                .text(
                    request.prompt.contains("PROSE") ? "Sure! Put the sofa by the wall." : ScriptedProposals.livingRect)
            }
        }
        let first = model()
        let status = try await runner(
            cases: cases, models: [descriptor("m", model: first)], store: store, ledger: ledger
        )
        .run { _ in }
        #expect(status == .completed)
        let prose = try #require(store.outcomes().first { $0.caseID == "living-rect--b" })
        #expect(!prose.generated && !prose.passed)
        #expect(prose.record.failure?.kind == .answer)
        #expect(prose.record.rawJSON == "Sure! Put the sofa by the wall.")

        let second = model()
        _ = try await runner(cases: cases, models: [descriptor("m", model: second)], store: store, ledger: ledger).run {
            _ in
        }
        #expect(second.requests.isEmpty)
        #expect(try attemptLines(store) == 2)
        #expect(EvalMetrics.summarize(store.outcomes()).first?.generated == 1)
        #expect(EvalMetrics.summarize(store.outcomes()).first?.transportErrors == 0)
    }

    @Test func transportFailureIsRetriedOnceAndTheSecondIsFinal() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "retry")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL")]
        var requests: [Int] = []
        var statuses: [RunStatus] = []
        for _ in 0..<3 {
            let model = scriptedModel()
            statuses.append(
                try await runner(cases: cases, models: [descriptor("m", model: model)], store: store, ledger: ledger)
                    .run { _ in })
            requests.append(model.requests.count)
        }
        #expect(requests == [2, 1, 0])
        #expect(statuses == [.completedWithErrors, .completedWithErrors, .completedWithErrors])
        let failed = try #require(store.outcomes().first { $0.caseID == "living-rect--b" })
        #expect(failed.attempt == 2)
        #expect(failed.transportFailed && !failed.needsRetry)
        // Every attempt is kept: a's one, and b's two.
        #expect(try attemptLines(store) == 3)
        #expect(try await ledger.subscriptionCallsUsed == 3)
    }

    /// A call that ran to the harness's time limit, as a CLI-backed model reports it.
    private struct RanToTheLimit: GenerationFailureClassifying, CustomStringConvertible {
        var failureKind: GenerationRecord.Failure.Kind { .timeout }
        var rawAnswer: String? { nil }
        var description: String { "CLI did not finish within 1200.0 seconds" }
    }

    @Test func aCallThatRunsToTheTimeLimitIsTheModelsResultAndIsNotRetried() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "timeout")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "SLOW")]
        func model() -> ScriptedLanguageModel {
            ScriptedLanguageModel { request in
                request.prompt.contains("SLOW") ? .failure(RanToTheLimit()) : .text(ScriptedProposals.livingRect)
            }
        }
        let status = try await runner(
            cases: cases, models: [descriptor("m", model: model())], store: store, ledger: ledger
        )
        .run { _ in }
        // A timeout is a result, not an error of the run.
        #expect(status == .completed)
        let slow = try #require(store.outcomes().first { $0.caseID == "living-rect--b" })
        #expect(slow.record.failure?.kind == .timeout)
        #expect(slow.timedOut && !slow.needsRetry && slow.countsForModel)
        #expect(try await ledger.entries.map(\.outcome).sorted { $0.rawValue < $1.rawValue } == [.failed, .succeeded])

        let second = model()
        _ = try await runner(cases: cases, models: [descriptor("m", model: second)], store: store, ledger: ledger)
            .run { _ in }
        #expect(second.requests.isEmpty)

        // It stays in the denominator: one pass of two cases attempted.
        let summary = try #require(EvalMetrics.summarize(store.outcomes()).first)
        #expect(summary.scored == 2 && summary.timeouts == 1 && summary.transportErrors == 0)
        #expect(summary.passRate == 0.5)
    }

    @Test func aUsageLimitStopsThatModelReleasesItsCallsAndResumesWithoutARetry() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "limit")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let cases = [
            livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "LIMIT"),
            livingRectCase("living-rect--c"), livingRectCase("living-rect--d"),
        ]
        let limited = ScriptedLanguageModel { request in
            request.prompt.contains("LIMIT") ? .failure(UsageLimit()) : .text(ScriptedProposals.livingRect)
        }
        let other = scriptedModel()
        let status = try await runner(
            cases: cases,
            models: [descriptor("limited", model: limited, concurrency: 1), descriptor("other", model: other)],
            store: store, ledger: ledger
        ).run { _ in }
        #expect(status == .stoppedAtLimit)
        #expect(try store.runInfo().status == .stoppedAtLimit)
        // After the limit, no further call to that model; the other model runs every case.
        #expect(limited.requests.count == 2)
        #expect(other.requests.count == 4)
        let outcomes = Dictionary(
            uniqueKeysWithValues: store.outcomes().filter { $0.model == "limited" }.map { ($0.caseID, $0) })
        #expect(outcomes["living-rect--a"]?.generated == true)
        let hit = try #require(outcomes["living-rect--b"])
        #expect(hit.record.failure?.kind == .limit)
        #expect(hit.record.failure?.message.contains("8:00 PM") == true)
        for id in ["living-rect--c", "living-rect--d"] {
            let notRun = try #require(outcomes[id])
            #expect(notRun.limitStopped && notRun.record.failure?.beforeModelCall == true)
            #expect(
                notRun.record.failure?.message.contains("not run") == true, "\(notRun.record.failure?.message ?? "")")
        }
        // The call that hit the limit did no model work: only the other calls are counted.
        #expect(try await ledger.subscriptionCallsUsed == 1 + 4)
        let summary = try #require(EvalMetrics.summarize(store.outcomes()).first { $0.model == "limited" })
        #expect(summary.scored == 1 && summary.stoppedByLimit == 3)

        // A resume after the reset runs the three, each as the same attempt, not a retry.
        let reset = scriptedModel()
        let resumed = try await runner(
            cases: cases, models: [descriptor("limited", model: reset, concurrency: 1)], store: store, ledger: ledger
        ).run { _ in }
        #expect(resumed == .completed)
        #expect(reset.requests.count == 3)
        let after = store.outcomes().filter { $0.model == "limited" }
        #expect(after.allSatisfy { $0.generated && $0.attempt == 1 })
    }

    @Test(arguments: [1, 3])
    func cancelingARunSpendsOnlyTheCallsThatStarted(concurrency: Int) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "cancel")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let model = ScriptedLanguageModel { _ in
            try? await Task.sleep(for: .milliseconds(30))
            return .text(ScriptedProposals.livingRect)
        }
        let cases = (1...10).map { livingRectCase("living-rect--\($0)") }
        let seen = Mutex(0)
        let status = try await runner(
            cases: cases, models: [descriptor("m", model: model, concurrency: concurrency)], store: store,
            ledger: ledger
        ).run { _ in
            // `progress` runs on the run's own task: cancel it after the second outcome.
            if seen.withLock({ count in
                count += 1
                return count == 2
            }) {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        #expect(status == .canceled)
        let started = model.requests.count
        #expect(started >= 2 && started <= 1 + concurrency, "\(started) calls started")
        #expect(try await ledger.subscriptionCallsUsed == started)
        // A call in flight either finished with its layout, which is stored, or was stopped by the cancellation, which
        // leaves no outcome; cases that never started have none either. `StandInCLITests` covers stopped CLIs.
        let outcomes = store.outcomes()
        #expect(outcomes.count >= 2 && outcomes.count <= started)
        #expect(outcomes.allSatisfy { $0.generated })
        #expect(try await ledger.entries.filter { $0.outcome == .succeeded }.count == outcomes.count)
        #expect(try store.runInfo().status == .canceled)
    }

    /// A cancellation that lands after the loop last looked, with no call in flight, is still a canceled run
    /// (decision 1672). The first model cannot be made, so its case fails and `progress` runs just before the second
    /// model's call is reserved.
    @Test func aRunCanceledWhileACallIsReservedIsCanceled() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "cancel-reserving")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let broken = ModelDescriptor(name: "broken", billing: .subscription, concurrency: 1) { throw ModelFailure() }
        let models = [scriptedModel(), scriptedModel()]
        let evalRunner = runner(
            cases: [livingRectCase("living-rect--a"), livingRectCase("living-rect--b")],
            models: [broken, descriptor("m", model: models[0]), descriptor("n", model: models[1])], store: store,
            ledger: ledger)
        // In a task of its own: canceling the test's task would report the test as canceled, not passed.
        let run = Task { try await evalRunner.run { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        let status = try await run.value
        #expect(status == .canceled)
        #expect(models.allSatisfy { $0.requests.isEmpty })
        #expect(try await ledger.entries.isEmpty)
        #expect(try store.runInfo().status == .canceled)
        #expect(Set(store.outcomes().map(\.model)) == ["broken"])
    }

    /// A failure that says no model call was made, as a CLI that cannot be launched does.
    private struct NotLaunched: GenerationFailureClassifying {
        var failureKind: GenerationRecord.Failure.Kind { .setup }
        var rawAnswer: String? { nil }
        var precedesModelCall: Bool { true }
    }

    @Test func failuresBeforeAnyModelCallAreReleasedNotCounted() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "phantom")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("FAIL") ? .failure(NotLaunched()) : .text(ScriptedProposals.livingRect)
        }
        _ = try await runner(
            cases: [livingRectCase("living-rect--a"), livingRectCase("living-rect--b", marker: "FAIL")],
            models: [descriptor("m", model: model)], store: store, ledger: ledger
        ).run { _ in }
        #expect(model.requests.count == 2)
        #expect(try await ledger.subscriptionCallsUsed == 1)
        #expect(store.outcomes().first { $0.caseID == "living-rect--b" }?.record.failure?.beforeModelCall == true)
    }

    @Test func runnerStopsAtBudget() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "budget")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 3)
        let model = scriptedModel()
        let cases = (1...5).map { livingRectCase("living-rect--\($0)") }
        let status = try await runner(
            cases: cases, models: [descriptor("m", model: model, concurrency: 2)], store: store, ledger: ledger
        ).run { _ in }
        #expect(status == .stoppedAtBudget)
        #expect(model.requests.count == 3)
        #expect(store.outcomes().count == 3)
        #expect(try await ledger.subscriptionCallsUsed == 3)
        #expect(try store.runInfo().status == .stoppedAtBudget)
    }

    @Test func privateCloudComputeModelsRunPastTheCap() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "pcc")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 0)
        let pcc = scriptedModel()
        let subscription = scriptedModel()
        let status = try await runner(
            cases: [livingRectCase("living-rect--a"), livingRectCase("living-rect--b")],
            models: [
                descriptor("pcc", model: pcc, billing: .privateCloudCompute),
                descriptor("claude-code:x", model: subscription),
            ],
            store: store, ledger: ledger
        ).run { _ in }
        #expect(status == .stoppedAtBudget)
        #expect(pcc.requests.count == 2)
        #expect(subscription.requests.isEmpty)
        #expect(try await ledger.privateCloudComputeCallsUsed == 2)
    }

    @Test func runWithoutAnSVGProviderWritesNoPlan() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "no-svg")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        _ = try await runner(
            cases: [livingRectCase("living-rect--a")], models: [descriptor("m", model: scriptedModel())], store: store,
            ledger: ledger, planSVG: nil
        ).run { _ in }
        let outcome = try #require(store.outcomes().first)
        #expect(FileManager.default.fileExists(atPath: store.layoutURL(for: outcome).path))
        #expect(!FileManager.default.fileExists(atPath: store.planURL(for: outcome).path))
        #expect(store.plans().isEmpty)
    }
}

/// `eval run --appearance` and `--finishes` (decision 1269).
extension EvalRunnerTests {
    static let finishesAnswerField = """
        "finishes": {"floor": {"kind": "wood", "colorHex": "#5C4033", "name": "Dark walnut"}, "walls": []}
        """

    /// `json`, a scripted answer, with `field` added at its top level.
    static func adding(_ field: String, to json: String) -> String {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(trimmed.hasSuffix("}"))
        return "\(trimmed.dropLast()),\n \(field)}"
    }

    /// A catalog under `directory` holding `names`' fixture rooms, each with a made-up floor recorded.
    static func finishedRooms(_ names: [String], in directory: URL) throws -> FixtureCatalog {
        let catalog = FixtureCatalog(root: directory.appending(path: "Fixtures"))
        for name in names {
            var room = try fixtures.room(name)
            room.surfaces = RoomSurfaces(
                floor: SurfaceFinish(
                    kind: .wood, color: LabColor(l: 30, a: 10, b: 25), name: "Made-up Walnut", source: .lab))
            room.schemaVersion = Room.currentSchemaVersion
            let url = catalog.roomURL(name)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(room).write(to: url)
        }
        return catalog
    }

    /// A small intent-path case: the office the scripted intent answers.
    static func officeCase() -> EvalCase {
        EvalCase(
            id: "office-small--a", room: "office-small",
            brief: DesignBrief(
                text: "A quiet office for video calls.", roomType: .homeOffice, requiredZones: [.work],
                requiredKinds: [.desk, .deskChair], keptItems: []),
            minimumSoftScore: 0)
    }

    static let smallSolve = SolverOptions(
        count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)

    @Test(arguments: EvalPath.allCases)
    func appearanceAndFinishesAreRecorded(path: EvalPath) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let evalCase = path == .direct ? livingRectCase("living-rect--a") : Self.officeCase()
        let rooms = try Self.finishedRooms([evalCase.room], in: directory)
        let answer = path == .direct ? ScriptedProposals.livingRect : ScriptedProposals.officeSmallIntent
        for (appearance, finishes) in [(true, false), (false, true), (true, true)] {
            let store = try EvalRunStore.newRun(in: directory, name: "asked")
            let model = ScriptedLanguageModel { _ in
                .text(finishes ? Self.adding(Self.finishesAnswerField, to: answer) : answer)
            }
            let status = try await EvalRunner(
                cases: [evalCase], models: [descriptor("m", model: model)], fixtures: rooms, store: store,
                ledger: BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil), attachPlanImage: false,
                path: path, solverOptions: Self.smallSolve, appearance: appearance, finishes: finishes
            ).run { _ in }
            #expect(status == .completed)

            let info = try store.runInfo()
            // Asking for finishes asks for the appearance too, whatever `appearance` says.
            #expect(info.includeAppearance == true)
            #expect(info.includeFinishes == (finishes ? true : nil))
            #expect(info.usesAppearance && info.usesFinishes == finishes)

            // The model was sent the room's appearance, and the run stored the text it was sent.
            let sent = try #require(model.requests.first?.prompt)
            #expect(sent.contains("## The room's appearance") && sent.contains("\"Made-up Walnut\""))
            #expect(sent.contains("## Wall and floor colors") == finishes)
            let record = try #require(info.prompts.last)
            let digest = try #require(record.caseDigests[evalCase.id])
            let stored = try String(
                contentsOf: store.casePromptURL(caseID: evalCase.id, digest: digest), encoding: .utf8)
            #expect(stored.contains(sent))
            let template =
                path == .direct
                ? DirectLayoutPrompt.templateText(coverings: false, finishes: finishes)
                : IntentPrompt.templateText(coverings: false, finishes: finishes)
            #expect(record.templateDigest == PromptRecord.digest(template))

            let outcome = try #require(store.outcomes().first)
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
            #expect((layout.proposedSurfaces?.floor?.source == .designer) == finishes)
        }
    }

    @Test func aRunWithoutThemWritesTheSameRunJSON() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let rooms = try Self.finishedRooms(["living-rect"], in: directory)
        let store = try EvalRunStore.newRun(in: directory, name: "plain")
        let model = scriptedModel()
        _ = try await EvalRunner(
            cases: [livingRectCase("living-rect--a")], models: [descriptor("m", model: model)], fixtures: rooms,
            store: store, ledger: BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil),
            attachPlanImage: false
        ).run { _ in }
        let raw = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: store.runInfoURL)) as? [String: Any])
        #expect(
            Set(raw.keys) == [
                "schemaVersion", "name", "startedAt", "models", "cases", "attachPlanImage", "status", "prompts", "path",
            ])
        let info = try store.runInfo()
        #expect(!info.usesAppearance && !info.usesFinishes)
        #expect(info.prompts.last?.templateDigest == PromptRecord.digest(DirectLayoutPrompt.templateText))
        // Unasked, a room with finishes recorded is not described.
        #expect(model.requests.first?.prompt.contains("The room's appearance") == false)
    }

    /// The settings a resume and a pool compare, by the name each refusal gives.
    enum Asked: String, CaseIterable, Sendable {
        case appearance, finishes
    }

    @Test(arguments: Asked.allCases, [true, false])
    func aResumeWithAnotherAppearanceSettingIsRefused(asked: Asked, startedOn: Bool) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "run")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        // The first call fails, so a resume that was not refused would call the model.
        func pass(on: Bool, model: ScriptedLanguageModel) -> EvalRunner {
            var runner = EvalRunner(
                cases: [livingRectCase("living-rect--a", marker: "FAIL")], models: [descriptor("m", model: model)],
                fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false,
                appearance: asked == .appearance && on, finishes: asked == .finishes && on)
            // The refusal is of the setting, whatever is allowed of the prompt.
            runner.allowPromptChange = true
            return runner
        }
        _ = try await pass(on: startedOn, model: scriptedModel()).run { _ in }
        let written = try Data(contentsOf: store.runInfoURL)

        let model = scriptedModel()
        await #expect(
            throws: EvalRunError.settingDiffers(
                setting: asked.rawValue, recorded: startedOn ? "on" : "off", requested: startedOn ? "off" : "on")
        ) {
            _ = try await pass(on: !startedOn, model: model).run { _ in }
        }
        #expect(model.requests.isEmpty)
        #expect(try Data(contentsOf: store.runInfoURL) == written)

        _ = try await pass(on: startedOn, model: model).run { _ in }
        #expect(model.requests.count == 1)
    }

    /// `--finishes` alone and `--appearance --finishes` are one setting: each resumes a run of the other, and they pool.
    @Test(arguments: [true, false])
    func finishesAloneAndWithTheAppearanceAreOneSetting(startedWithAppearance: Bool) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        func run(_ store: EvalRunStore, appearance: Bool, model: ScriptedLanguageModel) async throws {
            _ = try await EvalRunner(
                cases: [livingRectCase("living-rect--a", marker: "FAIL")], models: [descriptor("m", model: model)],
                fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false, appearance: appearance,
                finishes: true
            ).run { _ in }
        }
        let first = try EvalRunStore.newRun(in: directory, name: "first")
        try await run(first, appearance: startedWithAppearance, model: scriptedModel())
        let other = try EvalRunStore.newRun(in: directory, name: "other")
        try await run(other, appearance: !startedWithAppearance, model: scriptedModel())
        #expect(try RunPooling.pool([first, other]).runs.count == 2)

        // The first call failed, so the resume calls the model again.
        let model = scriptedModel()
        try await run(first, appearance: !startedWithAppearance, model: model)
        #expect(model.requests.count == 1)
        let info = try first.runInfo()
        #expect(info.includeAppearance == true && info.includeFinishes == true)
        #expect(info.prompts.count == 1)
    }

    /// A run that carried the appearance alone did not ask for finishes, so the two still differ.
    @Test func anAppearanceRunIsNotAFinishesRun() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        func runner(_ store: EvalRunStore, finishes: Bool, model: ScriptedLanguageModel) throws -> EvalRunner {
            EvalRunner(
                cases: [livingRectCase("living-rect--a")], models: [descriptor("m", model: model)], fixtures: fixtures,
                store: store, ledger: ledger, attachPlanImage: false, appearance: true, finishes: finishes)
        }
        let appearance = try EvalRunStore.newRun(in: directory, name: "appearance")
        _ = try await runner(appearance, finishes: false, model: scriptedModel()).run { _ in }
        let finishes = try EvalRunStore.newRun(in: directory, name: "finishes")
        _ = try await runner(finishes, finishes: true, model: scriptedModel()).run { _ in }

        let model = scriptedModel()
        await #expect(throws: EvalRunError.settingDiffers(setting: "finishes", recorded: "off", requested: "on")) {
            _ = try await runner(appearance, finishes: true, model: model).run { _ in }
        }
        #expect(model.requests.isEmpty)
        #expect(
            throws: RunPoolingError.settingsDiffer(
                first: appearance.root.lastPathComponent, second: finishes.root.lastPathComponent,
                detail: "finishes off and on")
        ) { try RunPooling.pool([appearance, finishes]) }
    }

    @Test func repairedAndResolvedRunsCarryBoth() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let rooms = try Self.finishedRooms(["living-rect", "office-small"], in: directory)
        func run(_ evalCase: EvalCase, path: EvalPath, answer: String) async throws -> EvalRunStore {
            let store = try EvalRunStore.newRun(in: directory, name: path.rawValue)
            let model = ScriptedLanguageModel { _ in .text(Self.adding(Self.finishesAnswerField, to: answer)) }
            let status = try await EvalRunner(
                cases: [evalCase], models: [descriptor("m", model: model)], fixtures: rooms, store: store,
                ledger: BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil), attachPlanImage: false,
                path: path, solverOptions: Self.smallSolve, appearance: true, finishes: true
            ).run { _ in }
            #expect(status == .completed)
            return store
        }
        let repaired = try EvalRunStore.newRun(in: directory, name: "repaired")
        _ = try RepairedRun.make(
            from: try await run(
                livingRectCase("living-rect--a"), path: .direct, answer: ScriptedProposals.livingRect),
            into: repaired, fixtures: rooms, planSVG: nil)
        let resolved = try EvalRunStore.newRun(in: directory, name: "resolved")
        _ = try await ResolvedRun.make(
            from: try await run(Self.officeCase(), path: .intent, answer: ScriptedProposals.officeSmallIntent),
            into: resolved, fixtures: rooms, options: Self.smallSolve, planSVG: nil)
        for store in [repaired, resolved] {
            let info = try store.runInfo()
            #expect(info.includeAppearance == true && info.includeFinishes == true, "\(info.name)")
            let outcomes = store.outcomes()
            #expect(!outcomes.isEmpty)
            for outcome in outcomes {
                let layout = try ContractCoding.decoder.decode(
                    Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
                #expect(layout.proposedSurfaces?.floor?.name == "Dark walnut", "\(outcome.path)")
            }
        }
    }

    /// No fixture room records a finish or a covering, so asking for the appearance alone changes no eval prompt.
    @Test(arguments: EvalPath.allCases)
    func aFixtureRoomsPromptIsUnchangedWithAppearance(path: EvalPath) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cases = try EvalSuite.load(from: repositoryRoot.appending(path: "Evals/cases"), fixtures: fixtures)
        var records: [PromptRecord] = []
        for appearance in [false, true] {
            let store = try EvalRunStore.newRun(in: directory, name: "\(appearance)")
            _ = try await EvalRunner(
                cases: cases, models: [descriptor("m", model: ScriptedLanguageModel { _ in .failure(ModelFailure()) })],
                fixtures: fixtures, store: store,
                ledger: BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil), attachPlanImage: false,
                path: path, appearance: appearance
            ).run { _ in }
            records.append(try #require(try store.runInfo().prompts.last))
        }
        #expect(records[0].caseDigests.count == cases.count)
        #expect(records[0].templateDigest == records[1].templateDigest)
        #expect(records[0].caseDigests == records[1].caseDigests)
    }
}
