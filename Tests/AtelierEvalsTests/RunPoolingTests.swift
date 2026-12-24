import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct RunPoolingTests {
    static func prompt(template: String, cases: [String: String]) -> PromptRecord {
        PromptRecord(templateDigest: template, caseDigests: cases, commit: nil, recordedAt: ScriptedRun.date)
    }

    /// A run named `name` with one outcome, the good living room, for `evalCase`.
    static func run(
        in data: URL, _ name: String, evalCase: EvalCase = ScriptedRun.evalCase("living-rect--good"),
        prompts: [PromptRecord] = []
    ) throws -> EvalRunStore {
        let good = try ScriptedRun.fixtureLayout("good")
        return try ScriptedRun.source(
            in: data, name: name, cases: [evalCase],
            outcomes: [(try ScriptedRun.outcome(evalCase, layout: good), good)],
            prompts: prompts)
    }

    @Test func poolingRefusesRunsWithDifferentPromptsOrChecks() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let a = try Self.run(in: data, "a", prompts: [Self.prompt(template: "t1", cases: ["living-rect--good": "c1"])])
        let sameTemplate = try Self.run(
            in: data, "b", prompts: [Self.prompt(template: "t1", cases: ["living-rect--good": "c1"])])
        let otherTemplate = try Self.run(
            in: data, "c", prompts: [Self.prompt(template: "t2", cases: ["living-rect--good": "c1"])])
        let otherCase = try Self.run(
            in: data, "d", prompts: [Self.prompt(template: "t1", cases: ["living-rect--good": "c2"])])
        var checked = ScriptedRun.evalCase("living-rect--good")
        checked.expectedRules = ["tvViewingDistance"]
        let otherChecks = try Self.run(
            in: data, "e", evalCase: checked,
            prompts: [Self.prompt(template: "t1", cases: ["living-rect--good": "c1"])])
        let unrecorded = try Self.run(in: data, "f")

        #expect(try RunPooling.pool([a, sameTemplate]).outcomes.count == 2)
        for other in [otherTemplate, otherCase, unrecorded] {
            #expect {
                try RunPooling.pool([a, other])
            } throws: { error in
                guard case RunPoolingError.promptsDiffer = error else { return false }
                return true
            }
        }
        #expect {
            try RunPooling.pool([a, otherChecks])
        } throws: { error in
            guard case RunPoolingError.checksDiffer(let caseID, _) = error else { return false }
            return caseID == "living-rect--good"
        }
        // The latest prompt record is the one compared: a run resumed onto the same prompt pools.
        let resumed = try Self.run(
            in: data, "g",
            prompts: [
                Self.prompt(template: "t0", cases: ["living-rect--good": "c0"]),
                Self.prompt(template: "t1", cases: ["living-rect--good": "c1"]),
            ])
        #expect(try RunPooling.pool([a, resumed]).runs.count == 2)
    }

    @Test func unrecordedPromptsPoolOnlyWithEachOtherAndSaySo() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let first = try Self.run(in: data, "repeat-1-opus")
        let second = try Self.run(in: data, "repeat-2-opus")
        let pooled = try RunPooling.pool([first, second])
        #expect(pooled.runs.map(\.name) == ["repeat-1-opus", "repeat-2-opus"])
        let markdown = EvalSummaryDocument.markdown(
            runs: pooled.runs, summaries: EvalMetrics.summarize(pooled.outcomes))
        #expect(markdown.contains("None of these 2 runs recorded its prompt"), "\(markdown)")
        #expect(markdown.contains("pooled on their names and dates"), "\(markdown)")
        #expect(markdown.contains("repeat-1-opus") && markdown.contains("repeat-2-opus"))
        let recorded = try Self.run(
            in: data, "recorded", prompts: [Self.prompt(template: "t1", cases: ["living-rect--good": "c1"])])
        #expect(throws: RunPoolingError.self) { try RunPooling.pool([first, recorded]) }

        // A run derived from one of them pools as its source would.
        let destination = try EvalRunStore.newRun(in: data, name: "repeat-1-opus-repaired", date: ScriptedRun.date)
        _ = try RepairedRun.make(from: first, into: destination, fixtures: fixtures, planSVG: nil)
        #expect(try RunPooling.pool([second, destination]).runs.count == 2)
        #expect(throws: RunPoolingError.self) { try RunPooling.pool([recorded, destination]) }
    }

    @Test func pooledSummaryCountsEverySample() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let runs = try (1...3).map { try Self.run(in: data, "repeat-\($0)") }
        let pooled = try RunPooling.pool(runs)
        let summaries = EvalMetrics.summarize(pooled.outcomes)
        #expect(summaries.count == 1)
        #expect(summaries[0].cases == 3 && summaries[0].scored == 3 && summaries[0].passed == 3)
        let markdown = EvalSummaryDocument.markdown(runs: pooled.runs, summaries: summaries)
        #expect(markdown.contains("3 of 3 (100%)"), "\(markdown)")
        // One run reads as it always has.
        let one = try runs[0].runInfo()
        #expect(
            EvalSummaryDocument.markdown(runs: [one], summaries: summaries)
                == EvalSummaryDocument.markdown(run: one, summaries: summaries))
        #expect(EvalSummaryDocument.markdown(run: one, summaries: summaries).hasPrefix("# Eval run repeat-1\n"))
    }
}

