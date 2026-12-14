import AtelierCore
import AtelierDesigner
import Foundation

/// Whether design profiles steer the layouts made under them (Task 15 of M3): how well each profile's layouts fit it
/// against the same cases' no-profile layouts, how far the layouts of one case differ against two no-profile samples of
/// it, and, with `JudgeRun`, whether a blind judge can tell them apart, against the exact chance level. No model call.
public enum Steering {
    /// Why steering cannot be measured.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    // MARK: - Chance

    /// The exact distribution of the total number of correct labels over `cases` cases, each assigned by a uniform
    /// random permutation of `labels` labels: per case, the number of fixed points `k` has probability
    /// `C(n, k) · D(n − k) / n!` (`D` the derangement numbers), and the cases' distributions are convolved.
    /// `distribution[t]` is the probability of `t` correct in all; `expected` its mean, which is `cases` (one per
    /// case) whenever `labels` is at least 1.
    public static func chance(cases: Int, labels: Int) -> (expected: Double, distribution: [Double]) {
        let one = fixedPoints(labels)
        var total = [1.0]
        for _ in 0..<max(cases, 0) {
            var next = [Double](repeating: 0, count: total.count + one.count - 1)
            for (i, a) in total.enumerated() where a > 0 {
                for (j, b) in one.enumerated() { next[i + j] += a * b }
            }
            total = next
        }
        let expected = total.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element }
        return (expected, total)
    }

    /// The probability of at least `correct` correct labels by chance (`chance(cases:labels:)`'s upper tail): 1 at 0
    /// or below, 0 above the most there can be.
    public static func pValue(correct: Int, cases: Int, labels: Int) -> Double {
        guard correct > 0 else { return 1 }
        let distribution = chance(cases: cases, labels: labels).distribution
        guard correct < distribution.count else { return 0 }
        return min(1, distribution[correct...].reduce(0, +))
    }

    /// The distribution of the number of fixed points of a uniform random permutation of `n`.
    static func fixedPoints(_ n: Int) -> [Double] {
        guard n > 0 else { return [1] }
        // Derangements D(0...n), and n! and binomials as doubles: exact for the small n a judge sees.
        var derangements = [1.0, 0.0]
        while derangements.count <= n {
            let m = Double(derangements.count)
            derangements.append((m - 1) * (derangements[derangements.count - 1] + derangements[derangements.count - 2]))
        }
        let factorial = (1...n).reduce(1.0) { $0 * Double($1) }
        return (0...n).map { k in binomial(n, k) * derangements[n - k] / factorial }
    }

    private static func binomial(_ n: Int, _ k: Int) -> Double {
        guard k > 0, k < n else { return 1 }
        return (1...k).reduce(1.0) { $0 * Double(n - k + $1) / Double($1) }
    }

    // MARK: - Measurement

    /// Measures steering in `profileRun` per model, with `noiseRun` (a run of the same cases with no profile) as the
    /// second no-profile sample. No model call.
    ///
    /// Each run is read on its own path (`RunInfo.path`): for each case, model and profile (`none` for no profile),
    /// its latest outcome, and only when its layout is hard valid; outcomes on other paths, such as `critiqued` or
    /// `direct-repaired`, are ignored. `noiseRun` is read the same way, its no-profile outcomes alone, matched by case
    /// and model. Every reading is measured again from the stored layout in its case's room from `fixtures`, so both
    /// runs are measured by this build. A case missing a profile's valid layout is left out of that profile's figures
    /// and listed with the reason. Throws when a run cannot be read or `playbook` lacks one of the run's profiles.
    public static func measure(
        profileRun: EvalRunStore, noiseRun: EvalRunStore?, playbook: Playbook, fixtures: FixtureCatalog
    ) throws -> SteeringReport {
        let info = try profileRun.runInfo()
        let labels = info.profileSet
        var profiles: [String: DesignProfile] = [:]
        for id in labels where id != RunInfo.noProfile {
            guard let profile = playbook.profile(id: id) else {
                throw Failure(description: "The run was made under profile '\(id)', which the playbook does not hold.")
            }
            profiles[id] = profile
        }
        var rooms: [String: PreparedRoom] = [:]
        let reader = LayoutReader(fixtures: fixtures)
        let samples = try reader.read(profileRun, info: info, labels: labels, rooms: &rooms)
        var noise: [String: Sample] = [:]
        var noiseInfo: RunInfo?
        if let noiseRun {
            let loaded = try noiseRun.runInfo()
            noiseInfo = loaded
            noise = try reader.read(noiseRun, info: loaded, labels: [RunInfo.noProfile], rooms: &rooms)
        }
        let constants = RuleConstants.standard

        var models = info.models
        for outcome in profileRun.outcomes() where !models.contains(outcome.model) { models.append(outcome.model) }
        let cases = info.cases.map(\.id)

        let modelReports = models.map { model -> ModelSteering in
            func sample(_ caseID: String, _ label: String) -> Sample {
                samples[LayoutReader.key(caseID, model, label)] ?? .missing("no outcome")
            }
            func noiseSample(_ caseID: String) -> Sample? {
                noiseRun == nil
                    ? nil : noise[LayoutReader.key(caseID, model, RunInfo.noProfile)] ?? .missing("no outcome")
            }

            // Fit to its own profile, against the same cases' no-profile layouts.
            let fit = labels.filter { $0 != RunInfo.noProfile }.compactMap { id -> ProfileFitRow? in
                guard let profile = profiles[id] else { return nil }
                var row = ProfileFitRow(profileID: id, title: profile.title)
                var shares: [Double] = []
                var baselineShares: [Double] = []
                var misses: [Double] = []
                var baselineMisses: [Double] = []
                for caseID in cases {
                    let own = sample(caseID, id)
                    let plain = sample(caseID, RunInfo.noProfile)
                    guard case .valid(let ownReadings) = own, case .valid(let plainReadings) = plain else {
                        if case .missing(let reason) = own { row.missing.append(MissingLayout(caseID, id, reason)) }
                        if case .missing(let reason) = plain {
                            row.missing.append(MissingLayout(caseID, RunInfo.noProfile, reason))
                        }
                        continue
                    }
                    let ownFit = ProfileFit.fit(ownReadings, profile: profile, constants: constants)
                    let plainFit = ProfileFit.fit(plainReadings, profile: profile, constants: constants)
                    row.cases.append(caseID)
                    misses.append(ownFit.miss)
                    baselineMisses.append(plainFit.miss)
                    if let share = ownFit.share, let baseline = plainFit.share {
                        shares.append(share)
                        baselineShares.append(baseline)
                    }
                }
                row.share = mean(shares)
                row.baselineShare = mean(baselineShares)
                row.miss = mean(misses)
                row.baselineMiss = mean(baselineMisses)
                return row
            }

            // How far apart one case's layouts are, against two no-profile samples of it.
            let caseRows = cases.map { caseID -> CaseDivergence in
                var row = CaseDivergence(caseID: caseID)
                var present: [(String, TendencyReadings)] = []
                for label in labels {
                    switch sample(caseID, label) {
                    case .valid(let readings): present.append((label, readings))
                    case .missing(let reason): row.missing.append(MissingLayout(caseID, label, reason))
                    }
                }
                row.labels = present.map(\.0)
                var distances: [Double] = []
                for i in present.indices {
                    for j in present.indices where j > i {
                        if let d = ProfileFit.distance(present[i].1, present[j].1, constants: constants) {
                            distances.append(d)
                        }
                    }
                }
                row.pairs = distances.count
                row.meanDistance = mean(distances)
                if let noiseSample = noiseSample(caseID) {
                    switch (sample(caseID, RunInfo.noProfile), noiseSample) {
                    case (.valid(let a), .valid(let b)):
                        row.noise = ProfileFit.distance(a, b, constants: constants)
                    case (_, .missing(let reason)):
                        row.missing.append(MissingLayout(caseID, "noise", reason))
                    default:
                        break
                    }
                }
                return row
            }

            // Each profile's distance from none, against the noise over the same cases.
            let divergence = labels.filter { $0 != RunInfo.noProfile }.map { id -> ProfileDivergence in
                var row = ProfileDivergence(profileID: id, title: profiles[id]?.title ?? id)
                var fromNone: [Double] = []
                var noiseDistances: [Double] = []
                for caseID in cases {
                    let own = sample(caseID, id)
                    let plain = sample(caseID, RunInfo.noProfile)
                    guard case .valid(let a) = own, case .valid(let b) = plain else {
                        if case .missing(let reason) = own { row.missing.append(MissingLayout(caseID, id, reason)) }
                        if case .missing(let reason) = plain {
                            row.missing.append(MissingLayout(caseID, RunInfo.noProfile, reason))
                        }
                        continue
                    }
                    guard let distance = ProfileFit.distance(a, b, constants: constants) else { continue }
                    row.cases.append(caseID)
                    fromNone.append(distance)
                    if case .valid(let c)? = noiseSample(caseID),
                        let noiseDistance = ProfileFit.distance(b, c, constants: constants)
                    {
                        row.noiseCases.append(caseID)
                        noiseDistances.append(noiseDistance)
                    }
                }
                row.fromNone = mean(fromNone)
                row.noise = mean(noiseDistances)
                return row
            }
            return ModelSteering(model: model, fit: fit, cases: caseRows, divergence: divergence)
        }
        return SteeringReport(
            profileRun: profileRun.root.lastPathComponent, profilePath: info.path,
            noiseRun: noiseRun?.root.lastPathComponent, noisePath: noiseInfo?.path, labels: labels,
            models: modelReports)
    }

    /// `error` in words for a person, with no file path in it: a file error by its localized description, which names
    /// only the file, anything else as it describes itself.
    public static func describe(_ error: any Error) -> String {
        let bridged = error as NSError
        return bridged.domain == NSCocoaErrorDomain || bridged.domain == NSPOSIXErrorDomain
            ? bridged.localizedDescription : String(describing: error)
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// One case, model and label's layout: its readings, or why there is none to read.
    enum Sample {
        case valid(TendencyReadings)
        case missing(String)
    }

    /// Reads a run's latest hard-valid layouts on its own path and measures their readings.
    struct LayoutReader {
        let fixtures: FixtureCatalog

        static func key(_ caseID: String, _ model: String, _ label: String) -> String {
            "\(caseID)|\(model)|\(label)"
        }

        /// The sample of each case, model and label among `labels` in `store`, on `info.path`.
        func read(
            _ store: EvalRunStore, info: RunInfo, labels: [String], rooms: inout [String: PreparedRoom]
        ) throws -> [String: Sample] {
            let roomOf = Dictionary(info.cases.map { ($0.id, $0.room) }, uniquingKeysWith: { first, _ in first })
            var samples: [String: Sample] = [:]
            for outcome in store.outcomes() where outcome.path == info.path {
                let label = outcome.profileID ?? RunInfo.noProfile
                guard labels.contains(label), let roomID = roomOf[outcome.caseID] else { continue }
                let key = Self.key(outcome.caseID, outcome.model, label)
                guard outcome.generated else {
                    samples[key] = .missing("no layout (\(outcome.record.failure?.kind.rawValue ?? "none"))")
                    continue
                }
                guard outcome.hardValid else {
                    samples[key] = .missing("invalid layout")
                    continue
                }
                let room: PreparedRoom
                if let known = rooms[roomID] {
                    room = known
                } else {
                    room = try PreparedRoom(fixtures.room(roomID))
                    rooms[roomID] = room
                }
                do {
                    let data = try Data(contentsOf: store.layoutURL(for: outcome))
                    let layout = try ContractCoding.decoder.decode(Layout.self, from: data).validated(in: room.room)
                    samples[key] = .valid(TendencyReadings.measure(layout, in: room))
                } catch {
                    samples[key] = .missing("layout unreadable: \(Steering.describe(error))")
                }
            }
            return samples
        }
    }
}

