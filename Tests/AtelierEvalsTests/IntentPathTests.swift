import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import AtelierEvals

/// The intent path through the eval runner: a scripted model states an intent, the solver places it with small
/// options, and the outcome records what Task 12 compares.
struct IntentPathTests {
    /// Small solver options, since a debug build solves far more slowly than a release one.
    private let options = SolverOptions(
        count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)

    /// A case in `office-small` whose brief text carries `id`, so the prompts differ by case.
    private func officeCase(_ id: String) -> EvalCase {
        EvalCase(
            id: id, room: "office-small",
            brief: DesignBrief(
                text: "Case \(id): a quiet office for video calls.", roomType: .homeOffice, requiredZones: [.work],
                requiredKinds: [.desk, .deskChair], keptItems: []),
            minimumSoftScore: 0)
    }

    private func runner(
        cases: [EvalCase],
        model: ScriptedLanguageModel,
        store: EvalRunStore,
        ledger: BudgetLedger,
        path: EvalPath,
        allowPromptChange: Bool = false
    ) -> EvalRunner {
        EvalRunner(
            cases: cases, models: [descriptor("scripted:one", model: model)], fixtures: fixtures, store: store,
            ledger: ledger, attachPlanImage: false, planSVG: FakePlanSVG(), allowPromptChange: allowPromptChange,
            path: path, solverOptions: options)
    }

