import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The solver on the hand-written intents (`SolverRun`), the comparison's control: no model, no ledger. Small solver
/// options, since a debug build solves far more slowly than a release one.
struct SolverRunTests {
    private let options = SolverOptions(
        count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)

    /// The checked-in cases named `ids`.
    private func cases(_ ids: [String]) throws -> [EvalCase] {
        let all = try EvalSuite.load(from: repositoryRoot.appending(path: "Evals/cases"), fixtures: fixtures)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    @Test func solverPathRecordsOneOutcomePerCase() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try EvalRunStore.newRun(in: data, name: "hand")
        let selected = try cases(["office-small--video-calls", "office-small--keeping-the-desk"])
        #expect(selected.count == 2)

        let outcomes = try await SolverRun.make(
            cases: selected, fixtures: fixtures, into: store, seed: 1, planSVG: FakePlanSVG(), options: options)

        #expect(outcomes.map(\.caseID) == selected.map(\.id))
        #expect(store.outcomes().map(\.key) == outcomes.map(\.key))
        #expect(store.outcomes().map(\.generated) == outcomes.map(\.generated))
        for outcome in outcomes {
            #expect(outcome.model == "none")
            #expect(outcome.path == "solver-hand-intent")
            #expect(outcome.record.path == "solver-hand-intent")
            #expect(outcome.generated, "\(outcome.record.failure?.message ?? "")")
            let seconds = try #require(outcome.record.solverSeconds)
            #expect(seconds >= 0)
            #expect(outcome.record.latencySeconds == seconds)
            #expect(outcome.record.inputTokens == 0 && outcome.record.outputTokens == 0)
            #expect(outcome.record.reasoningTokens == 0 && outcome.record.cachedInputTokens == 0)
            #expect(outcome.solverDroppedItems != nil)
            #expect(outcome.attempt == 1)
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
            #expect(layout.provenance.path == .intent)
            #expect(layout.provenance.model == nil)
            #expect(store.layoutURL(for: outcome).lastPathComponent.hasSuffix("--none--solver-hand-intent.layout.json"))
            #expect(FileManager.default.fileExists(atPath: store.planURL(for: outcome).path))
        }
        // The kept desk stays where the case put it.
        let keeping = try #require(outcomes.last)
        let kept = try #require(selected.last?.brief.keptItems.first)
        let keptLayout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: store.layoutURL(for: keeping)))
        let placed = try #require(keptLayout.items.first { $0.id == kept.id })
        #expect(placed.position == kept.position && placed.yawDegrees == kept.yawDegrees)

        let info = try store.runInfo()
        #expect(info.path == "solver-hand-intent")
        #expect(info.models == ["none"])
        #expect(info.cases == selected)
        #expect(info.status == .completed)
        #expect(info.prompts.isEmpty)
        let report = try String(contentsOf: store.reportURL, encoding: .utf8)
        #expect(report.contains("solver-hand-intent"))
    }

    @Test func solverPathRecordsWhyNothingWasReturned() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        // A fixture root of its own, whose intent asks for a desk wider than any wall of the office.
        let root = data.appending(path: "Fixtures")
        try FileManager.default.createDirectory(at: root.appending(path: "rooms"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "intents"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixtures.roomURL("office-small"), to: root.appending(path: "rooms/office-small.room.json"))
        let evalCase = try #require(try cases(["office-small--video-calls"]).first)
        var intent = try fixtures.intent(evalCase.id)
        let desk = try #require(intent.items.firstIndex { $0.kind == .desk })
        intent.items[desk].widthRange = LengthRange(min: 20, max: 21)
        try ContractCoding.encoder.encode(intent).write(to: root.appending(path: "intents/\(evalCase.id).intent.json"))
        let store = try EvalRunStore.newRun(in: data, name: "impossible")

        let outcomes = try await SolverRun.make(
            cases: [evalCase], fixtures: FixtureCatalog(root: root), into: store, seed: 1, planSVG: FakePlanSVG(),
            options: options)

        let outcome = try #require(outcomes.first)
        #expect(!outcome.generated)
        #expect(!outcome.passed)
        #expect(outcome.softScore == nil)
        #expect(outcome.record.solverSeconds != nil)
        let failure = try #require(outcome.record.failure)
        #expect(failure.kind == .answer)
        #expect(failure.message.hasPrefix("The solver placed no layout: "), "\(failure.message)")
        #expect(failure.message.contains("desk-1"), "\(failure.message)")
        #expect(!FileManager.default.fileExists(atPath: store.layoutURL(for: outcome).path))
        #expect(store.outcomes().map(\.key) == outcomes.map(\.key))
        #expect(store.outcomes().map(\.generated) == outcomes.map(\.generated))
    }

    @Test func solverPathNeverTouchesTheLedger() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let ledgerURL = data.appending(path: "evals/ledger.json")
        try FileManager.default.createDirectory(
            at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ledger = BudgetLedger(url: ledgerURL, cap: 10)
        try await ledger.recordManual(model: "scripted:one", billing: .subscription, note: "before the solver run")
        let before = try Data(contentsOf: ledgerURL)
        let store = try EvalRunStore.newRun(in: data, name: "hand")

        _ = try await SolverRun.make(
            cases: try cases(["office-small--video-calls"]), fixtures: fixtures, into: store, seed: 1, planSVG: nil,
            options: options)

        #expect(try Data(contentsOf: ledgerURL) == before)
        #expect(try await ledger.subscriptionCallsUsed == 1)
    }
}