/// A layout a figure needed and did not have: its case, its label (a profile, `none`, or `noise` for the noise run's
/// no-profile layout) and why.
public struct MissingLayout: Sendable, Equatable {
    public var caseID: String
    public var label: String
    public var reason: String

    public init(_ caseID: String, _ label: String, _ reason: String) {
        self.caseID = caseID
        self.label = label
        self.reason = reason
    }
}

/// One profile's fit to itself against the baseline: the fit to it of the same cases' no-profile layouts.
public struct ProfileFitRow: Sendable, Equatable {
    public var profileID: String
    public var title: String
    /// The cases with a valid layout under the profile and under none, which every figure rests on.
    public var cases: [String] = []
    /// The mean share of the profile's targets its layouts meet, over the cases where both shares exist.
    public var share: Double?
    /// The mean share the no-profile layouts meet of the same targets, over the same cases.
    public var baselineShare: Double?
    /// The mean miss (`ProfileFit.miss`) of the profile's layouts.
    public var miss: Double?
    /// The mean miss of the no-profile layouts against the profile.
    public var baselineMiss: Double?
    /// The layouts the row lacked, by case.
    public var missing: [MissingLayout] = []

    public init(profileID: String, title: String) {
        self.profileID = profileID
        self.title = title
    }

    /// The steering: the profile's mean share less the baseline's.
    public var shareGain: Double? {
        guard let share, let baselineShare else { return nil }
        return share - baselineShare
    }

