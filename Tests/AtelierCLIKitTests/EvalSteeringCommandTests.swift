import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier eval judge` and `atelier eval steering`, with a scripted judge, on a made-up run in a temporary data
/// directory.
@Suite(.serialized) struct EvalSteeringCommandTests {
    private var playbookRoot: URL { fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook") }

    private func environment(data: URL, model: ScriptedLanguageModel?) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_PLAYBOOK_DIR": playbookRoot.path,
            ],
            knownModels: ["scripted:judge"],
            resolveModel: { name in
                guard let model, name == "scripted:judge" else {
                    throw ArgumentParser.ValidationError("Unknown model \(name).")
                }
                return ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model }
            })
    }

    /// A run of one case in `living-rect` under japandi and none, one valid layout each.
    private func sourceRun(in data: URL) throws -> EvalRunStore {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try fixtures.room("living-rect")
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
        let playbook = try Playbook.load(from: playbookRoot)
        for (profileID, variant) in [("japandi", "no-lamps"), (nil, "good")] as [(String?, String)] {
            let layout = try fixtures.layout(room: "living-rect", variant: variant)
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

    @Test func evalJudgeWritesItsResultAndSteeringReadsIt() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let order = JudgePrompt.order(count: 2, seed: 3, caseIndex: 0).map { ["japandi", "none"][$0] }
        let answer =
            #"{"assignments": [{"layout": "A", "profile": "\#(order[0])"}, {"layout": "B", "profile": "\#(order[1])"}], "#
            + #""rationale": "One is sparer."}"#
        let model = ScriptedLanguageModel(responses: [answer])
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Judge.parse([source.root.path, "--model", "scripted:judge", "--seed", "3"])
                .execute(console: captured.console)
        }
        #expect(status == .completed)
        let output = captured.outputText
        #expect(output.contains("living-rect--family-movie-nights  scripted:one  2 of 2 correct"), "\(output)")
        #expect(output.contains("Correct: 2 of 2 over 1 cases"), "\(output)")
        let url = JudgeRun.resultURL(in: source, judge: "scripted:judge", seed: 3)
        #expect(FileManager.default.fileExists(atPath: url.path))
        let ledger = BudgetLedger(url: data.appendingPathComponent("evals/ledger.json"), cap: nil)
        #expect(try await ledger.subscriptionCallsUsed == 1)

        let markdownURL = data.appendingPathComponent("steering.md")
        let written = CapturedConsole()
        try CommandEnvironment.$current.withValue(environment(data: data, model: nil)) {
            try EvalCommand.Steering.parse([
                source.root.path, "--judge", url.path, "--output", markdownURL.path,
            ]).execute(console: written.console)
        }
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        #expect(markdown.contains("### Fit to its own profile"))
        #expect(markdown.contains("## Blind judge"))
        #expect(markdown.contains("| scripted:judge | 3 | completed | 1 | 2 of 2 |"), "\(markdown)")
    }

    @Test func evalJudgeExitsTwoOnAnUnknownModel() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: nil)) {
                _ = try await EvalCommand.Judge.parse([source.root.path, "--model", "no-such-model"])
                    .execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        #expect(!FileManager.default.fileExists(atPath: source.root.appendingPathComponent("steering").path))
        // A judge file that is not one is a usage error too.
        #expect {
            try CommandEnvironment.$current.withValue(environment(data: data, model: nil)) {
                try EvalCommand.Steering.parse([source.root.path, "--judge", source.runInfoURL.path])
                    .execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
    }

    @Test func evalJudgeExitsThreeAtASpentBudgetAndResumesWithoutDiscarding() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let order = JudgePrompt.order(count: 2, seed: 1, caseIndex: 0).map { ["japandi", "none"][$0] }
        let answer =
            #"{"assignments": [{"layout": "A", "profile": "\#(order[0])"}, {"layout": "B", "profile": "\#(order[1])"}], "#
            + #""rationale": "One is sparer."}"#
        let model = ScriptedLanguageModel(responses: [answer])
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Judge.parse([source.root.path, "--model", "scripted:judge", "--cap", "0"])
                .execute(console: CapturedConsole().console)
        }
        #expect(status == .stoppedAtBudget)
        #expect(EvalCommand.Run.exitCode(for: status) == ExitCode(3))
        #expect(model.requests.isEmpty)

        // The stored result is in the way: refused without --resume, exit 2, before any call.
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                _ = try await EvalCommand.Judge.parse([source.root.path, "--model", "scripted:judge"])
                    .execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        #expect(model.requests.isEmpty)

        let captured = CapturedConsole()
        let resumed = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Judge.parse([source.root.path, "--model", "scripted:judge", "--resume"])
                .execute(console: captured.console)
        }
        #expect(resumed == .completed)
        #expect(model.requests.count == 1)
        #expect(captured.outputText.contains("Correct: 2 of 2 over 1 cases"), "\(captured.outputText)")
    }

    @Test func evalJudgeExitsFiveAtAUsageLimit() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let model = ScriptedLanguageModel { _ in .failure(JudgeUsageLimit()) }
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Judge.parse([source.root.path, "--model", "scripted:judge"])
                .execute(console: CapturedConsole().console)
        }
        #expect(status == .stoppedAtLimit)
        #expect(EvalCommand.Run.exitCode(for: status) == ExitCode(5))
        let ledger = BudgetLedger(url: data.appendingPathComponent("evals/ledger.json"), cap: nil)
        #expect(try await ledger.subscriptionCallsUsed == 0)
    }
}

/// The judge's vendor usage limit: no model work was done.
private struct JudgeUsageLimit: GenerationFailureClassifying, CustomStringConvertible {
    var failureKind: GenerationRecord.Failure.Kind { .limit }
    var rawAnswer: String? { nil }
    var precedesModelCall: Bool { true }
    var description: String { "You've hit your usage limit." }
}
