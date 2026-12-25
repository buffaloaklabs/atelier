import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier eval run --appearance --finishes` (decision 1269).
struct EvalCommandTests {
    private static let caseID = "living-rect--family-movie-nights"

    /// Runs `eval run` with `arguments` over `data`, on `model`.
    private func run(
        _ arguments: [String], data: URL, model: ScriptedLanguageModel, console: Console
    ) async throws -> RunStatus {
        let root = fixturesRoot.deletingLastPathComponent()
        let environment = CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": root.appendingPathComponent("Evals").path,
                "ATELIER_PLAYBOOK_DIR": root.appendingPathComponent("Playbook").path,
            ],
            knownModels: ["scripted:one"],
            resolveModel: { name in
                ModelDescriptor(name: name, billing: .subscription, concurrency: 2) { model }
            })
        return try await CommandEnvironment.$current.withValue(environment) {
            try await EvalCommand.Run.parse(
                ["--cases", Self.caseID, "--models", "scripted:one", "--no-image"] + arguments
            ).execute(console: console)
        }
    }

    private func store(named name: String, in data: URL) throws -> EvalRunStore {
        let evals = data.appendingPathComponent("evals")
        let directory = try #require(
            try FileManager.default.contentsOfDirectory(atPath: evals.path).first { $0.hasSuffix("-\(name)") })
        return EvalRunStore(root: evals.appendingPathComponent(directory))
    }

    /// Each repeated name would call every case again for an outcome that replaces the first (decision 1670).
    @Test(arguments: ["scripted:one,scripted:one", "scripted:one, scripted:two , scripted:one"])
    func aModelNamedTwiceIsRefusedBeforeAnyCall(models: String) async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ScriptedLanguageModel { _ in .failure(CocoaError(.fileReadUnknown)) }
        await #expect {
            _ = try await run(["--models", models], data: data, model: model, console: CapturedConsole().console)
        } throws: { error in
            EvalCommand.Run.exitCode(for: error) == .validationFailure
                && EvalCommand.Run.message(for: error).contains("--models names a model more than once.")
        }
        #expect(model.requests.isEmpty)
        // Neither a run directory nor a ledger was made.
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals").path))
        #expect(throws: Never.self) { try EvalCommand.Run.parse(["--models", "scripted:one,scripted:two"]) }
    }

    @Test func resumeKeepsTheRunsSettings() async throws {
        let plain = RunInfo(name: "plain", startedAt: Date(), models: ["m"], cases: [], attachPlanImage: false)
        let neither = try EvalCommand.Run.parse(["--models", "m"])
        let both = try EvalCommand.Run.parse(["--models", "m", "--appearance", "--finishes"])
        for (appearance, finishes) in [(false, false), (true, false), (false, true), (true, true)] {
            var previous = plain
            previous.includeAppearance = appearance ? true : nil
            previous.includeFinishes = finishes ? true : nil
            #expect(neither.appearanceSetting(resuming: previous) == appearance)
            #expect(neither.finishesSetting(resuming: previous) == finishes)
            #expect(both.appearanceSetting(resuming: previous) && both.finishesSetting(resuming: previous))
        }
        #expect(!neither.appearanceSetting(resuming: nil) && !neither.finishesSetting(resuming: nil))
        #expect(both.appearanceSetting(resuming: nil) && both.finishesSetting(resuming: nil))

        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        // Every call fails, so each resume calls the model again and its prompt can be read.
        func failing() -> ScriptedLanguageModel {
            ScriptedLanguageModel { _ in .failure(CocoaError(.fileReadUnknown)) }
        }
        let started = CapturedConsole()
        _ = try await run(
            ["--name", "asked", "--appearance", "--finishes"], data: data, model: failing(), console: started.console)
        #expect(started.outputText.contains(", appearance on, finishes on, in "), "\(started.outputText)")
        let asked = try store(named: "asked", in: data)
        #expect(try asked.runInfo().includeAppearance == true && asked.runInfo().includeFinishes == true)

        let model = failing()
        let resumed = CapturedConsole()
        _ = try await run(["--resume", asked.root.path], data: data, model: model, console: resumed.console)
        #expect(resumed.outputText.contains(", appearance on, finishes on, in "), "\(resumed.outputText)")
        #expect(model.requests.count == 1)
        #expect(model.requests.first?.prompt.contains("## Wall and floor colors") == true)
        #expect(try asked.runInfo().includeAppearance == true && asked.runInfo().includeFinishes == true)
    }

    @Test func finishesAloneSaysAndRecordsBoth() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let console = CapturedConsole()
        _ = try await run(
            ["--name", "finishes", "--finishes"], data: data,
            model: ScriptedLanguageModel { _ in .failure(CocoaError(.fileReadUnknown)) }, console: console.console)
        #expect(console.outputText.contains(", appearance on, finishes on, in "), "\(console.outputText)")
        let info = try store(named: "finishes", in: data).runInfo()
        #expect(info.includeAppearance == true && info.includeFinishes == true)
    }

    @Test(arguments: ["appearance", "finishes"])
    func aFlagTheRunWasNotStartedWithIsRefused(flag: String) async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let started = CapturedConsole()
        _ = try await run(
            ["--name", "plain"], data: data,
            model: ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }, console: started.console)
        #expect(!started.outputText.contains("appearance") && !started.outputText.contains("finishes"))
        let plain = try store(named: "plain", in: data)

        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        let refused = CapturedConsole()
        await #expect(throws: ExitCode(2)) {
            _ = try await run(
                ["--resume", plain.root.path, "--\(flag)"], data: data, model: model, console: refused.console)
        }
        #expect(refused.errorText.contains("\(flag) = off"), "\(refused.errorText)")
        #expect(model.requests.isEmpty)
    }
}
