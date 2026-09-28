// Model bake-off for Drawing Room: runs identical seeded trials of four design tasks against
// Private Cloud Compute and Claude, all through `LanguageModelSession`, and scores the replies.
//
// Usage (run the binary inside the built .app from a terminal):
//   ANTHROPIC_API_KEY=… ModelBakeoff [--trials N] [--contenders a,b] [--cases a,b] [--out DIR] [--images-only]

import Foundation
import FoundationModels

struct TrialResult: Codable, Sendable {
    var contender: String
    var testCase: String
    var trial: Int
    var ok: Bool
    var error: String?
    var checks: [Check]
    var score: Double
    var latencySeconds: Double
    var usage: Usage?
    var rawJSON: String?
}

func log(_ line: String) {
    print(line)
    fflush(stdout)
}

// MARK: - Arguments

var trialCount = 10
var contenders = Contender.allCases
var cases = BakeoffCase.allCases
var outDir = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "results")
var imagesOnly = false
var summarizeFrom: URL?
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    switch argument {
    case "--trials": trialCount = Int(arguments.next() ?? "") ?? trialCount
    case "--contenders": contenders = (arguments.next() ?? "").split(separator: ",").compactMap { Contender(rawValue: String($0)) }
    case "--cases": cases = (arguments.next() ?? "").split(separator: ",").compactMap { BakeoffCase(rawValue: String($0)) }
    case "--out": outDir = URL(filePath: arguments.next() ?? outDir.path())
    case "--images-only": imagesOnly = true
    case "--summarize": summarizeFrom = URL(filePath: arguments.next() ?? "")
    default:
        log("unknown argument \(argument)")
        exit(2)
    }
}

