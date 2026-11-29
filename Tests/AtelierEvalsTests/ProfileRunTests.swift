import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierEvals

/// The repository's shipped playbook.
func shippedPlaybook() throws -> Playbook {
    try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
}

/// The shipped eval cases with these IDs, from `Evals/cases/`.
func suiteCases(_ ids: [String]) throws -> [EvalCase] {
    let all = try EvalSuite.load(from: repositoryRoot.appending(path: "Evals/cases"), fixtures: fixtures)
    return ids.compactMap { id in all.first { $0.id == id } }
}

/// An `EvalRunner` over a temporary store, with a scripted model (made through `ModelDescriptor.make`) that answers
/// every request with the living-room proposal, and a ledger in the temporary directory.
struct ProfileRunHarness {
    /// Which profiles the run designs under.
    enum Profiles {
        /// None: a run without the profile flags.
        case none
        /// The four shipped profiles, then none.
        case all
        /// These, `nil` for none.
        case ids([String?])
    }

    let directory: URL
    let store: EvalRunStore
    let ledger: BudgetLedger
    let model: ScriptedLanguageModel
    let runner: EvalRunner

    /// The runner for `cases` under `profiles` by `models`, with the shipped playbook when `playbook`; a new run unless `store`
    /// names one to resume, in `directory` (a new temporary directory when `nil`).
    init(
        cases ids: [String], profiles: Profiles, playbook: Bool, models: [String] = ["scripted:one"],
        directory: URL? = nil, store: EvalRunStore? = nil
    ) throws {
        let directory = try directory ?? temporaryDirectory()
        self.directory = directory
        self.store = try store ?? EvalRunStore.newRun(in: directory, name: "profiles")
        ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        self.model = model
        let loaded = playbook ? try shippedPlaybook() : nil
        let profileIDs: [String?] =
            switch profiles {
            case .none: [nil]
            case .all: (loaded?.profiles.map(\.id) ?? []) + [nil]
            case .ids(let ids): ids
            }
        runner = EvalRunner(
            cases: try suiteCases(ids), models: models.map { descriptor($0, model: model) }, fixtures: fixtures,
            store: self.store, ledger: ledger, attachPlanImage: false, planSVG: FakePlanSVG(), playbook: loaded,
            profileIDs: profileIDs)
    }
}

struct ProfileRunTests {
    private let movieNights = "living-rect--family-movie-nights"

    /// The top-level keys of a JSON object's text.
    private func keys(_ data: Data) throws -> Set<String> {
        Set(try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
    }

    @Test func profilesAllMakesFiveOutcomesPerCaseAndModel() async throws {
        let harness = try ProfileRunHarness(cases: [movieNights], profiles: .all, playbook: true)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let status = try await harness.runner.run(progress: { _ in })
        #expect(status == .completed)
        let outcomes = harness.store.outcomes()
        #expect(outcomes.count == 5)
        #expect(
            Set(outcomes.map { $0.profileID ?? "none" })
                == ["classical-symmetry", "mid-century-modern", "japandi", "eclectic-bohemian", "none"])
        #expect(outcomes.allSatisfy { $0.fit?.profileID == $0.profileID })
        #expect(Set(outcomes.map(\.key)).count == 5)
        #expect(Set(outcomes.map(\.fileStem)).count == 5)
        #expect(outcomes.allSatisfy { FileManager.default.fileExists(atPath: harness.store.layoutURL(for: $0).path) })
        let info = try harness.store.runInfo()
        #expect(info.playbook == true)
        #expect(
            info.profiles
                == ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern", "none"])
        // One prompt per case and profile, each under its own key; the case alone keys the one with no profile.
        let digests = try #require(info.prompts.last?.caseDigests)
        #expect(digests.count == 5)
        #expect(digests[movieNights] != nil && digests["\(movieNights)--japandi"] != nil)
        #expect(Set(digests.values).count == 5)
        #expect(try await harness.ledger.subscriptionCallsUsed == 5)
    }