    /// How much the profile lowers the miss: the baseline's mean miss less the profile's.
    public var missDrop: Double? {
        guard let miss, let baselineMiss else { return nil }
        return baselineMiss - miss
    }
}

/// How far apart one case's layouts are.
public struct CaseDivergence: Sendable, Equatable {
    public var caseID: String
    /// The labels with a valid layout.
    public var labels: [String] = []
    /// How many pairs of them gave a distance.
    public var pairs = 0
    /// The mean `ProfileFit.distance` over those pairs; `nil` with none.
    public var meanDistance: Double?
    /// The distance between this run's no-profile layout and the noise run's; `nil` without both.
    public var noise: Double?
    public var missing: [MissingLayout] = []

    public init(caseID: String) {
        self.caseID = caseID
    }
}

/// How far one profile's layouts lie from the no-profile ones, against the noise.
public struct ProfileDivergence: Sendable, Equatable {
    public var profileID: String
    public var title: String
    /// The cases with a valid layout under the profile and under none.
    public var cases: [String] = []
    /// The mean distance between the profile's layout and the no-profile layout of each case.
    public var fromNone: Double?
    /// The cases among `cases` with a noise distance too.
    public var noiseCases: [String] = []
    /// The mean noise distance over `noiseCases`.
    public var noise: Double?
    public var missing: [MissingLayout] = []

