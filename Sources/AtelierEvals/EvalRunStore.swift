import AtelierCore
import Foundation

/// What a run was asked to do, written to `run.json`.
public struct RunInfo: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var name: String
    public var startedAt: Date
    /// Model registry names, in the order given.
    public var models: [String]
    public var cases: [EvalCase]
    public var attachPlanImage: Bool
    /// How the last pass over the run ended; nil while it is running.
    public var status: RunStatus?

    public init(
        schemaVersion: Int = 1,
        name: String,
        startedAt: Date,
        models: [String],
        cases: [EvalCase],
        attachPlanImage: Bool,
        status: RunStatus? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.startedAt = startedAt
        self.models = models
        self.cases = cases
        self.attachPlanImage = attachPlanImage
        self.status = status
    }
}

/// One eval run's directory: `<data>/evals/<timestamp>-<name>/` with `run.json`, `results.jsonl` (one outcome per
/// line), `layouts/<case>--<model>.layout.json`, `plans/<case>--<model>.svg` and `report.html`.
///
/// Writes are not synchronized: one writer at a time, which is how `EvalRunner` uses it.
public struct EvalRunStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// A new, empty run directory under `<dataDirectory>/evals/`, named for `date` in UTC and `name` (reduced to
    /// letters, digits, dots and dashes). A name already taken gets a numeric suffix.
    public static func newRun(in dataDirectory: URL, name: String, date: Date = Date()) throws -> EvalRunStore {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(
            format: "%04d%02d%02d-%02d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
            parts.minute ?? 0, parts.second ?? 0)
        let base = "\(stamp)-\(safeName(name))"
        let evals = dataDirectory.appending(path: "evals")
        try FileManager.default.createDirectory(at: evals, withIntermediateDirectories: true)
        var candidate = evals.appending(path: base)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = evals.appending(path: "\(base)-\(suffix)")
            suffix += 1
        }
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false)
        return EvalRunStore(root: candidate)
    }

    public var runInfoURL: URL { root.appending(path: "run.json") }
    public var resultsURL: URL { root.appending(path: "results.jsonl") }
    public var reportURL: URL { root.appending(path: "report.html") }
    public var ratingsURL: URL { root.appending(path: "ratings.json") }

    public func layoutURL(for outcome: CaseOutcome) -> URL {
        root.appending(path: "layouts/\(outcome.fileStem).layout.json")
    }

    public func planURL(for outcome: CaseOutcome) -> URL {
        root.appending(path: "plans/\(outcome.fileStem).svg")
    }

    public func writeRunInfo(_ info: RunInfo) throws {
        try ContractCoding.encoder.encode(info).write(to: runInfoURL, options: .atomic)
    }

    public func runInfo() throws -> RunInfo {
        try ContractCoding.decoder.decode(RunInfo.self, from: Data(contentsOf: runInfoURL))
    }

    /// Adds `outcome` as one line of `results.jsonl`, on a new line even when the last one was cut short.
    public func append(_ outcome: CaseOutcome) throws {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(outcome)
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: resultsURL.path) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: resultsURL.path, contents: nil)
        }
        let handle = try FileHandle(forUpdating: resultsURL)
        defer { try? handle.close() }
        // A line cut short by a crash has no newline; start this one on a line of its own.
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if handle.readData(ofLength: 1) != Data([0x0A]) { line.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line)
    }

    /// Every outcome in `results.jsonl`, the latest for each case, model and path, in the order each first appeared.
    /// A line that does not decode, such as one cut short by a crash, is skipped.
    public func outcomes() -> [CaseOutcome] {
        guard let data = try? Data(contentsOf: resultsURL) else { return [] }
        let decoder = ContractCoding.decoder
        var order: [String] = []
        var latest: [String: CaseOutcome] = [:]
        for line in data.split(separator: 0x0A) {
            guard let outcome = try? decoder.decode(CaseOutcome.self, from: Data(line)) else { continue }
            if latest.updateValue(outcome, forKey: outcome.key) == nil { order.append(outcome.key) }
        }
        return order.compactMap { latest[$0] }
    }

    /// Writes the layout, and its plan when there is one, where `layoutURL(for:)` and `planURL(for:)` say.
    public func write(layout: Layout, svg: String?, for outcome: CaseOutcome) throws {
        let layoutURL = layoutURL(for: outcome)
        try FileManager.default.createDirectory(
            at: layoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(layout).write(to: layoutURL, options: .atomic)
        guard let svg else { return }
        let planURL = planURL(for: outcome)
        try FileManager.default.createDirectory(
            at: planURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(svg.utf8).write(to: planURL, options: .atomic)
    }

    /// Writes `report.html` from the run's `run.json`, its outcomes and its plans.
    public func writeReport() throws {
        let outcomes = outcomes()
        let html = HTMLReport.render(
            run: try runInfo(), summaries: EvalMetrics.summarize(outcomes), outcomes: outcomes, plans: plans())
        try Data(html.utf8).write(to: reportURL, options: .atomic)
    }

    /// Every stored plan's SVG text, keyed by its outcome's `fileStem`.
    public func plans() -> [String: String] {
        var plans: [String: String] = [:]
        for outcome in outcomes() {
            if let svg = try? String(contentsOf: planURL(for: outcome), encoding: .utf8) {
                plans[outcome.fileStem] = svg
            }
        }
        return plans
    }

    /// `name` with everything but letters, digits, dots and dashes turned into dashes.
    static func safeName(_ name: String) -> String {
        String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "-" })
    }
}

extension CaseOutcome {
    /// What identifies an outcome within a run: its case, model and path.
    public var key: String {
        CaseOutcome.key(caseID: caseID, model: model, path: path)
    }

    /// The outcome's file name without extension: `<case>--<model>`, plus `--<path>` for paths other than `direct`,
    /// with every character but letters, digits, dots and dashes in the model name turned into `_`.
    public var fileStem: String {
        let safeModel = String(
            model.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
        return path == "direct" ? "\(caseID)--\(safeModel)" : "\(caseID)--\(safeModel)--\(path)"
    }
}
