import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// A made-up profile run in a temporary directory: each case, label and layout variant of `living-rect` written as
/// an outcome on the run's path, as `EvalRunner` writes one.
struct SteeringRunBuilder {
    let directory: URL
    let store: EvalRunStore
    let cases: [EvalCase]

    init(directory: URL, store: EvalRunStore, cases: [EvalCase]) {
        self.directory = directory
        self.store = store
        self.cases = cases
    }

    /// A run named `name` of `caseIDs` (all in `living-rect`) under `labels` (`none` for no profile), by `models`.
    init(
        in directory: URL, name: String, cases caseIDs: [String], labels: [String], models: [String] = ["planner"],
        path: String = "direct"
    ) throws {
        self.directory = directory
        store = try EvalRunStore.newRun(in: directory, name: name)
        cases = caseIDs.map { livingRectCase($0) }
        try store.writeRunInfo(
            RunInfo(
                name: name, startedAt: Date(), models: models, cases: cases, attachPlanImage: false,
                status: .completed, path: path, playbook: true, profiles: labels))
    }

    /// Writes the `variant` layout of `living-rect` as `caseID`'s outcome under `label` by `model`, on `path`
    /// (the run's own unless given).
    func add(
        _ caseID: String, _ label: String, variant: String, model: String = "planner", path: String? = nil,
        playbook: Playbook
    ) throws {
        let evalCase = try #require(cases.first { $0.id == caseID })
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: variant)
        let profile = label == RunInfo.noProfile ? nil : playbook.profile(id: label)
        let path = try path ?? store.runInfo().path
        var outcome = CaseOutcome(
            evalCase: evalCase,
            generated: GeneratedLayout(
                layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile),
                record: GenerationRecord(model: model, path: path, startedAt: Date(), latencySeconds: 1)))
        outcome.profileID = label == RunInfo.noProfile ? nil : label
        try store.write(layout: layout, svg: nil, for: outcome)
        try store.append(outcome)
    }

    /// The readings of `living-rect`'s `variant` layout.
    static func readings(_ variant: String) throws -> TendencyReadings {
        let room = try PreparedRoom(fixtures.room("living-rect"))
        return TendencyReadings.measure(try fixtures.layout(room: "living-rect", variant: variant), in: room)
    }
}

struct SteeringTests {
    @Test func chanceIsOneInFivePerCase() {
        let (expected, distribution) = Steering.chance(cases: 1, labels: 5)
        #expect(abs(expected - 1) < 1e-12)
        // Fixed points of a permutation of five: 44, 45, 20, 10, 0, 1 of 120.
        #expect(distribution.map { ($0 * 120).rounded() } == [44, 45, 20, 10, 0, 1])
    }

    @Test func pValueIsExactForSixteenCases() {
        // Computed exactly on 2026-10-03 by convolving the five-label distribution sixteen times.
        #expect(abs(Steering.pValue(correct: 16, cases: 16, labels: 5) - 0.5333) < 0.0005)
        #expect(abs(Steering.pValue(correct: 23, cases: 16, labels: 5) - 0.0582) < 0.0005)
        #expect(abs(Steering.pValue(correct: 24, cases: 16, labels: 5) - 0.0367) < 0.0005)
        #expect(Steering.pValue(correct: 0, cases: 16, labels: 5) == 1)
        // The distribution sums to 1, and the expected count is one per case.
        let (expected, distribution) = Steering.chance(cases: 16, labels: 5)
        #expect(abs(distribution.reduce(0, +) - 1) < 1e-12)
        #expect(abs(expected - 16) < 1e-9)
        #expect(Steering.pValue(correct: 81, cases: 16, labels: 5) == 0)
    }

    @Test func fitToOwnProfileIsComparedWithTheBaseline() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()
        let run = try SteeringRunBuilder(
            in: directory, name: "profiles", cases: ["case-a", "case-b"], labels: ["japandi", "none"])
        try run.add("case-a", "japandi", variant: "no-lamps", playbook: playbook)
        try run.add("case-a", "none", variant: "good", playbook: playbook)
        try run.add("case-b", "japandi", variant: "everything-on-one-side", playbook: playbook)
        try run.add("case-b", "none", variant: "good", playbook: playbook)
        // An outcome on another path, such as a repaired one, is ignored.
        try run.add("case-b", "japandi", variant: "rug-too-small", path: RepairedRun.path, playbook: playbook)

