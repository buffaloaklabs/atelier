import AtelierCore
import AtelierDesigner
import CryptoKit
import Foundation
import Testing

@testable import AtelierEvals

/// A scripted run directory for repair: made-up layouts from the fixtures, never a recorded run.
enum ScriptedRun {
    static let model = "scripted:one"
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// A case in `living-rect` with no checks beyond its brief's.
    static func evalCase(_ id: String, expectedRules: [RuleID] = []) -> EvalCase {
        var evalCase = livingRectCase(id)
        evalCase.brief.requiredKinds = [.sofa]
        evalCase.brief.requiredZones = []
        evalCase.expectedRules = expectedRules
        return evalCase
    }

    /// An outcome for `layout`, scored with this build, as if the model had returned it in `latency` seconds.
    static func outcome(
        _ evalCase: EvalCase, layout: Layout?, latency: Double = 40, failure: GenerationRecord.Failure? = nil
    ) throws -> CaseOutcome {
        let room = try fixtures.room(evalCase.room)
        let report = layout.map { RuleCatalog.standard.evaluate(room: room, layout: $0) }
        let record = GenerationRecord(
            model: model, path: "direct", startedAt: date, latencySeconds: latency, inputTokens: 1000,
            outputTokens: 500, failure: failure)
        return CaseOutcome(
            evalCase: evalCase, generated: GeneratedLayout(layout: layout, report: report, record: record))
    }

    /// A run directory under `data/evals/` holding `outcomes` for `cases`, their layouts written beside them.
    static func source(
        in data: URL, name: String = "source", cases: [EvalCase], outcomes: [(CaseOutcome, Layout?)],
        prompts: [PromptRecord] = []
    ) throws -> EvalRunStore {
        let store = try EvalRunStore.newRun(in: data, name: name, date: date)
        try store.writeRunInfo(
            RunInfo(
                name: name, startedAt: date, models: [model], cases: cases, attachPlanImage: false,
                status: .completed, prompts: prompts))
        for (outcome, layout) in outcomes {
            if let layout { try store.write(layout: layout, svg: nil, for: outcome) }
            try store.append(outcome)
        }
        return store
    }

    static func fixtureLayout(_ variant: String) throws -> Layout {
        try fixtures.layout(room: "living-rect", variant: variant)
    }

    /// A source with three outcomes: a valid layout, one that fails `containment` and repair fixes, and a timeout.
    static func threeOutcomes(in data: URL) throws -> (EvalRunStore, [EvalCase]) {
        let cases = [evalCase("living-rect--good"), evalCase("living-rect--wall"), evalCase("living-rect--slow")]
        let good = try fixtureLayout("good")
        let wall = try fixtureLayout("sofa-through-wall")
        let outcomes = [
            (try outcome(cases[0], layout: good), good),
            (try outcome(cases[1], layout: wall), wall),
            (
                try outcome(
                    cases[2], layout: nil, latency: 1200,
                    failure: GenerationRecord.Failure(kind: .timeout, message: "ran to the limit")), nil
            ),
        ]
        return (try source(in: data, cases: cases, outcomes: outcomes), cases)
    }

    /// Every file under `root` with the SHA-256 of its bytes.
    static func digests(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
            else { continue }
            let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            result[url.path.replacingOccurrences(of: root.path, with: "")] = digest
        }
        return result
    }
}

