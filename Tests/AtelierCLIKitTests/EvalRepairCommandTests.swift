import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier eval repair` and the pooled `atelier eval summary`, on made-up run directories in a temporary data
/// directory. No model is called.
struct EvalRepairCommandTests {
    private func environment(data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
            ],
            knownModels: [],
            resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
    }

    /// A run holding one outcome for `layout`, a variant of `living-rect`.
    private func sourceRun(in data: URL, name: String, variant: String) throws -> EvalRunStore {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: variant)
        let evalCase = EvalCase(
            id: "living-rect--\(variant)", room: "living-rect",
            brief: DesignBrief(
                text: "A living room.", roomType: .livingRoom, requiredZones: [], requiredKinds: [.sofa],
                keptItems: []),
            minimumSoftScore: 0)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let store = try EvalRunStore.newRun(in: data, name: name, date: date)
        try store.writeRunInfo(
            RunInfo(
                name: name, startedAt: date, models: ["scripted:one"], cases: [evalCase], attachPlanImage: false,
                status: .completed))
        let outcome = CaseOutcome(
            evalCase: evalCase,
            generated: GeneratedLayout(
                layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout),
                record: GenerationRecord(model: "scripted:one", path: "direct", startedAt: date, latencySeconds: 30)))
        try store.write(layout: layout, svg: nil, for: outcome)
        try store.append(outcome)
        return store
    }

    @Test func evalRepairWritesARunAndPrintsVerdicts() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data, name: "baseline", variant: "sofa-through-wall")
        let captured = CapturedConsole()
        try CommandEnvironment.$current.withValue(environment(data: data)) {
            try EvalCommand.Repair.parse([source.root.path]).execute(console: captured.console)
        }
        let output = captured.outputText
        #expect(
            output.contains("living-rect--sofa-through-wall  scripted:one  FAIL (invalid: containment) → PASS"),
            "\(output)")
        #expect(output.contains("moved 1, turned 0, 0′ 4″"), "\(output)")
        #expect(output.contains("Verdicts that changed on rescoring: none"), "\(output)")
        #expect(output.contains("direct-repaired"), "\(output)")
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
            .filter { $0.hasSuffix("-baseline-repaired") }
        #expect(runs.count == 1)
        let repaired = EvalRunStore(root: data.appendingPathComponent("evals/\(try #require(runs.first))"))
        #expect(repaired.outcomes().count == 2)
        #expect(try repaired.runInfo().derivedFrom == source.root.lastPathComponent)
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
    }

    @Test func evalRepairExitsTwoOnAMissingRun() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        #expect {
            try CommandEnvironment.$current.withValue(environment(data: data)) {
                try EvalCommand.Repair.parse([data.appendingPathComponent("no-such-run").path])
                    .execute(console: captured.console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
    }

    @Test func summaryAcceptsSeveralRuns() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let first = try sourceRun(in: data, name: "repeat-1", variant: "good")
        let second = try sourceRun(in: data, name: "repeat-2", variant: "sofa-through-wall")
        let output = data.appendingPathComponent("summary.md")
        try await EvalCommand.Summary.parse([first.root.path, second.root.path, "--output", output.path]).run()
        let markdown = try String(contentsOf: output, encoding: .utf8)
        #expect(markdown.contains("repeat-1") && markdown.contains("repeat-2"), "\(markdown)")
        #expect(markdown.contains("1 of 2 (50%)"), "\(markdown)")
        // One run still works as before.
        try await EvalCommand.Summary.parse([first.root.path, "--output", output.path]).run()
        #expect(try String(contentsOf: output, encoding: .utf8).hasPrefix("# Eval run repeat-1\n"))
    }

    @Test func summaryAndCompareKeepOneProfile() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let first = try sourceRun(in: data, name: "repeat-1", variant: "good")
        let second = try sourceRun(in: data, name: "repeat-2", variant: "sofa-through-wall")
        let output = data.appendingPathComponent("summary.md")
        // A run without profiles holds only no-profile outcomes, so `--profile none` keeps them all.
        try await EvalCommand.Summary.parse(
            [first.root.path, second.root.path, "--output", output.path, "--profile", "none"]
        ).run()
        #expect(try String(contentsOf: output, encoding: .utf8).contains("1 of 2 (50%)"))
        // A profile neither run ran is refused, naming the run.
        await #expect {
            try await EvalCommand.Summary.parse(
                [first.root.path, second.root.path, "--output", output.path, "--profile", "japandi"]
            ).run()
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2 && "\(error)".contains("repeat-1")
        }
        await #expect {
            try await EvalCommand.Compare.parse([first.root.path, second.root.path, "--profile", "japandi"]).run()
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        try await EvalCommand.Compare.parse([first.root.path, second.root.path, "--profile", "none"]).run()
    }
}
