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
    /// The prompts the run's passes used, oldest first. A resume with a different prompt is refused unless it is
    /// allowed, and then adds a record, so more than one means the run mixes outcomes from several prompts. Empty for
    /// a run made before prompts were recorded.
    public var prompts: [PromptRecord]
    /// For a run made from another run's recorded layouts rather than from model calls, such as `atelier eval repair`'s,
    /// the source run's directory name; `nil` for a run of model calls.
    public var derivedFrom: String?
    /// The path the run's model calls take (`EvalPath`'s raw value): `direct` or `intent`. A resume must use it.
    /// Decoded as `direct` when absent, since every run before the intent path was on the direct path.
    public var path: String
    /// Whether the run's prompts carry the design playbook (`atelier eval run --playbook on`); `nil`, and absent from
    /// the file, when they do not, which is how every run before the playbook reads.
    public var playbook: Bool?
    /// The design profiles each case was run under, in order, `none` for no profile (`--profile`, `--profiles all`);
    /// `nil`, and absent from the file, for a run with no profile flag, which reads as `["none"]`.
    public var profiles: [String]?
    /// Whether the run's prompts ask for window coverings (`atelier eval run --coverings`); `nil`, and absent from
    /// the file, when they do not. A run derived from another carries this, `includeAppearance` and `includeFinishes`
    /// as its source has them, a critiqued run's included, since its layouts were made with them (decision 1508).
    public var includeCoverings: Bool?
    /// Whether the critic of a critiqued run could add an item (`atelier eval critique --critic-adds`; decision 1217);
    /// `nil`, and absent from the file, when it could not.
    public var criticAdds: Bool?
    /// Whether the run's prompts were asked to say what each room looks like (`atelier eval run --appearance`; decision
    /// 1269), which `--finishes` asks for too; `nil`, and absent from the file, when they were not. A room with nothing
    /// recorded has the same prompt either way.
    public var includeAppearance: Bool?
    /// Whether the run's prompts ask for wall and floor finishes (`atelier eval run --finishes`; decision 1269); a
    /// run that does records `includeAppearance` too. `nil`, and absent from the file, when they do not.
    public var includeFinishes: Bool?

    public init(
        schemaVersion: Int = 1,
        name: String,
        startedAt: Date,
        models: [String],
        cases: [EvalCase],
        attachPlanImage: Bool,
        status: RunStatus? = nil,
        prompts: [PromptRecord] = [],
        derivedFrom: String? = nil,
        path: String = EvalPath.direct.rawValue,
        playbook: Bool? = nil,
        profiles: [String]? = nil,
        includeCoverings: Bool? = nil,
        criticAdds: Bool? = nil,
        includeAppearance: Bool? = nil,
        includeFinishes: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.startedAt = startedAt
        self.models = models
        self.cases = cases
        self.attachPlanImage = attachPlanImage
        self.status = status
        self.prompts = prompts
        self.derivedFrom = derivedFrom
        self.path = path
        self.playbook = playbook
        self.profiles = profiles
        self.includeCoverings = includeCoverings
        self.criticAdds = criticAdds
        self.includeAppearance = includeAppearance
        self.includeFinishes = includeFinishes
    }

    /// Whether the run's prompts carry the playbook: `playbook`, read as `false` when absent.
    public var usesPlaybook: Bool { playbook ?? false }

    /// Whether the run's prompts ask for window coverings: `includeCoverings`, read as `false` when absent.
    public var usesCoverings: Bool { includeCoverings ?? false }

    /// Whether the run was made with `--appearance` or `--finishes`: `includeAppearance`, read as `false` when absent.
    public var usesAppearance: Bool { includeAppearance ?? false }

    /// Whether the run's prompts ask for wall and floor finishes: `includeFinishes`, read as `false` when absent.
    public var usesFinishes: Bool { includeFinishes ?? false }

    /// The profiles the run's cases were run under, `none` for no profile: `profiles`, read as `["none"]` when absent.
    public var profileSet: [String] { profiles ?? [RunInfo.noProfile] }

    /// The name `profiles` gives to no profile.
    public static let noProfile = "none"

    /// Decodes every field as written, but a model named twice only once (decision 1670); a `run.json` written before
    /// prompts were recorded has none, one of model calls no `derivedFrom`, one written before the intent path no
    /// `path`, which reads as `direct`, and one written before the playbook no `playbook` or `profiles`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var seen = Set<String>()
        self.init(
            schemaVersion: try container.decode(Int.self, forKey: .schemaVersion),
            name: try container.decode(String.self, forKey: .name),
            startedAt: try container.decode(Date.self, forKey: .startedAt),
            models: try container.decode([String].self, forKey: .models).filter { seen.insert($0).inserted },
            cases: try container.decode([EvalCase].self, forKey: .cases),
            attachPlanImage: try container.decode(Bool.self, forKey: .attachPlanImage),
            status: try container.decodeIfPresent(RunStatus.self, forKey: .status),
            prompts: try container.decodeIfPresent([PromptRecord].self, forKey: .prompts) ?? [],
            derivedFrom: try container.decodeIfPresent(String.self, forKey: .derivedFrom),
            path: try container.decodeIfPresent(String.self, forKey: .path) ?? EvalPath.direct.rawValue,
            playbook: try container.decodeIfPresent(Bool.self, forKey: .playbook),
            profiles: try container.decodeIfPresent([String].self, forKey: .profiles),
            includeCoverings: try container.decodeIfPresent(Bool.self, forKey: .includeCoverings),
            criticAdds: try container.decodeIfPresent(Bool.self, forKey: .criticAdds),
            includeAppearance: try container.decodeIfPresent(Bool.self, forKey: .includeAppearance),
            includeFinishes: try container.decodeIfPresent(Bool.self, forKey: .includeFinishes))
    }
}

/// One eval run's directory: `<data>/evals/<timestamp>-<name>/` with `run.json`, `results.jsonl` (one outcome per
/// line), `layouts/<case>--<model>.layout.json`, `plans/<case>--<model>.svg`, `report.html`, and the prompts it used,
/// `prompts/template-<digest>.txt` and `prompts/<case>-<digest>.txt` (the digest's first 12 hex digits).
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

    /// Where the prompt template `record` names is stored.
    public func promptTemplateURL(for record: PromptRecord) -> URL {
        root.appending(path: "prompts/template-\(PromptRecord.short(record.templateDigest)).txt")
    }

    /// Where the prompt of case `caseID` with `digest` is stored.
    public func casePromptURL(caseID: String, digest: String) -> URL {
        root.appending(path: "prompts/\(caseID)-\(PromptRecord.short(digest)).txt")
    }

    /// Writes the prompt template and each case's prompt text, `texts` by case ID, where `record` names them. A file
    /// already there holds the same text, since its name carries the digest, and is left alone.
    public func writePrompts(_ record: PromptRecord, template: String, texts: [String: String]) throws {
        var files = [(promptTemplateURL(for: record), template)]
        for (caseID, text) in texts {
            guard let digest = record.caseDigests[caseID] else { continue }
            files.append((casePromptURL(caseID: caseID, digest: digest), text))
        }
        try FileManager.default.createDirectory(
            at: root.appending(path: "prompts"), withIntermediateDirectories: true)
        for (url, text) in files where !FileManager.default.fileExists(atPath: url.path) {
            try Data(text.utf8).write(to: url, options: .atomic)
        }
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
