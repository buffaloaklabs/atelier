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

    @Test(arguments: [1, 3])
    func cancellingARunSpendsOnlyTheCallsThatStarted(concurrency: Int) async throws {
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
        #expect(status == .cancelled)
        let started = model.requests.count
        #expect(started >= 2 && started <= 1 + concurrency, "\(started) calls started")
        #expect(try await ledger.subscriptionCallsUsed == started)
        // A call in flight either finished with its layout, which is stored, or was stopped by the cancellation, which
        // leaves no outcome; cases that never started have none either. `StandInCLITests` covers stopped CLIs.
        let outcomes = store.outcomes()
        #expect(outcomes.count >= 2 && outcomes.count <= started)
        #expect(outcomes.allSatisfy { $0.generated })
        #expect(try await ledger.entries.filter { $0.outcome == .succeeded }.count == outcomes.count)
        #expect(try store.runInfo().status == .cancelled)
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
