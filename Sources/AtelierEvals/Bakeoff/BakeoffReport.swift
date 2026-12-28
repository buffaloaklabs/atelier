import AtelierCore
import AtelierDesigner
import Foundation

/// One arm's results against the owner's labels and ABO's (decision 787).
public struct ArmResult: Sendable, Equatable {
    /// The arm's name in the report, such as "Arm 1: pcc, photo and text".
    public var title: String
    /// The run it was read from; nil for arms that make no call (ABO's labels, feature prints).
    public var run: String?
    /// The prompt version its run judged under (decision 855); nil for arms that make no call.
    public var promptVersion: Int?
    public var judged: Int
    public var bestFit: Rate?
    public var kappa: Double?
    /// Per profile ID, the precision of typical.
    public var precision: [String: Rate]
    public var aboAgreement: Rate?
    public var kind: Rate?
    public var taste: Rate?
    public var droppedMaterials: Int

    public init(
        title: String, run: String? = nil, promptVersion: Int? = nil, judged: Int = 0, bestFit: Rate? = nil,
        kappa: Double? = nil,
        precision: [String: Rate] = [:], aboAgreement: Rate? = nil, kind: Rate? = nil, taste: Rate? = nil,
        droppedMaterials: Int = 0
    ) {
        self.title = title
        self.run = run
        self.promptVersion = promptVersion
        self.judged = judged
        self.bestFit = bestFit
        self.kappa = kappa
        self.precision = precision
        self.aboAgreement = aboAgreement
        self.kind = kind
        self.taste = taste
        self.droppedMaterials = droppedMaterials
    }

    /// The precision of typical pooled over `profiles`.
    public func pooledPrecision(over profiles: [String]) -> Rate {
        Rate.pooled(profiles.compactMap { precision[$0] })
    }
}

/// Everything the report states, computed from the bake-off's folder.
public struct BakeoffResults: Sendable, Equatable {
    /// The style profiles' IDs, every loaded profile but the personal one, which the go tests read (decision 830).
    public var styleProfiles: [String]
    /// Every profile judged against, the style profiles by title then the personal one.
    public var profiles: [String]
    public var labeled: Int
    /// How many of `labeled` are the top-up's products (decision 856).
    public var topUpLabeled: Int
    /// Arms 1 to 6 by number; an arm not yet run is missing. Arm 6, Claude's, answers none of the plan's questions,
    /// which were about Apple's models (decision 1885).
    public var arms: [Int: ArmResult]
    /// ABO's own agreement with the owner.
    public var aboOwner: Rate
    /// Arm 1's verdicts that changed a day later.
    public var consistency: Rate?
    public var attributes: Rate?
    /// Per run, its throughput, by run name.
    public var throughput: [String: Throughput]
    /// The sustained run's name.
    public var sustainedRun: String?
    /// Per profile ID, how many labeled products the owner gave it as their graded pick (decision 830).
    public var labeledPerProfile: [String: Int]
    /// Per profile ID, how many labeled products the owner said also fit it (decision 830); no metric reads it.
    public var alsoFitsCounts: [String: Int]

    public init(
        styleProfiles: [String], profiles: [String], labeled: Int, topUpLabeled: Int = 0, arms: [Int: ArmResult],
        aboOwner: Rate,
        consistency: Rate? = nil, attributes: Rate? = nil, throughput: [String: Throughput] = [:],
        sustainedRun: String? = nil, labeledPerProfile: [String: Int] = [:], alsoFitsCounts: [String: Int] = [:]
    ) {
        self.labeledPerProfile = labeledPerProfile
        self.alsoFitsCounts = alsoFitsCounts
        self.styleProfiles = styleProfiles
        self.profiles = profiles
        self.labeled = labeled
        self.topUpLabeled = topUpLabeled
        self.arms = arms
        self.aboOwner = aboOwner
        self.consistency = consistency
        self.attributes = attributes
        self.throughput = throughput
        self.sustainedRun = sustainedRun
    }
}

/// One test of the suggestions design's "What would change the plan", computed.
public struct GoTest: Sendable, Equatable {
    public var name: String
    public var met: Bool?
    public var numbers: String
}