    public init(profileID: String, title: String) {
        self.profileID = profileID
        self.title = title
    }
}

/// One model's steering measurements.
public struct ModelSteering: Sendable, Equatable {
    public var model: String
    public var fit: [ProfileFitRow]
    public var cases: [CaseDivergence]
    public var divergence: [ProfileDivergence]
}

/// What `Steering.measure` found.
public struct SteeringReport: Sendable, Equatable {
    /// The profile run's directory name and path.
    public var profileRun: String
    public var profilePath: String
    /// The noise run's directory name and path, when one was given.
    public var noiseRun: String?
    public var noisePath: String?
    /// The run's profiles, `none` for no profile, in order.
    public var labels: [String]
    public var models: [ModelSteering]
}

// MARK: - Markdown

extension Steering {
    /// The three measurements as Markdown tables: per model, each profile's fit to itself against the baseline, each
    /// profile's distance from none against the noise, each case's mean distance between its layouts, and the layouts
    /// left out; then each judge's result against chance, where its correct labels came from, and the cases it
    /// skipped or could not judge.
    ///
    /// The document may go into git, so it names runs by their directory names only, and every path a reason or a
    /// failure message carries is made relative: one under `dataDirectory` loses that prefix, and one under the home
    /// directory starts with `~`.
    public static func markdown(
        _ report: SteeringReport, judges: [JudgeResult] = [], dataDirectory: URL? = nil
    ) -> String {
        var lines = ["# Steering: \(report.profileRun)", ""]
        var source =
            "Profile run `\(report.profileRun)` on the \(report.profilePath) path, labels "
            + report.labels.map { "`\($0)`" }.joined(separator: ", ") + "; "
        if let noise = report.noiseRun {
            source += "noise run `\(noise)` on the \(report.noisePath ?? "direct") path."
        } else {
            source += "no noise run, so no noise figures."
        }
        lines += [
            source, "",
            "Every figure is over the cases it names, each case's latest hard-valid layout per profile; a case "
                + "missing one is left out of that profile's figures and listed. Readings are measured by this build. "
                + "A share is the share of the profile's targets met; a miss is the mean distance outside them over "
                + "each reading's scale; a distance is `ProfileFit.distance`.",
        ]
        for model in report.models {
            lines += ["", "## \(model.model)", "", "### Fit to its own profile", ""]
            lines.append("| Profile | Cases | Share | Baseline share | Steering | Miss | Baseline miss | Miss drop |")
            lines.append("|---|---:|---:|---:|---:|---:|---:|---:|")
            for row in model.fit {
                lines.append(
                    "| \(row.title) (`\(row.profileID)`) | \(row.cases.count) | \(number(row.share)) | "
                        + "\(number(row.baselineShare)) | \(signed(row.shareGain)) | \(number(row.miss)) | "
                        + "\(number(row.baselineMiss)) | \(signed(row.missDrop)) |")
            }
            lines += ["", "### How far the layouts differ", ""]
            lines.append("| Profile | Cases | Distance from none | Noise cases | Noise | Distance over noise |")
            lines.append("|---|---:|---:|---:|---:|---:|")
            for row in model.divergence {
                let ratio: Double? =
                    if let fromNone = row.fromNone, let noise = row.noise, noise > 1e-12 { fromNone / noise } else {
                        nil
                    }
                lines.append(
                    "| \(row.title) (`\(row.profileID)`) | \(row.cases.count) | \(number(row.fromNone)) | "
                        + "\(row.noiseCases.count) | \(number(row.noise)) | \(number(ratio)) |")
            }
            lines += ["", "| Case | Layouts | Pairs | Mean distance | Noise |", "|---|---:|---:|---:|---:|"]
            for row in model.cases {
                lines.append(
                    "| \(row.caseID) | \(row.labels.count) | \(row.pairs) | \(number(row.meanDistance)) | "
                        + "\(number(row.noise)) |")
            }
            var missing: [MissingLayout] = []
            for item in model.fit.flatMap(\.missing) + model.divergence.flatMap(\.missing)
                + model.cases.flatMap(\.missing) where !missing.contains(item)
            {
                missing.append(item)
            }
            if !missing.isEmpty {
                lines += ["", "### Layouts left out", ""]
                lines += missing.map { "- \($0.caseID), `\($0.label)`: \($0.reason)" }
            }
        }
        if !judges.isEmpty {
            lines += ["", "## Blind judge", ""]
            lines.append("| Judge | Seed | Status | Cases | Correct | Share | Expected by chance | p | Labels |")
            lines.append("|---|---:|---|---:|---:|---:|---:|---:|---|")
            for judge in judges {
                let total = judge.judged * judge.labels.count
                let share = total == 0 ? nil : Double(judge.correct) / Double(total)
                lines.append(
                    "| \(judge.judge) | \(judge.seed) | \(judge.status?.rawValue ?? "in progress") | \(judge.judged) | "
                        + "\(judge.correct) of \(total) | \(number(share)) | \(number(judge.expectedCorrect)) | "
                        + "\(String(format: "%.4f", judge.pValue)) | \(labelsCell(judge)) |")
            }
            lines.append("")
            lines.append(
                "Chance is a uniform random permutation per case of the labels that result judged: one correct label "
                    + "per case expected, and p the exact upper tail of the number of fixed points summed over the "
                    + "cases, for that many labels. A subset of a run's profiles (`eval judge --profiles`) is its own "
                    + "result, against its own chance.")
            for judge in judges {
                let subset =
                    judge.runLabels == nil ? "" : " on " + judge.labels.map { "`\($0)`" }.joined(separator: ", ")
                lines += [
                    "", "### \(judge.judge), seed \(judge.seed)\(subset): where the correct labels came from", "",
                ]
                lines += ["| Label | Correct | Cases |", "|---|---:|---:|"]
                for entry in judge.correctByLabel {
                    lines.append("| `\(entry.label)` | \(entry.correct) | \(entry.of) |")
                }
                let notCounted = judge.cases.filter { !$0.counts }
                if !notCounted.isEmpty {
                    lines.append("")
                    for result in notCounted {
                        let why =
                            result.skipped ?? result.record?.failure.map { "\($0.kind.rawValue): \($0.message)" }
                            ?? "not judged"
                        lines.append("- \(result.caseID) by \(result.model): \(why)")
                    }
                }
                let answers = judge.cases.filter { $0.counts && $0.answer == nil }
                if !answers.isEmpty {
                    lines.append("")
                    for result in answers {
                        lines.append(
                            "- \(result.caseID) by \(result.model) counts zero correct: "
                                + "\(result.record?.failure?.message ?? "no answer")")
                    }
                }
            }
        }
        return relativePaths(lines.joined(separator: "\n") + "\n", dataDirectory: dataDirectory)
    }