    @Test func intentPathRecordsOneOutcomePerCase() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "intent")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.officeSmallIntent) }
        let status = try await runner(
            cases: [officeCase("office-small--a"), officeCase("office-small--b")], model: model, store: store,
            ledger: ledger, path: .intent
        ).run { _ in }

        #expect(status == .completed)
        let outcomes = store.outcomes()
        #expect(outcomes.map(\.caseID).sorted() == ["office-small--a", "office-small--b"])
        for outcome in outcomes {
            #expect(outcome.path == "intent")
            #expect(outcome.record.path == "intent")
            #expect(outcome.generated, "\(outcome.record.failure?.message ?? "")")
            #expect((outcome.record.solverSeconds ?? -1) >= 0)
            #expect(outcome.droppedItems == 0)
            #expect(outcome.droppedRelations == 0)
            #expect(outcome.solverDroppedItems != nil)
            #expect(store.layoutURL(for: outcome).lastPathComponent.hasSuffix("--scripted_one--intent.layout.json"))
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
            #expect(layout.provenance.path == .intent)
            #expect(layout.provenance.model == "scripted:one")
            #expect(layout.items.allSatisfy { $0.placedBy == .solver })
            #expect(FileManager.default.fileExists(atPath: store.planURL(for: outcome).path))
        }
        #expect(model.requests.allSatisfy { $0.instructions == IntentPrompt.instructions })
        #expect(try await ledger.subscriptionCallsUsed == 2)
        #expect(try store.runInfo().path == "intent")

        // A rerun finds every case done.
        let again = try await runner(
            cases: [officeCase("office-small--a"), officeCase("office-small--b")], model: model, store: store,
            ledger: ledger, path: .intent
        ).run { _ in }
        #expect(again == .completed)
        #expect(model.requests.count == 2)
    }

    @Test func intentPathRecordsWhyTheSolverPlacedNothing() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "nothing")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        // Case a: a desk wider than any wall. Case b: an answer whose every item is unknown, so no solver runs.
        let wide = ScriptedProposals.officeSmallIntent.replacingOccurrences(
            of: #""minimumWidth": 1.0, "maximumWidth": 1.4"#, with: #""minimumWidth": 5.8, "maximumWidth": 5.9"#)
        let unknown = ScriptedProposals.officeSmallIntent.replacingOccurrences(
            of: #""kind": "(desk|deskChair|bookshelf|tableLamp|ceilingLight)""#, with: #""kind": "hovercraft""#,
            options: .regularExpression)
        #expect(wide != ScriptedProposals.officeSmallIntent)
        let model = ScriptedLanguageModel { request in
            .text(request.prompt.contains("Case office-small--a") ? wide : unknown)
        }
        let status = try await runner(
            cases: [officeCase("office-small--a"), officeCase("office-small--b")], model: model, store: store,
            ledger: ledger, path: .intent
        ).run { _ in }
        #expect(status == .completed)
        let outcomes = Dictionary(uniqueKeysWithValues: store.outcomes().map { ($0.caseID, $0) })

        let unplaced = try #require(outcomes["office-small--a"])
        #expect(!unplaced.generated)
        #expect(!unplaced.passed)
        #expect(unplaced.record.failure?.kind == .answer)
        #expect(unplaced.record.failure?.message.contains("solver placed no layout") == true)
        #expect(
            unplaced.record.failure?.message.contains("desk-1") == true, "\(unplaced.record.failure?.message ?? "")")
        #expect(unplaced.record.solverSeconds != nil)
        #expect(unplaced.droppedRelations == 0)
        #expect(unplaced.countsForModel)

        let unconverted = try #require(outcomes["office-small--b"])
        #expect(!unconverted.generated)
        #expect(unconverted.record.failure?.kind == .answer)
        #expect(unconverted.record.failure?.message.contains("no items") == true)
        #expect(unconverted.record.solverSeconds == nil)
        #expect(unconverted.droppedItems == 5)
        #expect(unconverted.droppedRelations == 4)
        #expect(unconverted.record.issues.contains { $0.path == "/items/0/kind" })
        // Both are the model's unusable answers: counted, never retried.
        #expect(try await ledger.subscriptionCallsUsed == 2)
        #expect(!unplaced.needsRetry && !unconverted.needsRetry)
    }

    @Test func resumeRefusesAChangedPath() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "direct")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        _ = try await runner(
            cases: [livingRectCase("living-rect--a")], model: scriptedModel(), store: store, ledger: ledger,
            path: .direct
        ).run { _ in }
        await #expect {
            _ = try await runner(
                cases: [livingRectCase("living-rect--a")], model: scriptedModel(), store: store, ledger: ledger,
                path: .intent, allowPromptChange: true
            ).run { _ in }
        } throws: { error in
            (error as? EvalRunError) == .settingDiffers(setting: "path", recorded: "direct", requested: "intent")
        }
        #expect(try await ledger.subscriptionCallsUsed == 1)

        // A `run.json` written before the path was recorded reads as the direct path, so its resume on the direct path
        // goes on and on the intent path is refused.
        var info = try JSONSerialization.jsonObject(with: Data(contentsOf: store.runInfoURL)) as! [String: Any]
        #expect(info["path"] as? String == "direct")
        info["path"] = nil
        try JSONSerialization.data(withJSONObject: info).write(to: store.runInfoURL)
        #expect(try store.runInfo().path == "direct")
        await #expect(throws: EvalRunError.self) {
            _ = try await runner(
                cases: [livingRectCase("living-rect--a")], model: scriptedModel(), store: store, ledger: ledger,
                path: .intent
            ).run { _ in }
        }
        let status = try await runner(
            cases: [livingRectCase("living-rect--a")], model: scriptedModel(), store: store, ledger: ledger,
            path: .direct
        ).run { _ in }
        #expect(status == .completed)
    }

    @Test func promptRecordDigestsThePathsPrompt() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        let evalCase = officeCase("office-small--a")
        let room = try fixtures.room("office-small")
        for path in EvalPath.allCases {
            let store = try EvalRunStore.newRun(in: directory, name: path.rawValue)
            let model = ScriptedLanguageModel { _ in
                .text(path == .intent ? ScriptedProposals.officeSmallIntent : ScriptedProposals.livingRect)
            }
            _ = try await runner(cases: [evalCase], model: model, store: store, ledger: ledger, path: path).run { _ in }
            let template = path == .intent ? IntentPrompt.templateText : DirectLayoutPrompt.templateText
            let caseText =
                path == .intent
                ? IntentPrompt.caseText(room: room, brief: evalCase.brief)
                : DirectLayoutPrompt.caseText(room: room, brief: evalCase.brief)
            let record = try #require(try store.runInfo().prompts.first)
            #expect(record.templateDigest == PromptRecord.digest(template), "\(path)")
            #expect(record.caseDigests == [evalCase.id: PromptRecord.digest(caseText)], "\(path)")
            #expect(try String(contentsOf: store.promptTemplateURL(for: record), encoding: .utf8) == template)
        }
        #expect(PromptRecord.digest(IntentPrompt.templateText) != PromptRecord.digest(DirectLayoutPrompt.templateText))
    }

    @Test func directPathIsUnchanged() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "direct")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        // The runner's default path is the direct one.
        let status = try await EvalRunner(
            cases: [livingRectCase("living-rect--a")], models: [descriptor("scripted:one", model: scriptedModel())],
            fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false, planSVG: FakePlanSVG()
        ).run { _ in }
        #expect(status == .completed)

        // Every key an outcome, its record and `run.json` wrote before the intent path, and no other but `path`.
        let line = try #require(
            try String(contentsOf: store.resultsURL, encoding: .utf8).split(separator: "\n").first)
        let outcome = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(
            Set(outcome.keys) == [
                "attempt", "caseID", "droppedItems", "generated", "hardFailuresByRule", "hardValid", "meetsThreshold",
                "missingFocalPoints", "missingKinds", "missingRules", "missingZones", "model", "passed", "path",
                "rationale", "record", "report", "requiredKindsPresent", "requiredZonesCovered", "softScore",
                "unzonedKinds",
            ])
        let record = try #require(outcome["record"] as? [String: Any])
        #expect(
            Set(record.keys) == [
                "cachedInputTokens", "inputTokens", "issues", "latencySeconds", "model", "outputTokens", "path",
                "rawJSON", "reasoningTokens", "startedAt",
            ])
        #expect(outcome["path"] as? String == "direct")
        let info = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: store.runInfoURL)) as? [String: Any])
        #expect(
            Set(info.keys) == [
                "attachPlanImage", "cases", "models", "name", "path", "prompts", "schemaVersion", "startedAt", "status",
            ])
        #expect(info["path"] as? String == "direct")
        let decoded = try #require(store.outcomes().first)
        #expect(store.layoutURL(for: decoded).lastPathComponent == "living-rect--a--scripted_one.layout.json")
        #expect(decoded.droppedRelations == nil && decoded.solverDroppedItems == nil)
        #expect(
            try store.runInfo().prompts.first?.templateDigest == PromptRecord.digest(DirectLayoutPrompt.templateText))
    }

    @Test func comparisonSaysWhenPathsOrPromptsDiffer() {
        func run(path: String, digest: Character) -> RunInfo {
            RunInfo(
                name: "run", startedAt: Date(timeIntervalSince1970: 0), models: ["m"], cases: [],
                attachPlanImage: false,
                prompts: [
                    PromptRecord(
                        templateDigest: String(repeating: digest, count: 64), caseDigests: [:], commit: nil,
                        recordedAt: Date(timeIntervalSince1970: 0))
                ], path: path)
        }
        let direct = run(path: "direct", digest: "a")
        let intent = run(path: "intent", digest: "b")
        let across = RunComparison.compare([], [], firstRun: direct, secondRun: intent)
        #expect(across.pathNote?.contains("the direct path and the second the intent path") == true, "\(across)")
        #expect(across.markdown.contains(across.pathNote!))
        #expect(across.markdown.contains("different prompts"))

        let same = RunComparison.compare([], [], firstRun: direct, secondRun: direct)
        #expect(same.pathNote == nil)
        #expect(same.markdown.contains("Both runs used the same prompt"))
        #expect(RunComparison.compare([], []).pathNote == nil)
    }

    @Test func solvesInARunNeverOverlap() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "serial")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.officeSmallIntent) }
        // Three calls at once, each answering at once, so every solve would start together if nothing held them back.
        var runner = EvalRunner(
            cases: ["a", "b", "c"].map { officeCase("office-small--\($0)") },
            models: [descriptor("scripted:one", model: model, concurrency: 3)], fixtures: fixtures, store: store,
            ledger: ledger, attachPlanImage: false, path: .intent, solverOptions: options)
        let state = Mutex((running: 0, most: 0, solves: 0))
        runner.onSolve = { started in
            state.withLock { state in
                if started {
                    state.running += 1
                    state.solves += 1
                    state.most = max(state.most, state.running)
                } else {
                    state.running -= 1
                }
            }
        }
        #expect(try await runner.run { _ in } == .completed)
        let seen = state.withLock { $0 }
        #expect(seen.solves == 3)
        #expect(seen.most == 1)
        #expect(seen.running == 0)
        #expect(store.outcomes().allSatisfy { $0.generated })
    }

    @Test func aSolveThatLeftItemsOutSaysWhyInItsOutcome() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "reasons")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.officeSmallIntentWithAWideShelf) }
        _ = try await runner(
            cases: [officeCase("office-small--a")], model: model, store: store, ledger: ledger, path: .intent
        ).run { _ in }
        let outcome = try #require(store.outcomes().first)
        #expect(outcome.generated, "\(outcome.record.failure?.message ?? "")")
        #expect(outcome.solverDroppedItems == 1)
        // The stored outcome says why the optional shelf is missing.
        let reason = try #require(outcome.record.issues.first { $0.path == "/items/bookshelf-2" })
        #expect(!reason.problem.isEmpty)
    }

    @Test func aCallWhoseSolveWasCanceledIsCountedAsAnswered() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "canceled")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: 10)
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.officeSmallIntent) }
        var runner = runner(
            cases: [officeCase("office-small--a")], model: model, store: store, ledger: ledger, path: .intent)
        // The call's task is canceled as its solve starts, as Ctrl-C would cancel it: the model has answered.
        runner.onSolve = { started in
            if started { withUnsafeCurrentTask { $0?.cancel() } }
        }
        _ = try await runner.run { _ in }
        let entries = try await ledger.entries
        #expect(entries.map(\.outcome) == [.succeeded])
        // The stopped call is not stored, so a resume runs it again.
        #expect(store.outcomes().isEmpty)
    }
}