    @Test func aRunWithoutTheNewFlagsIsUnchanged() async throws {
        let harness = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: false)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        let runKeys = try keys(Data(contentsOf: harness.store.runInfoURL))
        #expect(runKeys.isDisjoint(with: ["playbook", "profiles"]))
        #expect(
            runKeys == [
                "schemaVersion", "name", "startedAt", "models", "cases", "attachPlanImage", "status", "prompts",
                "path",
            ])
        let line = try #require(Data(contentsOf: harness.store.resultsURL).split(separator: 0x0A).first)
        #expect(try keys(Data(line)).isDisjoint(with: ["profileID", "fit", "critique"]))
        let outcome = try #require(harness.store.outcomes().first)
        #expect(outcome.key == "\(movieNights)|scripted:one|direct")
        #expect(outcome.fileStem == "\(movieNights)--scripted_one")
        #expect(outcome.report?.profileID == nil && outcome.report?.deferrals == nil)
        // The prompt is the one a run made before profiles recorded.
        let room = try fixtures.room("living-rect")
        let evalCase = try #require(try suiteCases([movieNights]).first)
        let record = try #require(try harness.store.runInfo().prompts.last)
        #expect(
            record.caseDigests == [
                movieNights: PromptRecord.digest(
                    DirectLayoutPrompt.caseText(room: room, brief: evalCase.brief))
            ])
        #expect(record.templateDigest == PromptRecord.digest(DirectLayoutPrompt.templateText))

        // A run.json and an outcome written before this task read as a run with the playbook off and no profiles.
        var info = try harness.store.runInfo()
        info.playbook = nil
        info.profiles = nil
        #expect(info == (try harness.store.runInfo()))
        let older = try ContractCoding.decoder.decode(CaseOutcome.self, from: Data(line))
        #expect(older.profileID == nil && older.fit == nil && older.critique == nil)
        #expect(older == outcome)
    }

    @Test func aPlaybookRunWithNoProfileRecordsTheReadings() async throws {
        let harness = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: true)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        let outcome = try #require(harness.store.outcomes().first)
        #expect(outcome.profileID == nil)
        #expect(outcome.key == "\(movieNights)|scripted:one|direct")
        let layout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: harness.store.layoutURL(for: outcome)))
        let fit = try #require(outcome.fit)
        #expect(fit == ProfileFit.measure(layout, in: try PreparedRoom(fixtures.room("living-rect")), profile: nil))
        #expect(fit.profileID == nil && fit.targeted == 0)
        let info = try harness.store.runInfo()
        #expect(info.playbook == true && info.profiles == nil)
    }

    @Test func eachOutcomeIsScoredUnderItsProfile() async throws {
        let harness = try ProfileRunHarness(
            cases: [movieNights], profiles: .ids(["mid-century-modern", "eclectic-bohemian", nil]), playbook: true)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        let playbook = try shippedPlaybook()
        let room = try PreparedRoom(fixtures.room("living-rect"))
        let evalCase = try #require(try suiteCases([movieNights]).first)
        for outcome in harness.store.outcomes() {
            let profile = outcome.profileID.flatMap { playbook.profile(id: $0) }
            #expect((profile == nil) == (outcome.profileID == nil))
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: harness.store.layoutURL(for: outcome)))
            #expect(layout.provenance.profileID == outcome.profileID)
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            #expect(outcome.report == report.withoutOverlays, "\(outcome.profileID ?? "none")")
            #expect(outcome.softScore == report.softScore)
            #expect(outcome.meetsThreshold == (report.softScore >= evalCase.minimumSoftScore))
            #expect(outcome.fit == ProfileFit.measure(layout, in: room, profile: profile))
        }
        // The prompts differ by profile: each names its own direction.
        let prompts = harness.model.requests.map(\.prompt)
        #expect(prompts.count == 3)
        #expect(prompts.filter { $0.contains("Design profile: Mid-century modern") }.count == 1)
        #expect(prompts.filter { $0.contains("Design profile: Eclectic and Bohemian") }.count == 1)
        #expect(prompts.filter { !$0.contains("Design profile:") }.count == 1)
    }

    @Test func resumeRefusesAChangedPlaybookOrProfileSet() async throws {
        let first = try ProfileRunHarness(cases: [movieNights], profiles: .ids(["japandi"]), playbook: true)
        defer { try? FileManager.default.removeItem(at: first.directory) }
        #expect(try await first.runner.run(progress: { _ in }) == .completed)

        let off = try ProfileRunHarness(
            cases: [movieNights], profiles: .none, playbook: false, directory: first.directory, store: first.store)
        await #expect(throws: EvalRunError.settingDiffers(setting: "playbook", recorded: "on", requested: "off")) {
            _ = try await off.runner.run(progress: { _ in })
        }
        let all = try ProfileRunHarness(
            cases: [movieNights], profiles: .ids(["japandi", nil]), playbook: true, directory: first.directory,
            store: first.store)
        await #expect(
            throws: EvalRunError.settingDiffers(setting: "profiles", recorded: "japandi", requested: "japandi, none")
        ) {
            _ = try await all.runner.run(progress: { _ in })
        }
        // The same settings resume, with nothing left to run.
        let same = try ProfileRunHarness(
            cases: [movieNights], profiles: .ids(["japandi"]), playbook: true, directory: first.directory,
            store: first.store)
        #expect(try await same.runner.run(progress: { _ in }) == .completed)
        #expect(same.model.requests.isEmpty)
        #expect(first.store.outcomes().count == 1)

        // A run recorded before the flags reads as playbook off and no profiles, and resumes as one.
        let plain = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: false)
        defer { try? FileManager.default.removeItem(at: plain.directory) }
        #expect(try await plain.runner.run(progress: { _ in }) == .completed)
        let on = try ProfileRunHarness(
            cases: [movieNights], profiles: .none, playbook: true, directory: plain.directory, store: plain.store)
        await #expect(throws: EvalRunError.settingDiffers(setting: "playbook", recorded: "off", requested: "on")) {
            _ = try await on.runner.run(progress: { _ in })
        }
    }

    @Test func poolingOneProfileKeepsOnlyItsOutcomes() async throws {
        let profiled = try ProfileRunHarness(cases: [movieNights], profiles: .ids(["japandi", nil]), playbook: true)
        defer { try? FileManager.default.removeItem(at: profiled.directory) }
        let plain = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: true)
        defer { try? FileManager.default.removeItem(at: plain.directory) }
        let off = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: false)
        defer { try? FileManager.default.removeItem(at: off.directory) }
        for harness in [profiled, plain, off] {
            #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        }
        // A profile run's no-profile outcomes pool with a run that had no profile.
        let none = try RunPooling.pool([profiled.store, plain.store], profile: RunInfo.noProfile)
        #expect(none.runs.count == 2)
        #expect(none.outcomes.count == 2)
        #expect(none.outcomes.allSatisfy { $0.profileID == nil })
        let summaries = EvalMetrics.summarize(none.outcomes)
        #expect(summaries.count == 1)
        #expect(summaries.first?.cases == 2)
        // The written summary says it is filtered, and what each run ran.
        let filtered = EvalSummaryDocument.markdown(
            runs: none.runs, summaries: summaries, profile: RunInfo.noProfile)
        #expect(
            filtered.contains("Filtered by profile: only the outcomes made with no profile are counted."),
            "\(filtered)")
        #expect(filtered.contains("\(none.runs[0].name): japandi, none"), "\(filtered)")
        #expect(!EvalSummaryDocument.markdown(runs: none.runs, summaries: summaries).contains("Filtered by profile"))
        // One profile's outcomes alone, from the run that ran it.
        let japandi = try RunPooling.pool([profiled.store], profile: "japandi")
        #expect(japandi.outcomes.map(\.profileID) == ["japandi"])
        // A run that did not run the profile is refused, by name.
        let plainName = plain.store.root.lastPathComponent
        #expect(throws: RunPoolingError.profileNotRun(run: plainName, profile: "japandi")) {
            try RunPooling.pool([profiled.store, plain.store], profile: "japandi")
        }
        // The other checks still hold: playbook on and off do not pool.
        #expect(throws: RunPoolingError.self) {
            try RunPooling.pool([plain.store, off.store], profile: RunInfo.noProfile)
        }
    }

    @Test func aProfileThePlaybookDoesNotHoldIsRefusedBeforeAnyCall() async throws {
        let harness = try ProfileRunHarness(cases: [movieNights], profiles: .ids(["no-such-style"]), playbook: true)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        await #expect(throws: EvalRunError.self) { _ = try await harness.runner.run(progress: { _ in }) }
        #expect(harness.model.requests.isEmpty)
        #expect(harness.store.outcomes().isEmpty)
    }

    @Test func poolingRefusesDifferentProfileSets() async throws {
        let profiled = try ProfileRunHarness(cases: [movieNights], profiles: .ids(["japandi", nil]), playbook: true)
        defer { try? FileManager.default.removeItem(at: profiled.directory) }
        let plain = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: true)
        defer { try? FileManager.default.removeItem(at: plain.directory) }
        let off = try ProfileRunHarness(cases: [movieNights], profiles: .none, playbook: false)
        defer { try? FileManager.default.removeItem(at: off.directory) }
        let again = try ProfileRunHarness(cases: [movieNights], profiles: .ids(["japandi", nil]), playbook: true)
        defer { try? FileManager.default.removeItem(at: again.directory) }
        for harness in [profiled, plain, off, again] {
            #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        }
        #expect(throws: RunPoolingError.self) { try RunPooling.pool([profiled.store, plain.store]) }
        #expect(throws: RunPoolingError.self) { try RunPooling.pool([plain.store, off.store]) }
        let pooled = try RunPooling.pool([profiled.store, again.store])
        #expect(pooled.outcomes.count == 4)
        // Metrics keep one row per model, path and profile.
        let summaries = EvalMetrics.summarize(pooled.outcomes)
        #expect(summaries.map(\.profileID) == [nil, "japandi"])
        #expect(summaries.allSatisfy { $0.cases == 2 })
        #expect(summaries[0].meanFitShare == nil)
        #expect(summaries[1].meanFitShare != nil)
    }

    @Test func repairKeepsAnAllowedRugTurn() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()
        let room = try fixtures.room("living-rect")
        var layout = try fixtures.layout(room: "living-rect", variant: "good")
        let rug = try #require(layout.items.firstIndex { $0.kind == .rug })
        layout.items[rug].yawDegrees = 5
        layout = try layout.validated(in: room)
        let evalCase = try #require(try suiteCases([movieNights]).first)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let source = try EvalRunStore.newRun(in: directory, name: "source", date: date)
        try source.writeRunInfo(
            RunInfo(
                name: "source", startedAt: date, models: ["scripted:one"], cases: [evalCase], attachPlanImage: false,
                status: .completed, playbook: true, profiles: ["eclectic-bohemian", "none"]))
        for profileID in ["eclectic-bohemian", nil] as [String?] {
            let profile = profileID.flatMap { playbook.profile(id: $0) }
            var outcome = CaseOutcome(
                evalCase: evalCase,
                generated: GeneratedLayout(
                    layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile),
                    record: GenerationRecord(model: "scripted:one", path: "direct", startedAt: date, latencySeconds: 1)
                ))
            outcome.profileID = profileID
            outcome.fit = ProfileFit.measure(layout, in: try PreparedRoom(room), profile: profile)
            try source.write(layout: layout, svg: nil, for: outcome)
            try source.append(outcome)
        }
        let destination = try EvalRunStore.newRun(in: directory, name: "repaired", date: date)
        let result = try RepairedRun.make(
            from: source, into: destination, fixtures: fixtures, planSVG: nil, playbook: playbook)
        let repaired = result.outcomes.filter { $0.path == RepairedRun.path }
        #expect(repaired.count == 2)
        let info = try destination.runInfo()
        #expect(info.playbook == true && info.profiles == ["eclectic-bohemian", "none"])
        for outcome in repaired {
            let stored = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: destination.layoutURL(for: outcome)))
            let yaw = try #require(stored.items.first { $0.kind == .rug }).yawDegrees
            let profile = outcome.profileID.flatMap { playbook.profile(id: $0) }
            if outcome.profileID == "eclectic-bohemian" {
                #expect(yaw == 5, "a rug the profile turned stays turned")
            } else {
                #expect(yaw == 0, "with no profile the rug is snapped onto the room's directions")
            }
            #expect(outcome.report?.profileID == outcome.profileID)
            #expect(
                outcome.report
                    == RuleCatalog.standard.evaluate(room: room, layout: stored, profile: profile).withoutOverlays)
            #expect(outcome.fit?.profileID == outcome.profileID)
        }
        // Each profile's rescored and repaired outcomes have keys of their own.
        #expect(Set(result.outcomes.map(\.key)).count == 4)
    }
}