    /// A judge result's labels for its row: every label of the run when it judged the whole run, else the subset
    /// and how many of the run's labels it is.
    private static func labelsCell(_ judge: JudgeResult) -> String {
        let labels = judge.labels.map { "`\($0)`" }.joined(separator: ", ")
        guard let run = judge.runLabels else { return "all: \(labels)" }
        return "\(labels) (\(judge.labels.count) of \(run.count))"
    }

    /// `text` with every path under `dataDirectory` made relative to it and every other path under the home directory
    /// started with `~`, each directory read as written and with its symbolic links resolved.
    static func relativePaths(_ text: String, dataDirectory: URL?) -> String {
        func spellings(_ url: URL) -> [String] {
            let paths = [url.standardizedFileURL.path, url.resolvingSymlinksInPath().path]
            return Array(Set(paths.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 })).filter { $0.count > 1 }
                .sorted { $0.count > $1.count }
        }
        var result = text
        if let dataDirectory {
            for path in spellings(dataDirectory) { result = result.replacingOccurrences(of: path + "/", with: "") }
        }
        for path in spellings(FileManager.default.homeDirectoryForCurrentUser) {
            result = result.replacingOccurrences(of: path, with: "~")
        }
        return result
    }

    private static func number(_ value: Double?) -> String {
        value.map { String(format: "%.2f", $0) } ?? "–"
    }

    private static func signed(_ value: Double?) -> String {
        value.map { String(format: "%+.2f", $0) } ?? "–"
    }
}