// With --summarize, the run directory is the one holding the saved results.
let runDir = summarizeFrom.map { $0.deletingLastPathComponent().deletingLastPathComponent() } ?? outDir.appending(path: Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-"))
try FileManager.default.createDirectory(at: runDir.appending(path: "raw"), withIntermediateDirectories: true)

// Save every plan image so a human (or Claude Code) can check the renderer's ground truth.
if summarizeFrom == nil, cases.contains(.planReading) {
    let imageDir = runDir.appending(path: "raw/plan-images")
    try FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
    for index in 0..<trialCount {
        if let image = BakeoffCase.planReading.trial(index).image, let png = pngData(image) {
            try png.write(to: imageDir.appending(path: "trial-\(index).png"))
        }
    }
}
if imagesOnly {
    log("wrote plan images to \(runDir.path())/raw/plan-images")
    exit(0)
}

let anthropicKey = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? ""
if anthropicKey.isEmpty, contenders.contains(where: \.needsAnthropicKey) {
    log("ANTHROPIC_API_KEY is not set; skipping Claude contenders")
    contenders.removeAll(where: \.needsAnthropicKey)
}

// MARK: - Run

if let summarizeFrom {
    let decoder = JSONDecoder()
    let lines = try String(contentsOf: summarizeFrom, encoding: .utf8).split(separator: "\n")
    let loaded = try lines.map { try decoder.decode(TrialResult.self, from: Data($0.utf8)) }
    contenders = Contender.allCases.filter { c in loaded.contains { $0.contender == c.rawValue } }
    cases = BakeoffCase.allCases.filter { c in loaded.contains { $0.testCase == c.rawValue } }
    trialCount = Set(loaded.map(\.trial)).count
    writeReport(loaded, rewriteResults: false)
    exit(0)
}

let prepared: [BakeoffCase: [Trial]] = Dictionary(uniqueKeysWithValues: cases.map { c in (c, (0..<trialCount).map { c.trial($0) }) })
var results: [TrialResult] = []

for contender in contenders {
    log("\n== \(contender.rawValue)")
    let jobs = cases.flatMap { c in (0..<trialCount).map { (c, $0) } }
    var next = jobs.makeIterator()
    await withTaskGroup(of: TrialResult.self) { group in
        func enqueue() {
            guard let (testCase, index) = next.next() else { return }
            let trial = prepared[testCase]![index]
            group.addTask {
                let clock = ContinuousClock()
                let start = clock.now
                do {
                    let (raw, usage, checks) = try await trial.run(contender, anthropicKey)
                    let elapsed = clock.now - start
                    let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    let passed = checks.filter(\.passed).count
                    return TrialResult(
                        contender: contender.rawValue, testCase: testCase.rawValue, trial: index, ok: true, checks: checks,
                        score: Double(passed) / Double(max(checks.count, 1)), latencySeconds: seconds, usage: usage, rawJSON: raw)
                } catch {
                    let elapsed = clock.now - start
                    let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    return TrialResult(
                        contender: contender.rawValue, testCase: testCase.rawValue, trial: index, ok: false,
                        error: String(reflecting: error), checks: [], score: 0, latencySeconds: seconds)
                }
            }
        }
        for _ in 0..<contender.concurrency { enqueue() }
        for await result in group {
            let failed = result.checks.filter { !$0.passed }.map(\.name)
            log(
                "  \(result.testCase)#\(result.trial) "
                    + (result.ok ? "score \(fmt(result.score))\(failed.isEmpty ? "" : " failed \(failed)")" : "ERROR \(result.error!.prefix(300))")
                    + " (\(fmt(result.latencySeconds)) s)")
            results.append(result)
            enqueue()
        }
    }
}

writeReport(results, rewriteResults: true)

// MARK: - Report

@MainActor func writeReport(_ results: [TrialResult], rewriteResults: Bool) {
    do { try writeReportThrowing(results, rewriteResults: rewriteResults) } catch { log("report failed: \(error)") }
}

@MainActor func writeReportThrowing(_ results: [TrialResult], rewriteResults: Bool) throws {
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
let jsonl = try results.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
if rewriteResults { try jsonl.write(to: runDir.appending(path: "raw/results.jsonl"), atomically: true, encoding: .utf8) }

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

var summary = "# Model bake-off — \(Date.now.formatted(.iso8601))\n\n\(trialCount) trials per case.\n\n"
summary += "| Contender | Case | Mean score | All checks passed | Errors | Median latency (s) | Mean tokens in/out/reasoning |\n"
summary += "|---|---|---|---|---|---|---|\n"
for contender in contenders {
    for testCase in cases {
        let rows = results.filter { $0.contender == contender.rawValue && $0.testCase == testCase.rawValue }
        let ok = rows.filter(\.ok)
        let mean = rows.map(\.score).reduce(0, +) / Double(max(rows.count, 1))
        let perfect = ok.filter { $0.score == 1 }.count
        let tokens = ok.compactMap(\.usage)
        let avg = { (f: (Usage) -> Int) in tokens.isEmpty ? 0 : tokens.map(f).reduce(0, +) / tokens.count }
        summary += "| \(contender.rawValue) | \(testCase.rawValue) | \(fmt(mean)) | \(perfect)/\(rows.count) | \(rows.count - ok.count) | "
        summary += "\(fmt(median(ok.map(\.latencySeconds)))) | \(avg(\.inputTokens))/\(avg(\.outputTokens))/\(avg(\.reasoningTokens)) |\n"
    }
}
summary += "\n## Pass rate per check\n\n| Contender | Case | Check | Passed |\n|---|---|---|---|\n"
for contender in contenders {
    for testCase in cases {
        let rows = results.filter { $0.contender == contender.rawValue && $0.testCase == testCase.rawValue && $0.ok }
        var names: [String] = []
        for name in rows.flatMap({ $0.checks.map(\.name) }) where !names.contains(name) { names.append(name) }
        for name in names {
            let relevant = rows.flatMap { $0.checks.filter { $0.name == name } }
            summary += "| \(contender.rawValue) | \(testCase.rawValue) | \(name) | \(relevant.filter(\.passed).count)/\(relevant.count) |\n"
        }
    }
}
try summary.write(to: runDir.appending(path: "summary.md"), atomically: true, encoding: .utf8)
log("\n" + summary)
log("results: \(runDir.path())")
}
