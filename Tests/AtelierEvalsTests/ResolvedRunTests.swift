import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Testing

@testable import AtelierEvals

/// An intent run's recorded answers converted and solved again (`ResolvedRun`), with no model call. Small solver
/// options, since a debug build solves far more slowly than a release one.
struct ResolvedRunTests {
    private let options = SolverOptions(
        count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)

    private func officeCase(_ id: String) -> EvalCase {
        EvalCase(
            id: id, room: "office-small",
            brief: DesignBrief(
                text: "Case \(id): a quiet office for video calls.", roomType: .homeOffice, requiredZones: [.work],
                requiredKinds: [.desk, .deskChair], keptItems: []),
            minimumSoftScore: 0)
    }

    /// An intent run of two cases by a scripted model, the second a failed call.
    private func intentRun(in data: URL, ledger: BudgetLedger) async throws -> EvalRunStore {
        let store = try EvalRunStore.newRun(in: data, name: "intent")
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("office-small--b")
                ? .failure(ModelFailure()) : .text(ScriptedProposals.officeSmallIntent)
        }
        let status = try await EvalRunner(
            cases: [officeCase("office-small--a"), officeCase("office-small--b")],
            models: [descriptor("scripted:one", model: model)], fixtures: fixtures, store: store, ledger: ledger,
            attachPlanImage: false, planSVG: FakePlanSVG(), path: .intent, solverOptions: options
        ).run { _ in }
        #expect(status == .completedWithErrors)
        return store
    }

    @Test func resolvingWithTheSameBuildReproducesTheRun() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let ledgerURL = data.appending(path: "evals/ledger.json")
        let ledger = BudgetLedger(url: ledgerURL, cap: 10)
        let source = try await intentRun(in: data, ledger: ledger)
        let ledgerBefore = try Data(contentsOf: ledgerURL)
        let sourceBefore = try Data(contentsOf: source.resultsURL)
        let destination = try EvalRunStore.newRun(in: data, name: "resolved")

        let outcomes = try await ResolvedRun.make(
            from: source, into: destination, fixtures: fixtures, options: options, planSVG: FakePlanSVG())

        let recorded = source.outcomes()
        #expect(outcomes.map(\.caseID) == recorded.map(\.caseID))
        for (again, before) in zip(outcomes, recorded) {
            #expect(again.path == "intent-resolved" && again.record.path == "intent-resolved")
            #expect(again.model == before.model && again.attempt == before.attempt)
            #expect(again.generated == before.generated && again.passed == before.passed)
            #expect(again.softScore == before.softScore)
            #expect(again.droppedItems == before.droppedItems && again.droppedRelations == before.droppedRelations)
            #expect(again.record.latencySeconds == before.record.latencySeconds)
            #expect(again.record.inputTokens == before.record.inputTokens)
            #expect(again.record.rawJSON == before.record.rawJSON)
            #expect((again.record.solverSeconds != nil) == (before.record.solverSeconds != nil))
            #expect(again.record.failure?.kind == before.record.failure?.kind)
            guard again.generated else { continue }
            let layouts = try [destination.layoutURL(for: again), source.layoutURL(for: before)].map {
                try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: $0))
            }
            #expect(layouts[0].items == layouts[1].items)
            #expect(destination.layoutURL(for: again).lastPathComponent.hasSuffix("--intent-resolved.layout.json"))
        }
        let info = try destination.runInfo()
        #expect(info.path == "intent-resolved")
        #expect(info.derivedFrom == source.root.lastPathComponent)
        #expect(info.prompts == (try source.runInfo()).prompts)
        #expect(info.status == .completed)
        // No call, no ledger entry, and the source untouched.
        #expect(try Data(contentsOf: ledgerURL) == ledgerBefore)
        #expect(try Data(contentsOf: source.resultsURL) == sourceBefore)
    }

    /// `ResolvedRun` neither carries a run's playbook nor a case's profile into the re-solve, so it refuses a run made
    /// with either rather than solve every answer with no profile and let one case's profile outcomes overwrite each
    /// other.
    @Test(arguments: [(true, nil), (false, ["classical", "none"]), (true, ["japandi"])] as [(Bool, [String]?)])
    func anIntentRunWithThePlaybookOrProfilesIsNotResolved(playbook: Bool, profiles: [String]?) async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try EvalRunStore.newRun(in: data, name: "intent")
        try source.writeRunInfo(
            RunInfo(
                name: "intent", startedAt: Date(), models: ["scripted:one"], cases: [officeCase("office-small--a")],
                attachPlanImage: false, path: "intent", playbook: playbook ? true : nil, profiles: profiles))
        let destination = try EvalRunStore.newRun(in: data, name: "resolved")
        await #expect {
            try await ResolvedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        } throws: { error in
            String(describing: error).contains("cannot be re-solved yet")
        }
        #expect(!FileManager.default.fileExists(atPath: destination.root.appending(path: "run.json").path))
    }

    /// A run that names only `none` was run with no profile, and is re-solved as any other.
    @Test func anIntentRunUnderNoProfileIsResolved() async throws {
        #expect(
            ResolvedRun.refusal(
                for: RunInfo(
                    name: "intent", startedAt: Date(), models: [], cases: [], attachPlanImage: false, path: "intent",
                    playbook: false, profiles: [RunInfo.noProfile])) == nil)
    }

    @Test func aDirectRunIsNotResolved() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        let destination = try EvalRunStore.newRun(in: data, name: "resolved")
        await #expect(throws: ResolvedRun.Failure.self) {
            try await ResolvedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        }
    }
}
