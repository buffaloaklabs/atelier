import ArgumentParser
import AtelierCore
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier eval solve`, the solver on the hand-written intents, in a temporary data directory. No model is called.
struct EvalSolveCommandTests {
    private func environment(data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
                "ATELIER_PLAYBOOK_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
                    .path,
            ],
            knownModels: [],
            resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
    }

    @Test func evalSolveExitsTwoOnAnUnknownCase() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await EvalCommand.Solve.parse(["--cases", "no-such-case"]).execute(console: captured.console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        // Nothing was written: no run directory, no ledger.
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals").path))
    }

    @Test func evalSolveWritesARunWithNoLedger() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        var command = try EvalCommand.Solve.parse(["--cases", "office-small--video-calls", "--name", "hand"])
        command.options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await command.execute(console: captured.console)
        }
        let output = captured.outputText
        #expect(output.contains("office-small--video-calls  none  "), "\(output)")
        #expect(output.contains("none (solver-hand-intent)"), "\(output)")
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
        #expect(runs.count == 1 && runs[0].hasSuffix("-hand"), "\(runs)")
        let store = EvalRunStore(root: data.appendingPathComponent("evals/\(runs[0])"))
        #expect(store.outcomes().count == 1)
        #expect(try store.runInfo().path == "solver-hand-intent")
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
    }
    /// Until outcomes carry a profile of their own (Task 14), one run is written per profile, its name the run's name
    /// with the profile's ID appended, and each outcome's layout and report name its profile.
    @Test func evalSolveRecordsAProfilePerOutcome() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        var command = try EvalCommand.Solve.parse([
            "--cases", "office-small--video-calls", "--name", "hand", "--profile", "japandi", "--profile",
            "eclectic-bohemian",
        ])
        command.options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await command.execute(console: captured.console)
        }
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
            .sorted()
        #expect(runs.count == 2, "\(runs)")
        for id in ["eclectic-bohemian", "japandi"] {
            let run = try #require(runs.first { $0.hasSuffix("-hand-\(id)") }, "\(runs)")
            let store = EvalRunStore(root: data.appendingPathComponent("evals/\(run)"))
            let outcome = try #require(store.outcomes().first)
            #expect(store.outcomes().count == 1)
            #expect(outcome.report?.profileID == id, "\(id)")
            #expect(outcome.report?.softScoreWithoutDeferrals != nil)
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
            #expect(layout.provenance.profileID == id)
        }
        #expect(captured.outputText.contains("within japandi"), "\(captured.outputText)")
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
    }

    @Test func evalSolveExitsTwoOnAnUnknownProfile() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await EvalCommand.Solve.parse(["--cases", "office-small--video-calls", "--profile", "no-such"])
                    .execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals").path))
    }
}

extension EvalSolveCommandTests {
    @Test func evalResolveExitsTwoOnADirectRun() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try EvalRunStore.newRun(in: data, name: "direct")
        try store.writeRunInfo(
            RunInfo(name: "direct", startedAt: Date(), models: [], cases: [], attachPlanImage: false, path: "direct"))
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await EvalCommand.Resolve.parse([store.root.path]).execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
        #expect(runs.count == 1, "\(runs)")
    }

    @Test func evalResolveExitsTwoOnAnIntentRunWithProfiles() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try EvalRunStore.newRun(in: data, name: "intent")
        try store.writeRunInfo(
            RunInfo(
                name: "intent", startedAt: Date(), models: ["scripted:one"], cases: [], attachPlanImage: false,
                path: "intent", playbook: true, profiles: ["classical", "none"]))
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data)) {
                try await EvalCommand.Resolve.parse([store.root.path]).execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2 && String(describing: error).contains("cannot be re-solved yet")
        }
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
        #expect(runs.count == 1, "\(runs)")
    }

    /// An intent run with no outcomes is enough to check what the command writes; `ResolvedRunTests` checks what it
    /// solves.
    @Test func evalResolveWritesAnIntentResolvedRunWithNoLedger() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let store = try EvalRunStore.newRun(in: data, name: "intent")
        try store.writeRunInfo(
            RunInfo(
                name: "intent", startedAt: Date(), models: ["scripted:one"], cases: [], attachPlanImage: false,
                path: "intent"))
        var command = try EvalCommand.Resolve.parse([store.root.path, "--name", "again"])
        command.options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await command.execute(console: captured.console)
        }
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
        let again = try #require(runs.first { $0.hasSuffix("-again") })
        let resolved = EvalRunStore(root: data.appendingPathComponent("evals/\(again)"))
        #expect(try resolved.runInfo().path == "intent-resolved")
        #expect(try resolved.runInfo().name == again)
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
    }
}

extension EvalSolveCommandTests {
    @Test func evalResolveNamesItsRunWithoutTheSourcesTimestamp() {
        #expect(EvalCommand.Resolve.defaultName(source: "20261001-080352-intent-opus-1") == "intent-opus-1-resolved")
        #expect(EvalCommand.Resolve.defaultName(source: "intent") == "intent-resolved")
    }
}