/// The bake-off's Markdown report (decision 787): counts, rates with their intervals, kinds and profile IDs only, never
/// a product's name or ID, for `docs/evals/`.
public enum BakeoffReport {
    /// Precision of typical that proceeds with approach A, on at least `profileShareNeeded` of the style profiles with at
    /// least `minimumLabeledPerProfile` labeled products (decision 830, restating decision 787's three of four).
    public static let precisionBar = 0.7
    public static let profileShareNeeded = 0.75
    public static let minimumLabeledPerProfile = 10

    /// The style profiles the bar is held over: those the owner gave at least `minimumLabeledPerProfile` products.
    public static func gradedProfiles(_ results: BakeoffResults) -> [String] {
        results.styleProfiles.filter { (results.labeledPerProfile[$0] ?? 0) >= minimumLabeledPerProfile }
    }

    /// How many of `count` graded profiles must reach the bar: three quarters, rounded up.
    public static func profilesNeeded(of count: Int) -> Int {
        Int((Double(count) * profileShareNeeded).rounded(.up))
    }
    /// Products a feed holds, and the nights of eight hours they must be judged in.
    public static let feedSize = 10_000
    public static let nights = 7.0
    public static let hoursPerNight = 8.0
    /// How close arm 3 must come to arm 1 to drop photos.
    public static let dropPhotosMargin = 0.05
    /// The precision below which every arm stops the plan.
    public static let stopBar = 0.5
    /// The share of "would consider" in the top third that admits feature prints.
    public static let tasteBar = 0.5

    /// The tests, in the design's order.
    public static func goTests(_ results: BakeoffResults) -> [GoTest] {
        let styles = results.styleProfiles
        let graded = gradedProfiles(results)
        let needed = profilesNeeded(of: graded.count)
        let arm1 = results.arms[1]
        let meeting = graded.filter { (arm1?.precision[$0]?.value ?? 0) >= precisionBar }
        // With no profile labeled often enough there is nothing to hold the bar over.
        let quality: Bool? = graded.isEmpty ? nil : arm1.map { _ in meeting.count >= needed }
        let projected = results.sustainedRun.flatMap { results.throughput[$0]?.projectedHours(for: feedSize) }
        let budget = nights * hoursPerNight
        let speed: Bool? = projected.map { $0 <= budget }
        let hours = projected.map { String(format: "%.1f", $0) } ?? "no sustained run"
        var tests: [GoTest] = []
        tests.append(
            GoTest(
                name: "Proceed with A",
                met: quality.flatMap { quality in speed.map { quality && $0 } },
                numbers: "arm 1's precision of typical is at least \(format(precisionBar)) on \(meeting.count) of "
                    + "\(graded.count) profiles with at least \(minimumLabeledPerProfile) labeled products, "
                    + "\(needed) needed (\(meeting.joined(separator: ", "))); \(feedSize) products "
                    + "take \(hours) hours against \(format(budget, places: 0))"))
        let pooled1 = arm1?.pooledPrecision(over: styles).value
        let pooled3 = results.arms[3]?.pooledPrecision(over: styles).value
        tests.append(
            GoTest(
                name: "Drop photos",
                met: pooled1.flatMap { one in pooled3.map { $0 >= one - dropPhotosMargin } },
                numbers: "pooled precision of typical: arm 3 \(format(pooled3)), arm 1 \(format(pooled1)); within "
                    + "\(format(dropPhotosMargin))"))
        tests.append(
            GoTest(
                name: "Switch to B",
                met: quality.flatMap { quality in speed.map { quality && !$0 } },
                numbers: "quality \(quality.map { $0 ? "passes" : "fails" } ?? "unknown"), throughput "
                    + "\(speed.map { $0 ? "passes" : "fails" } ?? "unknown")"))
        let models = [1, 2, 3].compactMap { results.arms[$0]?.bestFit?.value }
        let abo = results.aboOwner.value
        tests.append(
            GoTest(
                name: "Lean on the feed's labels",
                met: abo.flatMap { abo in models.isEmpty ? nil : models.allSatisfy { abo > $0 } },
                numbers: "ABO's agreement with the owner \(format(abo)); the model arms' best-fit agreement "
                    + "\(models.map { format($0) }.joined(separator: ", "))"))
        // An arm that judged but called nothing typical has no precision, and does not reach the bar either.
        let pooled = [1, 2, 3].compactMap { results.arms[$0] }.map { $0.pooledPrecision(over: styles).value }
        tests.append(
            GoTest(
                name: "Stop and ask the owner",
                met: pooled.isEmpty ? nil : pooled.allSatisfy { ($0 ?? 0) < stopBar },
                numbers: "pooled precision of typical by arm: "
                    + "\(pooled.map { $0 == nil ? "none called typical" : format($0) }.joined(separator: ", ")); "
                    + "the bar \(format(stopBar))"))
        let taste = results.arms[5]?.taste?.value
        tests.append(
            GoTest(
                name: "Add C as a taste term",
                met: taste.map { $0 >= tasteBar },
                numbers: "feature prints put \(format(taste)) of \"would consider\" in the top third; the bar "
                    + format(tasteBar)))
        return tests
    }

