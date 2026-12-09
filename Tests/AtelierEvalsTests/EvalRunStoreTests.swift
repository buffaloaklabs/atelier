import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct EvalRunStoreTests {
    @Test func newRunLivesUnderEvalsWithATimestamp() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let store = try EvalRunStore.newRun(in: directory, name: "night one", date: date)
        #expect(store.root.deletingLastPathComponent().path == directory.appending(path: "evals").path)
        #expect(store.root.lastPathComponent == "20260921-141320-night-one")
        #expect(store.reportURL == store.root.appending(path: "report.html"))
        let again = try EvalRunStore.newRun(in: directory, name: "night one", date: date)
        #expect(again.root != store.root)
    }

    @Test func appendedOutcomesComeBackAndACorruptLineIsSkipped() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EvalRunStore(root: directory)
        #expect(store.outcomes().isEmpty)
        let record = GenerationRecord(
            model: "m", path: "direct", startedAt: Date(timeIntervalSince1970: 1_790_000_000), latencySeconds: 2,
            failure: transport("boom"))
        let outcome = CaseOutcome(
            evalCase: livingRectCase("living-rect--a"),
            generated: GeneratedLayout(layout: nil, report: nil, record: record))
        try store.append(outcome)
        let handle = try FileHandle(forWritingTo: store.resultsURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"caseID": "trunc"#.utf8))
        try handle.close()
        #expect(store.outcomes() == [outcome])

        // The next outcome starts on its own line rather than joining the cut-off one.
        var next = outcome
        next.caseID = "living-rect--b"
        try store.append(next)
        #expect(store.outcomes() == [outcome, next])
        let lines = try String(contentsOf: store.resultsURL, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 3)
    }

    @Test func laterOutcomeForTheSameKeyReplacesTheEarlier() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EvalRunStore(root: directory)
        let started = Date(timeIntervalSince1970: 1_790_000_000)
        let failed = CaseOutcome(
            evalCase: livingRectCase("living-rect--a"),
            generated: GeneratedLayout(
                layout: nil, report: nil,
                record: GenerationRecord(
                    model: "m", path: "direct", startedAt: started, latencySeconds: 1, failure: transport("x")))
        )
        var retried = failed
        retried.record.failure = nil
        retried.attempt = 2
        try store.append(failed)
        try store.append(retried)
        #expect(store.outcomes() == [retried])
    }

    /// A `run.json` written before decision 471 stored a canceled run's status as `cancelled`: it still loads, reads
    /// as `canceled` in the report, and is written back with only the new spelling.
    @Test func aRunWrittenWithTheOldCanceledSpellingStillLoads() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EvalRunStore(root: directory)
        let info = RunInfo(
            name: "night one", startedAt: Date(timeIntervalSince1970: 1_790_000_000), models: ["m"],
            cases: [livingRectCase("living-rect--a")], attachPlanImage: false, status: .canceled)
        try store.writeRunInfo(info)
        let written = try String(contentsOf: store.runInfoURL, encoding: .utf8)
        #expect(written.contains(#""status" : "canceled""#))
        try Data(written.replacingOccurrences(of: #""canceled""#, with: #""cancelled""#).utf8)
            .write(to: store.runInfoURL)

        let read = try store.runInfo()
        #expect(read.status == .canceled)
        #expect(read == info)
        try store.writeReport()
        let report = try String(contentsOf: store.reportURL, encoding: .utf8)
        #expect(report.contains("Status: canceled."))
        #expect(!report.contains("cancelled"))

        try store.writeRunInfo(read)
        let rewritten = try String(contentsOf: store.runInfoURL, encoding: .utf8)
        #expect(rewritten.contains(#""status" : "canceled""#) && !rewritten.contains("cancelled"))
    }

    @Test func anUnknownRunStatusIsRefused() throws {
        let data = Data(#"["canceling"]"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([RunStatus].self, from: data) }
        #expect(
            try JSONDecoder().decode([RunStatus].self, from: Data(#"["cancelled", "completed"]"#.utf8)) == [
                .canceled, .completed,
            ])
    }
}
