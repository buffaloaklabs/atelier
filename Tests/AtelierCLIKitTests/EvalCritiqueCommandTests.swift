import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier eval critique`, with a scripted critic, on a made-up run in a temporary data directory.
@Suite(.serialized) struct EvalCritiqueCommandTests {
    private func environment(data: URL, model: ScriptedLanguageModel?) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_PLAYBOOK_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
                    .path,
            ],
            knownModels: ["scripted:critic"],
            resolveModel: { name in
                guard let model, name == "scripted:critic" else {
                    throw ArgumentParser.ValidationError("Unknown model \(name).")
                }
                return ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model }
            })
    }

    /// A run of `living-rect--family-movie-nights` holding the `good` layout under japandi and under no profile.
    private func sourceRun(in data: URL) throws -> EvalRunStore {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: "good")
        let evalCase = EvalCase(
            id: "living-rect--family-movie-nights", room: "living-rect",
            brief: DesignBrief(
                text: "Movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [.sofa],
                keptItems: []),
            minimumSoftScore: 0)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let store = try EvalRunStore.newRun(in: data, name: "profiles", date: date)
        try store.writeRunInfo(
            RunInfo(
                name: "profiles", startedAt: date, models: ["scripted:one"], cases: [evalCase], attachPlanImage: false,
                status: .completed, playbook: true, profiles: ["japandi", "none"]))
        let playbook = try Playbook.load(
            from: fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook"))
        for profileID in ["japandi", nil] as [String?] {
            let profile = profileID.flatMap { playbook.profile(id: $0) }
            var outcome = CaseOutcome(
                evalCase: evalCase,
                generated: GeneratedLayout(
                    layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile),
                    record: GenerationRecord(model: "scripted:one", path: "direct", startedAt: date, latencySeconds: 3))
            )
            outcome.profileID = profileID
            try store.write(layout: layout, svg: nil, for: outcome)
            try store.append(outcome)
        }
        return store
    }

    @Test func evalCritiqueExitsTwoOnAnUnknownModel() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let captured = CapturedConsole()
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: nil)) {
                _ = try await EvalCommand.Critique.parse([source.root.path, "--model", "no-such-model"])
                    .execute(console: captured.console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        // Nothing was made or counted.
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
        #expect(runs.filter { $0.hasSuffix("-critiqued") }.isEmpty)
        // Rounds outside 1 to 3 are refused while parsing.
        #expect(throws: (any Error).self) {
            try EvalCommand.Critique.parse([source.root.path, "--model", "scripted:critic", "--rounds", "4"])
        }
    }

    @Test func evalCritiqueWritesARunAndExitsZero() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("How to choose")
                ? .text(#"{"candidateID": "none", "rationale": "Plain is best here."}"#)
                : .text(#"{"keep": true, "rationale": "It works.", "revisions": []}"#)
        }
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Critique.parse([
                source.root.path, "--model", "scripted:critic", "--cases", "living-rect--*", "--rounds", "1",
            ]).execute(console: captured.console)
        }
        #expect(status == .completed)
        #expect(model.requests.count == 3)
        let output = captured.outputText
        #expect(output.contains("living-rect--family-movie-nights  scripted:one"), "\(output)")
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
            .filter { $0.hasSuffix("-profiles-critiqued") }
        #expect(runs.count == 1)
        let ledger = BudgetLedger(url: data.appendingPathComponent("evals/ledger.json"), cap: nil)
        #expect(try await ledger.subscriptionCallsUsed == 3)
    }

    /// `run.json` says `criticAdds` only for a run whose critic may add, whose recorded prompt then differs
    /// (decision 1217).
    @Test func criticAddsIsRecordedOnlyWhenOn() async throws {
        for adds in [false, true] {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let source = try sourceRun(in: data)
            let model = ScriptedLanguageModel { request in
                request.prompt.contains("How to choose")
                    ? .text(ScriptedCritiqueAnswers.choose("none")) : .text(ScriptedCritiqueAnswers.keep)
            }
            _ = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                try await EvalCommand.Critique.parse(
                    [source.root.path, "--model", "scripted:critic", "--rounds", "1", "--name", "adds"]
                        + (adds ? ["--critic-adds"] : [])
                ).execute(console: CapturedConsole().console)
            }
            let evals = data.appendingPathComponent("evals")
            let name = try #require(
                FileManager.default.contentsOfDirectory(atPath: evals.path).first { $0.hasSuffix("-adds") })
            let run = EvalRunStore(root: evals.appendingPathComponent(name))
            let info = try run.runInfo()
            #expect(info.criticAdds == (adds ? true : nil))
            let written = try String(contentsOf: run.root.appendingPathComponent("run.json"), encoding: .utf8)
            #expect(written.contains("criticAdds") == adds)
            #expect(
                info.prompts.map(\.templateDigest)
                    == [PromptRecord.digest(CritiquePrompt.templateText(allowAdds: adds))])
            let prompt = try #require(model.requests.first?.prompt)
            #expect(prompt.contains("An add names a kind of furniture and a zone") == adds)
        }
    }

    @Test func evalCritiqueExitsFourOnACriticSetupFailure() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let model = ScriptedLanguageModel { _ in .failure(NotLoggedIn()) }
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Critique.parse([source.root.path, "--model", "scripted:critic", "--rounds", "1"])
                .execute(console: captured.console)
        }
        #expect(status == .completedWithErrors)
        #expect(EvalCommand.Run.exitCode(for: status) == ExitCode(4))
        #expect(captured.outputText.contains("ERROR setup: Not logged in."), "\(captured.outputText)")
        let ledger = BudgetLedger(url: data.appendingPathComponent("evals/ledger.json"), cap: nil)
        #expect(try await ledger.subscriptionCallsUsed == 0)
    }
}

/// A critic whose CLI is not logged in: a `setup` failure before any request reaches the model.
private struct NotLoggedIn: GenerationFailureClassifying, CustomStringConvertible {
    var failureKind: GenerationRecord.Failure.Kind { .setup }
    var rawAnswer: String? { nil }
    var precedesModelCall: Bool { true }
    var description: String { "Not logged in. Run /login." }
}
