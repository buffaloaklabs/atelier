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

    /// A run of one case in `living-rect` under japandi and none, one valid layout each, and with `withMidCentury`
    /// under mid-century modern as well.
    private func sourceRun(in data: URL, withMidCentury: Bool = false) throws -> EvalRunStore {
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
                status: .completed, playbook: true,
                profiles: withMidCentury ? ["japandi", "mid-century-modern", "none"] : ["japandi", "none"]))
        let playbook = try Playbook.load(from: playbookRoot)
        var layouts: [(String?, String)] = [("japandi", "no-lamps"), (nil, "good")]
        if withMidCentury { layouts.append(("mid-century-modern", "everything-on-one-side")) }
        for (profileID, variant) in layouts {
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

extension EvalSteeringCommandTests {
    /// The answer naming each layout right, for `labels` shown at `seed`'s first case.
    private func rightAnswer(_ labels: [String], seed: UInt64) -> String {
        let order = JudgePrompt.order(count: labels.count, seed: seed, caseIndex: 0).map { labels[$0] }
        let assignments = zip(JudgePrompt.letters(labels.count), order).map {
            #"{"layout": "\#($0)", "profile": "\#($1)"}"#
        }
        return #"{"assignments": [\#(assignments.joined(separator: ", "))], "rationale": "Plain."}"#
    }

    @Test func evalJudgeJudgesEachSubsetIntoItsOwnFile() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data, withMidCentury: true)
        let file = data.appendingPathComponent("subsets.txt")
        try "# made up\nmid-century-modern,none\njapandi,none # again below\n".write(
            to: file, atomically: true, encoding: .utf8)
        let model = ScriptedLanguageModel(responses: [
            rightAnswer(["japandi", "none"], seed: 1), rightAnswer(["mid-century-modern", "none"], seed: 1),
        ])
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Judge.parse([
                source.root.path, "--model", "scripted:judge", "--profiles", "none,japandi", "--profiles-file",
                file.path,
            ]).execute(console: captured.console)
        }
        #expect(status == .completed)
        // Two subsets, the repeated one judged once, each a call of two layouts.
        #expect(model.requests.count == 2)
        let output = captured.outputText
        #expect(output.contains("seed 1 on japandi, none;"), "\(output)")
        #expect(output.contains("living-rect--family-movie-nights  scripted:one  2 of 2 correct"), "\(output)")
        let steering = source.root.appendingPathComponent("steering")
        let names = try FileManager.default.contentsOfDirectory(atPath: steering.path).filter { $0.hasSuffix(".json") }
        #expect(
            Set(names) == [
                "judge-scripted_judge-1--japandi+none.json", "judge-scripted_judge-1--mid-century-modern+none.json",
            ])

        // Run again without --resume: the stored results are in the way, exit 2, before any call.
        let again = ScriptedLanguageModel(responses: [])
        await #expect {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: again)) {
                _ = try await EvalCommand.Judge.parse([
                    source.root.path, "--model", "scripted:judge", "--profiles", "japandi,mid-century-modern",
                    "--profiles", "japandi,none",
                ]).execute(console: CapturedConsole().console)
            }
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
        }
        #expect(again.requests.isEmpty)
        #expect(
            !FileManager.default.fileExists(
                atPath: steering.appendingPathComponent("judge-scripted_judge-1--japandi+mid-century-modern.json").path)
        )
    }

    @Test func evalJudgeRefusesABadSubsetBeforeAnyCall() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try sourceRun(in: data)
        let model = ScriptedLanguageModel(responses: [])
        for profiles in ["japandi,art-deco", "japandi", "japandi,japandi"] {
            await #expect {
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    _ = try await EvalCommand.Judge.parse([
                        source.root.path, "--model", "scripted:judge", "--profiles", "japandi,none", "--profiles",
                        profiles,
                    ]).execute(console: CapturedConsole().console)
                }
            } throws: { error in
                AtelierCommand.exitStatus(for: error) == 2
            }
        }
        #expect(model.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: source.root.appendingPathComponent("steering").path))
    }
}

/// The judge's vendor usage limit: no model work was done.
private struct JudgeUsageLimit: GenerationFailureClassifying, CustomStringConvertible {
    var failureKind: GenerationRecord.Failure.Kind { .limit }
    var rawAnswer: String? { nil }
    var precedesModelCall: Bool { true }
    var description: String { "You've hit your usage limit." }
}