extension RunPoolingTests {
    /// The chunk B review's finding 14: two later runs that share a case the first lacks are compared too.
    @Test func poolingComparesEveryPairOfRuns() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let first = try Self.run(in: data, "a", evalCase: ScriptedRun.evalCase("living-rect--first"))
        let second = try Self.run(in: data, "b", evalCase: ScriptedRun.evalCase("living-rect--shared"))
        var checked = ScriptedRun.evalCase("living-rect--shared")
        checked.expectedRules = ["tvViewingDistance"]
        let third = try Self.run(in: data, "c", evalCase: checked)
        #expect {
            try RunPooling.pool([first, second, third])
        } throws: { error in
            guard case RunPoolingError.checksDiffer(let caseID, _) = error else { return false }
            return caseID == "living-rect--shared"
        }
    }

    /// A derived run keeps its source's start, so a pooled summary dates the samples, not the repair.
    @Test func aDerivedRunKeepsItsSourcesStart() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let source = try Self.run(in: data, "repeat-1")
        let destination = try EvalRunStore.newRun(in: data, name: "repeat-1-repaired", date: Date())
        _ = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        #expect(try destination.runInfo().startedAt == source.runInfo().startedAt)
    }

    /// Two runs whose prompts agree are still not pooled when only one asked, since a room with nothing recorded has the
    /// same prompt either way (decision 1269).
    @Test func poolingRefusesMixedAppearanceRuns() throws {
        try Self.expectMixedRunsRefused(setting: "appearance") { $0.includeAppearance = true }
    }

    @Test func poolingRefusesMixedFinishesRuns() throws {
        try Self.expectMixedRunsRefused(setting: "finishes") {
            // As `EvalRunner` writes a run that asks for finishes.
            $0.includeAppearance = true
            $0.includeFinishes = true
        }
    }

    /// A summary names what the designer was asked for besides furniture, one run's and pooled runs' alike, and a run
    /// that asked for nothing more reads as before (decision 1508).
    @Test func theSummaryNamesTheSettingsThatWereOn() {
        func info(_ name: String, _ change: (inout RunInfo) -> Void = { _ in }) -> RunInfo {
            var info = RunInfo(
                name: name, startedAt: ScriptedRun.date, models: ["m"], cases: [], attachPlanImage: false)
            change(&info)
            return info
        }
        #expect(!EvalSummaryDocument.markdown(run: info("plain"), summaries: []).contains("Settings on"))
        let coverings = EvalSummaryDocument.markdown(run: info("a") { $0.includeCoverings = true }, summaries: [])
        #expect(coverings.contains("\n\nSettings on: window coverings.\n\n"), "\(coverings)")
        let asked = ["a", "b"].map { name in
            info(name) {
                $0.includeAppearance = true
                $0.includeFinishes = true
            }
        }
        let pooled = EvalSummaryDocument.markdown(runs: asked, summaries: [])
        #expect(
            pooled.contains("\n\nSettings on: the room's appearance, wall and floor finishes.\n\n"), "\(pooled)")
    }

    private static func expectMixedRunsRefused(setting: String, turnOn: (inout RunInfo) -> Void) throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let prompts = [prompt(template: "t1", cases: ["living-rect--good": "c1"])]
        let plain = try run(in: data, "plain", prompts: prompts)
        let asked = try ["asked-1", "asked-2"].map { name in
            let store = try run(in: data, name, prompts: prompts)
            var info = try store.runInfo()
            turnOn(&info)
            try store.writeRunInfo(info)
            return store
        }
        #expect(try RunPooling.pool(asked).runs.count == 2)
        for (pair, detail) in [
            ([plain, asked[0]], "\(setting) off and on"), ([asked[0], plain], "\(setting) on and off"),
        ] {
            #expect {
                try RunPooling.pool(pair)
            } throws: { error in
                guard case RunPoolingError.settingsDiffer(_, _, let found) = error else { return false }
                return found == detail
            }
        }
    }
}