    /// The report.
    public static func markdown(_ results: BakeoffResults, date: Date = Date()) -> String {
        var lines: [String] = []
        lines.append("# Suggestions bake-off")
        lines.append("")
        lines.append(
            "Written \(date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())). \(results.labeled) products labeled by the "
                + "owner. Counts, rates and 95% Wilson intervals only (decision 787).")
        if results.topUpLabeled > 0 {
            lines.append("")
            lines.append(
                "\(results.topUpLabeled) of the labeled products are the top-up's, drawn by style words for the styles "
                    + "the labeling set barely covered (decision 856). Every rate grades them with the sample's, and "
                    + "each model arm's run reads with its top-up run, named after a +.")
        }
        lines.append("")
        lines.append("## Arms")
        lines.append("")
        lines.append("| Arm | Judged | Best-fit agreement | Kappa | Agreement with ABO | Kind | Taste, top third |")
        lines.append("|---|---|---|---|---|---|---|")
        for number in results.arms.keys.sorted() {
            guard let arm = results.arms[number] else { continue }
            let source =
                arm.run.map { run in
                    " (run \(run)\(arm.promptVersion.map { ", prompt version \($0)" } ?? ""))"
                } ?? ""
            lines.append(
                "| \(arm.title)\(source) | \(arm.judged) | \(rate(arm.bestFit)) | \(format(arm.kappa)) | "
                    + "\(rate(arm.aboAgreement)) | \(rate(arm.kind)) | \(rate(arm.taste)) |")
        }
        lines.append("")
        lines.append("ABO's own agreement with the owner: \(rate(results.aboOwner)).")
        lines.append("Arm 1's verdicts that changed a day later: \(rate(results.consistency)).")
        lines.append("Attributes the owner marked right: \(rate(results.attributes)).")
        lines.append("")
        lines.append("## Precision of typical, per profile")
        lines.append("")
        let armNumbers = results.arms.keys.sorted().filter { !(results.arms[$0]?.precision.isEmpty ?? true) }
        lines.append("| Profile | " + armNumbers.map { "Arm \($0)" }.joined(separator: " | ") + " |")
        lines.append("|---|" + armNumbers.map { _ in "---|" }.joined())
        for profile in results.profiles {
            let cells = armNumbers.map { number -> String in
                guard let precision = results.arms[number]?.precision[profile] else { return "—" }
                return precision.trials == 0 ? "none called typical" : rate(precision)
            }
            lines.append("| \(profile) | " + cells.joined(separator: " | ") + " |")
        }
        lines.append("")
        lines.append("## Throughput")
        lines.append("")
        lines.append(
            "| Run | Calls | Judged | Median latency | 95th percentile | Sustained per hour | Errors per 100 calls | "
                + "First throttle | Throttle lasted | Recovered | Hours for 10,000 |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|---|")
        for name in results.throughput.keys.sorted() {
            guard let run = results.throughput[name] else { continue }
            let errors = run.errorsPerHundred.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.rawValue) \(format($0.value, places: 1))" }.joined(separator: ", ")
            lines.append(
                "| \(name)\(name == results.sustainedRun ? " (sustained)" : "") | \(run.calls) | \(run.judged) | "
                    + "\(seconds(run.medianLatency)) | \(seconds(run.p95Latency)) | "
                    + "\(format(run.sustainedPerHour, places: 0)) | \(errors.isEmpty ? "none" : errors) | "
                    + "\(minutes(run.firstThrottleAfter)) | \(minutes(run.throttleLasted)) | "
                    + "\(run.recovered.map { $0 ? "yes" : "no" } ?? "—") | "
                    + "\(format(run.projectedHours(for: feedSize), places: 1)) |")
        }
        lines.append("")
        lines.append("## What would change the plan")
        lines.append("")
        for test in goTests(results) {
            let verdict = test.met.map { $0 ? "met" : "not met" } ?? "not measured"
            lines.append("- **\(test.name): \(verdict).** \(test.numbers).")
        }
        // The also fits, counts only and only once any is given (decision 830).
        if results.alsoFitsCounts.values.contains(where: { $0 > 0 }) {
            lines.append("")
            lines.append("## Also fits")
            lines.append("")
            lines.append("Products the owner said also fit each profile beside their best fit. No metric reads them.")
            lines.append("")
            lines.append("| Profile | Products |")
            lines.append("|---|---|")
            let others = results.alsoFitsCounts.keys.filter { !results.profiles.contains($0) }.sorted()
            for id in results.profiles + others {
                lines.append("| \(id) | \(results.alsoFitsCounts[id] ?? 0) |")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `7 of 10 (0.70, 0.40 to 0.89)`, or `—` without trials.
    static func rate(_ rate: Rate?) -> String {
        guard let rate, let value = rate.value, let interval = rate.interval else { return "—" }
        return "\(rate.successes) of \(rate.trials) (\(format(value)), \(format(interval.lowerBound)) to "
            + "\(format(interval.upperBound)))"
    }

    static func format(_ value: Double?, places: Int = 2) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.\(places)f", value)
    }

    static func seconds(_ value: Double?) -> String { value.map { "\(format($0, places: 1)) s" } ?? "—" }
    static func minutes(_ value: Double?) -> String { value.map { "\(format($0 / 60, places: 0)) min" } ?? "—" }
}

/// The bake-off's feature prints, `prints.json` (decision 785).
public struct BakeoffPrints: Codable, Sendable, Equatable {
    /// The Vision request revision they were made with.
    public var revision: Int
    public var prints: [String: [Float]]