struct RepairedRunTests {
    @Test func repairedRunHasBothPathsForEveryOutcome() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        let destination = try EvalRunStore.newRun(in: data, name: "source-repaired", date: ScriptedRun.date)
        let result = try RepairedRun.make(
            from: source, into: destination, fixtures: fixtures, planSVG: RenderedPlanSVG())
        #expect(
            result.outcomes.map(\.path) == [
                "direct", "direct-repaired", "direct", "direct-repaired", "direct",
                "direct-repaired",
            ])
        #expect(destination.outcomes() == result.outcomes)
        let wall = try #require(result.outcomes.first { $0.caseID == "living-rect--wall" && $0.path == "direct" })
        let repaired = try #require(
            result.outcomes.first { $0.caseID == "living-rect--wall" && $0.path == "direct-repaired" })
        #expect(!wall.hardValid && repaired.hardValid)
        #expect(wall.repair == nil)
        let summary = try #require(repaired.repair)
        #expect(summary.itemsMoved == 1 && summary.rejection == nil)
        #expect(isClose(summary.totalDisplacement, 0.10, within: 0.01))
        // Both layouts and both plans are written, and run.json records where the run came from.
        #expect(FileManager.default.fileExists(atPath: destination.layoutURL(for: repaired).path))
        #expect(FileManager.default.fileExists(atPath: destination.planURL(for: repaired).path))
        #expect(FileManager.default.fileExists(atPath: destination.layoutURL(for: wall).path))
        let info = try destination.runInfo()
        #expect(info.derivedFrom == source.root.lastPathComponent)
        #expect(info.cases == (try source.runInfo()).cases)
        #expect(info.models == [ScriptedRun.model])
        #expect(FileManager.default.fileExists(atPath: destination.reportURL.path))
        let html = try String(contentsOf: destination.reportURL, encoding: .utf8)
        #expect(html.contains("Repair moved 1 item"), "repair's card")
    }

    @Test func outcomesWithoutALayoutKeepTheirFailureOnBothPaths() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        let result = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        let slow = result.outcomes.filter { $0.caseID == "living-rect--slow" }
        #expect(slow.count == 2)
        let original = try #require(source.outcomes().first { $0.caseID == "living-rect--slow" })
        for outcome in slow {
            var expected = original
            expected.path = outcome.path
            expected.record.path = outcome.path
            #expect(outcome == expected)
            #expect(outcome.timedOut && outcome.countsForModel)
        }
        let summaries = EvalMetrics.summarize(result.outcomes)
        #expect(summaries.map(\.scored) == [3, 3])
    }

    @Test func repairedRunUsesTheSourcesRecordedCases() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        // The recorded case has no expected rules. Judged by today's case, which expects `diningClearance`, the good
        // living room would fail; judged by the recorded one, it passes.
        let recorded = ScriptedRun.evalCase("living-rect--good")
        let good = try ScriptedRun.fixtureLayout("good")
        let source = try ScriptedRun.source(
            in: data, cases: [recorded], outcomes: [(try ScriptedRun.outcome(recorded, layout: good), good)])
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        let result = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        #expect(result.outcomes.allSatisfy { $0.passed && $0.missingRules.isEmpty })
        var today = recorded
        today.expectedRules = ["diningClearance"]
        let rejudged = CaseOutcome(
            evalCase: today,
            generated: GeneratedLayout(
                layout: good,
                report: RuleCatalog.standard.evaluate(room: try fixtures.room("living-rect"), layout: good),
                record: result.outcomes[0].record))
        #expect(!rejudged.passed)
    }

    @Test func repairedRunRecordsEveryVerdictThatChangedOnRescoring() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let cases = [ScriptedRun.evalCase("living-rect--good"), ScriptedRun.evalCase("living-rect--wall")]
        let good = try ScriptedRun.fixtureLayout("good")
        let wall = try ScriptedRun.fixtureLayout("sofa-through-wall")
        // The good layout's recorded verdict says it failed `passageConnectivity`, as an older build might have.
        var stale = try ScriptedRun.outcome(cases[0], layout: good)
        stale.hardValid = false
        stale.passed = false
        stale.hardFailuresByRule = ["passageConnectivity": 1]
        let source = try ScriptedRun.source(
            in: data, cases: cases,
            outcomes: [(stale, good), (try ScriptedRun.outcome(cases[1], layout: wall), wall)])
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        let result = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        #expect(result.verdictChanges.count == 1)
        let change = try #require(result.verdictChanges.first)
        #expect(change.caseID == "living-rect--good" && change.model == ScriptedRun.model)
        #expect(change.recorded == "invalid: passageConnectivity")
        #expect(change.rescored == "passed")
    }

    @Test func repairedLatencyAddsTheRepairsSeconds() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        let result = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        for caseID in ["living-rect--good", "living-rect--wall"] {
            let direct = try #require(result.outcomes.first { $0.caseID == caseID && $0.path == "direct" })
            let repaired = try #require(result.outcomes.first { $0.caseID == caseID && $0.path == "direct-repaired" })
            let seconds = try #require(repaired.repair?.seconds)
            #expect(seconds > 0)
            #expect(isClose(repaired.record.latencySeconds, direct.record.latencySeconds + seconds, within: 1e-9))
            #expect(repaired.record.inputTokens == direct.record.inputTokens)
            #expect(repaired.record.outputTokens == direct.record.outputTokens)
            #expect(direct.record.latencySeconds == 40)
        }
    }

    @Test func repairedRunNeverTouchesTheLedger() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        _ = try RepairedRun.make(from: source, into: destination, fixtures: fixtures, planSVG: nil)
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "evals/ledger.json").path))
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "evals/ledger.json.lock").path))
    }

    @Test func sourceRunIsLeftUnchanged() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let (source, _) = try ScriptedRun.threeOutcomes(in: data)
        try source.writeReport()
        let before = try ScriptedRun.digests(source.root)
        let destination = try EvalRunStore.newRun(in: data, name: "repaired", date: ScriptedRun.date)
        _ = try RepairedRun.make(
            from: source, into: destination, fixtures: fixtures, planSVG: RenderedPlanSVG())
        #expect(try ScriptedRun.digests(source.root) == before)
        #expect(before.count >= 4)
    }
}

func isClose(_ a: Double, _ b: Double, within tolerance: Double) -> Bool {
    abs(a - b) <= tolerance
}