        let report = try Steering.measure(
            profileRun: run.store, noiseRun: nil, playbook: playbook, fixtures: fixtures)
        let model = try #require(report.models.first)
        #expect(report.models.map(\.model) == ["planner"])
        let row = try #require(model.fit.first)
        #expect(model.fit.map(\.profileID) == ["japandi"])
        #expect(row.cases == ["case-a", "case-b"])
        #expect(row.missing.isEmpty)

        let japandi = try #require(playbook.profile(id: "japandi"))
        func fit(_ variant: String) throws -> ProfileFit {
            ProfileFit.fit(try SteeringRunBuilder.readings(variant), profile: japandi, constants: .standard)
        }
        let own = [try fit("no-lamps"), try fit("everything-on-one-side")]
        let plain = try fit("good")
        let share = own.compactMap(\.share).reduce(0, +) / 2
        #expect(abs((row.share ?? -1) - share) < 1e-12)
        #expect(abs((row.baselineShare ?? -1) - (plain.share ?? -2)) < 1e-12)
        #expect(abs((row.shareGain ?? -9) - (share - (plain.share ?? 0))) < 1e-12)
        #expect(abs((row.miss ?? -1) - (own[0].miss + own[1].miss) / 2) < 1e-12)
        #expect(abs((row.baselineMiss ?? -1) - plain.miss) < 1e-12)
        #expect(abs((row.missDrop ?? -9) - (plain.miss - (own[0].miss + own[1].miss) / 2)) < 1e-12)