    public init(revision: Int, prints: [String: [Float]]) {
        self.revision = revision
        self.prints = prints
    }
}

extension BakeoffResults {
    /// The results from what `folder` holds: the sample and the top-up, the labels, each arm's sample run (the one with
    /// the most judgments) with its top-up run (decision 856), the repeat, the prints and every run's calls.
    /// Refuses with `BakeoffVocabularyChange` when a run judged the sample under another vocabulary than `profiles`,
    /// unless `allowVocabularyChange` (decision 830). With `promptVersion`, the model arms read only runs judged under
    /// that version of the judge's prompt, and the repeat is always read under arm 1's version (decision 855).
    public static func compute(
        folder: BakeoffFolder, profiles: [DesignProfile], allowVocabularyChange: Bool = false,
        promptVersion: Int? = nil
    ) throws -> BakeoffResults {
        if !allowVocabularyChange {
            let differences = try BakeoffProfiles.differences(in: folder, profiles: profiles)
            if !differences.isEmpty { throw BakeoffVocabularyChange(differences: differences) }
        }
        let drawnSample = try BakeoffSample.load(folder)
        // The top-up's products are graded with the sample's: their labels are in the same file (decision 856).
        let topUp = try BakeoffTopUp.loadIfDrawn(folder)
        let sample = BakeoffSample(
            seed: drawnSample.seed, kinds: drawnSample.kinds,
            products: drawnSample.products + (topUp?.sampleProducts ?? []))
        let topUpIDs = Set(topUp?.products.map(\.listing.itemID) ?? [])
        let labels = try BakeoffLabels.load(folder)
        // Each profile once: a personal profile that reuses a shipped profile's ID is that profile.
        var seen: Set<String> = []
        let order = profiles.map(\.id).filter { seen.insert($0).inserted }
        // Every style profile the playbook loaded, not the personal one (decision 830).
        var styleSeen: Set<String> = []
        let styles = profiles.filter { $0.kind != .personal && styleSeen.insert($0.id).inserted }.map(\.id)
        let loaded = Set(order)
        let personal = profiles.first { $0.kind == .personal }?.id
        let runNames = (try? FileManager.default.contentsOfDirectory(atPath: folder.runs.path))?.sorted() ?? []
        var runs: [(name: String, info: BakeoffRunInfo, log: BakeoffCallLog)] = []
        for name in runNames {
            let log = BakeoffCallLog(folder: folder.run(named: name))
            if let info = try log.info() { runs.append((name, info, log)) }
        }
        func judgments(_ log: BakeoffCallLog) throws -> [String: StyleJudgment] {
            var result: [String: StyleJudgment] = [:]
            for line in try log.judgments() where result[line.itemID] == nil { result[line.itemID] = line.judgment }
            return result
        }
        /// The arm's run with the most judgments of each set, per prompt version.
        func largestRuns(_ arm: BakeoffArm, sets: [BakeoffSet]) throws -> [Int: (String, [String: StyleJudgment])] {
            var best: [Int: (String, [String: StyleJudgment])] = [:]
            for run in runs where run.info.arm == arm && sets.contains(run.info.set) {
                let version = run.info.judgedPromptVersion
                if let promptVersion, version != promptVersion { continue }
                let found = try judgments(run.log)
                if found.count > (best[version]?.1.count ?? 0) { best[version] = (run.name, found) }
            }
            return best
        }
        /// The arm's run with the most judgments over the sample (a labeling run judges the labeling page's 120 of
        /// it; decision 832), joined by its top-up run of the same prompt version with the most judgments (decision
        /// 856). The sample's run is chosen first, as before the top-up, so a top-up never changes which it is.
        func sampleRun(_ arm: BakeoffArm) throws -> (
            name: String, version: Int, judgments: [String: StyleJudgment]
        )? {
            var best: (String, Int, [String: StyleJudgment])?
            for run in runs where run.info.arm == arm && [.sample, .labeling].contains(run.info.set) {
                if let promptVersion, run.info.judgedPromptVersion != promptVersion { continue }
                let found = try judgments(run.log)
                if found.count > (best?.2.count ?? 0) { best = (run.name, run.info.judgedPromptVersion, found) }
            }
            guard let best else { return nil }
            var (name, found) = (best.0, best.2)
            let version = best.1
            if let topUpRun = try largestRuns(arm, sets: [.topup])[version] {
                name += " + \(topUpRun.0)"
                found.merge(topUpRun.1.filter { topUpIDs.contains($0.key) }) { first, _ in first }
            }
            return (name, version, found)
        }
        var arms: [Int: ArmResult] = [:]
        let titles: [(Int, BakeoffArm, String)] = [
            (1, .photoAndText, "Arm 1: pcc, photo and text"), (2, .textOnly, "Arm 2: pcc, text only"),
            (3, .onDevice, "Arm 3: on-device, text only"), (6, .claude, "Arm 6: Claude, photo and text"),
        ]
        var arm1Judgments: [String: StyleJudgment] = [:]
        var arm1Version: Int?
        for (number, arm, title) in titles {
            guard let (name, version, found) = try sampleRun(arm) else { continue }
            if number == 1 {
                arm1Judgments = found
                arm1Version = version
            }
            let sets = found.mapValues { BakeoffMetrics.bestFit($0, profileOrder: order) }
            let typical = found.mapValues(BakeoffMetrics.typical)
            let pairs = labels.values.filter(\.hasStyleLabel).compactMap { label -> (String?, String?)? in
                found[label.itemID].map { (BakeoffMetrics.choice($0, profileOrder: order), label.gradedPick) }
            }
            arms[number] = ArmResult(
                title: title, run: name, promptVersion: version, judged: found.count,
                bestFit: BakeoffMetrics.bestFitAgreement(sets: sets, labels: labels),
                kappa: BakeoffMetrics.kappa(pairs),
                precision: Dictionary(
                    order.map {
                        ($0, BakeoffMetrics.precisionOfTypical(profile: $0, typical: typical, labels: labels))
                    }, uniquingKeysWith: { first, _ in first }),
                aboAgreement: BakeoffMetrics.aboAgreement(sets: sets, sample: sample, profileIDs: loaded),
                kind: BakeoffMetrics.kindAccuracy(judgments: found, sample: sample),
                taste: number == 1
                    ? BakeoffMetrics.tasteTopThird(
                        scores: found.mapValues { BakeoffMetrics.tasteScore($0, personalProfile: personal) },
                        labels: labels)
                    : nil,
                droppedMaterials: found.values.map(\.droppedMaterials).reduce(0, +))
        }
        // Arm 4: ABO's labels through the style table, as a judge calling its profile typical.
        var aboSets: [String: Set<String>] = [:]
        for product in sample.products {
            if let profile = BakeoffMetrics.aboProfile(product.listing, among: loaded) {
                aboSets[product.listing.itemID] = [profile]
            }
        }
        arms[4] = ArmResult(
            title: "Arm 4: ABO's labels", judged: aboSets.count,
            bestFit: BakeoffMetrics.bestFitAgreement(sets: aboSets, labels: labels),
            precision: Dictionary(
                order.map {
                    ($0, BakeoffMetrics.precisionOfTypical(profile: $0, typical: aboSets, labels: labels))
                }, uniquingKeysWith: { first, _ in first }))
        if FileManager.default.fileExists(atPath: folder.prints.path) {
            let prints = try ContractCoding.decoder.decode(BakeoffPrints.self, from: Data(contentsOf: folder.prints))
            arms[5] = ArmResult(
                title: "Arm 5: feature prints", judged: prints.prints.count,
                taste: BakeoffMetrics.tasteTopThird(
                    scores: BakeoffMetrics.printScores(prints: prints.prints, labels: labels), labels: labels))
        }
        var consistency: Rate?
        if let repeatRun = runs.first(where: {
            $0.info.arm == .photoAndText && $0.info.set == .repeat && $0.info.judgedPromptVersion == arm1Version
        }) {
            consistency = BakeoffMetrics.consistency(first: arm1Judgments, second: try judgments(repeatRun.log))
        }
        var throughput: [String: Throughput] = [:]
        for run in runs { throughput[run.name] = BakeoffMetrics.throughput(try run.log.calls()) }
        let sustained = runs.filter { $0.info.arm == .photoAndText && $0.info.set == .throughput }
            .max { (throughput[$0.name]?.calls ?? 0) < (throughput[$1.name]?.calls ?? 0) }?.name
        let attributes = BakeoffMetrics.attributesRight(labels: labels)
        return BakeoffResults(
            styleProfiles: styles, profiles: order, labeled: labels.values.filter(\.hasStyleLabel).count,
            topUpLabeled: labels.values.filter { $0.hasStyleLabel && topUpIDs.contains($0.itemID) }.count,
            arms: arms, aboOwner: BakeoffMetrics.aboOwnerAgreement(sample: sample, labels: labels, profileIDs: loaded),
            consistency: consistency, attributes: attributes.trials > 0 ? attributes : nil, throughput: throughput,
            sustainedRun: sustained,
            labeledPerProfile: labels.values.filter(\.hasStyleLabel).compactMap(\.gradedPick)
                .reduce(into: [:]) { counts, id in counts[id, default: 0] += 1 },
            alsoFitsCounts: labels.values.filter(\.hasStyleLabel).flatMap(\.alsoFits)
                .reduce(into: [:]) { counts, id in counts[id, default: 0] += 1 })
    }
}