        let markdown = Steering.markdown(report)
        #expect(markdown.contains("### Fit to its own profile"))
        #expect(markdown.contains("| Japandi (`japandi`) | 2 |"))
    }

    @Test func distanceIsComparedWithTheNoise() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()
        let run = try SteeringRunBuilder(
            in: directory, name: "profiles", cases: ["case-a"], labels: ["japandi", "mid-century-modern", "none"])
        try run.add("case-a", "japandi", variant: "no-lamps", playbook: playbook)
        try run.add("case-a", "mid-century-modern", variant: "everything-on-one-side", playbook: playbook)
        try run.add("case-a", "none", variant: "good", playbook: playbook)
        // The noise run: a run with neither profile flag, its one sample with no profile.
        let noise = try EvalRunStore.newRun(in: directory, name: "noise")
        try noise.writeRunInfo(
            RunInfo(
                name: "noise", startedAt: Date(), models: ["planner"], cases: run.cases, attachPlanImage: false,
                status: .completed))
        let noiseRun = SteeringRunBuilder(directory: directory, store: noise, cases: run.cases)
        try noiseRun.add("case-a", "none", variant: "armchair-askew", playbook: playbook)

        let report = try Steering.measure(
            profileRun: run.store, noiseRun: noise, playbook: playbook, fixtures: fixtures)
        let model = try #require(report.models.first)
        let a = try SteeringRunBuilder.readings("no-lamps")
        let b = try SteeringRunBuilder.readings("everything-on-one-side")
        let none = try SteeringRunBuilder.readings("good")
        let other = try SteeringRunBuilder.readings("armchair-askew")
        func distance(_ x: TendencyReadings, _ y: TendencyReadings) throws -> Double {
            try #require(ProfileFit.distance(x, y, constants: .standard))
        }
        let caseRow = try #require(model.cases.first)
        #expect(caseRow.labels == ["japandi", "mid-century-modern", "none"])
        #expect(caseRow.pairs == 3)
        let pairs = try (distance(a, b) + distance(a, none) + distance(b, none)) / 3
        #expect(abs((caseRow.meanDistance ?? -1) - pairs) < 1e-12)
        let noiseDistance = try distance(none, other)
        #expect(noiseDistance > 0)
        #expect(abs((caseRow.noise ?? -1) - noiseDistance) < 1e-12)

        #expect(model.divergence.map(\.profileID) == ["japandi", "mid-century-modern"])
        let japandi = model.divergence[0]
        #expect(japandi.cases == ["case-a"] && japandi.noiseCases == ["case-a"])
        #expect(abs((japandi.fromNone ?? -1) - (try distance(a, none))) < 1e-12)
        #expect(abs((japandi.noise ?? -1) - noiseDistance) < 1e-12)

        // Without a noise run there is no noise figure.
        let alone = try Steering.measure(profileRun: run.store, noiseRun: nil, playbook: playbook, fixtures: fixtures)
        #expect(alone.models[0].cases[0].noise == nil && alone.models[0].divergence[0].noise == nil)
        #expect(Steering.markdown(report).contains("noise run `\(noise.root.lastPathComponent)`"))
    }

    @Test func aMissingLayoutIsListedNotGuessed() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()
        let run = try SteeringRunBuilder(
            in: directory, name: "profiles", cases: ["case-a", "case-b", "case-c"], labels: ["japandi", "none"])
        try run.add("case-a", "japandi", variant: "no-lamps", playbook: playbook)
        try run.add("case-a", "none", variant: "good", playbook: playbook)
        // case-b's japandi layout fails a hard rule; case-c has no japandi outcome at all.
        try run.add("case-b", "japandi", variant: "sofa-through-wall", playbook: playbook)
        try run.add("case-b", "none", variant: "good", playbook: playbook)
        try run.add("case-c", "none", variant: "good", playbook: playbook)

        let report = try Steering.measure(profileRun: run.store, noiseRun: nil, playbook: playbook, fixtures: fixtures)
        let model = try #require(report.models.first)
        let fit = try #require(model.fit.first)
        #expect(fit.cases == ["case-a"])
        #expect(
            fit.missing == [
                MissingLayout("case-b", "japandi", "invalid layout"), MissingLayout("case-c", "japandi", "no outcome"),
            ])
        // Its figures rest on case-a alone, not a guess for the others.
        let japandi = try #require(playbook.profile(id: "japandi"))
        let alone = ProfileFit.fit(try SteeringRunBuilder.readings("no-lamps"), profile: japandi, constants: .standard)
        #expect(fit.share == alone.share)
        let divergence = try #require(model.divergence.first)
        #expect(divergence.cases == ["case-a"] && divergence.missing.count == 2)
        #expect(model.cases.map(\.labels) == [["japandi", "none"], ["none"], ["none"]])
        #expect(model.cases[1].meanDistance == nil && model.cases[1].pairs == 0)
        let markdown = Steering.markdown(report)
        #expect(markdown.contains("### Layouts left out"))
        #expect(markdown.contains("- case-b, `japandi`: invalid layout"))
        #expect(markdown.contains("- case-c, `japandi`: no outcome"))
    }

    @Test func theMarkdownCarriesNoAbsolutePath() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()
        let run = try SteeringRunBuilder(
            in: directory, name: "profiles", cases: ["case-a"], labels: ["japandi", "none"])
        try run.add("case-a", "japandi", variant: "no-lamps", playbook: playbook)
        try run.add("case-a", "none", variant: "good", playbook: playbook)
        // The japandi layout's file is gone, so its reason is a file error.
        let outcome = try #require(run.store.outcomes().first { $0.profileID == "japandi" })
        try FileManager.default.removeItem(at: run.store.layoutURL(for: outcome))
        let report = try Steering.measure(profileRun: run.store, noiseRun: nil, playbook: playbook, fixtures: fixtures)
        #expect(report.models[0].fit[0].missing.first?.reason.hasPrefix("layout unreadable:") == true)
        // A judge failure that names a file in the run and one in the home directory.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let inRun = run.store.root.appending(path: "steering/prompts/x.txt").path
        let failed = JudgeCaseResult(
            caseID: "case-a", model: "planner", caseIndex: 0, order: ["none", "japandi"],
            record: GenerationRecord(
                model: "judge", path: JudgeCall.path, startedAt: Date(), latencySeconds: 1,
                failure: GenerationRecord.Failure(
                    kind: .transport, message: "could not write \(inRun); see \(home)/Library/Logs/judge.log")))
        let judge = JudgeResult(
            judge: "judge", seed: 1, sourceRun: run.store.root.lastPathComponent, path: "direct",
            labels: ["japandi", "none"], attachPlanImages: false,
            prompt: PromptRecord(templateDigest: "x", caseDigests: [:], commit: nil, recordedAt: Date()),
            status: .completedWithErrors, cases: [failed])

        let markdown = Steering.markdown(report, judges: [judge], dataDirectory: directory)
        for path in [directory.path, directory.resolvingSymlinksInPath().path, home] {
            #expect(!markdown.contains(path), "the Markdown names \(path)")
        }
        #expect(markdown.contains("could not write evals/\(run.store.root.lastPathComponent)/steering/prompts/x.txt"))
        #expect(markdown.contains("see ~/Library/Logs/judge.log"))
        #expect(markdown.contains("couldn’t be opened"), "\(markdown)")
    }
}
