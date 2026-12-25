import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierEvals

/// `CritiquedRun` over runs the profile harness makes, with a scripted critic. No real model is called.
struct CritiquedRunTests {
    private let movieNights = "living-rect--family-movie-nights"

    /// A critic that keeps every candidate and chooses `choice`.
    private func critic(choosing choice: String = "japandi") -> ScriptedLanguageModel {
        ScriptedLanguageModel { request in
            request.prompt.contains("How to choose")
                ? .text(#"{"candidateID": "\#(choice)", "rationale": "It suits the brief best."}"#)
                : .text(#"{"keep": true, "rationale": "It works as it is.", "revisions": []}"#)
        }
    }

    /// A source run of `movieNights` under `profiles`, by `models`.
    private func source(
        profiles: ProfileRunHarness.Profiles, models: [String] = ["scripted:one"]
    ) async throws -> ProfileRunHarness {
        let harness = try ProfileRunHarness(cases: [movieNights], profiles: profiles, playbook: true, models: models)
        #expect(try await harness.runner.run(progress: { _ in }) == .completed)
        return harness
    }

    private func critique(
        _ harness: ProfileRunHarness, critic model: ScriptedLanguageModel, ledger: BudgetLedger? = nil,
        named name: String = "critiqued"
    ) async throws -> (outcomes: [CaseOutcome], store: EvalRunStore, ledger: BudgetLedger) {
        let destination = try EvalRunStore.newRun(in: harness.directory, name: name)
        let ledger = ledger ?? BudgetLedger(url: harness.directory.appending(path: "critic-ledger.json"), cap: nil)
        let outcomes = try await CritiquedRun.make(
            from: harness.store, into: destination, fixtures: fixtures, playbook: try shippedPlaybook(),
            critic: descriptor("critic", model: model), ledger: ledger, cases: nil, rounds: 3, planSVG: FakePlanSVG(),
            planImages: nil)
        return (outcomes, destination, ledger)
    }

    @Test func oneCritiquedOutcomePerCase() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]), models: ["scripted:one", "scripted:two"])
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = critic()
        let (outcomes, store, _) = try await critique(harness, critic: model)
        #expect(outcomes.count == 2)
        #expect(Set(outcomes.map(\.model)) == ["scripted:one", "scripted:two"])
        #expect(store.outcomes() == outcomes)
        // Two reviews and one choice per case and model.
        #expect(model.requests.count == 6)
        for outcome in outcomes {
            #expect(outcome.path == CritiquedRun.path && outcome.record.path == CritiquedRun.path)
            #expect(outcome.record.model == "critic")
            #expect(outcome.profileID == nil)
            #expect(outcome.generated && outcome.hardValid)
            #expect(outcome.rationale == "It suits the brief best.")
            #expect(outcome.critique?.count == 1)
            #expect(outcome.critique?.first?.reviews.map(\.candidateID) == ["japandi", "none"])
            #expect(outcome.report?.profileID == "japandi")
            #expect(outcome.fit?.profileID == "japandi")
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: store.layoutURL(for: outcome)))
            #expect(layout.provenance.profileID == "japandi")
            #expect(layout.provenance.critique?.model == "critic")
        }
        let info = try store.runInfo()
        #expect(info.path == CritiquedRun.path)
        #expect(info.status == .completed)
        #expect(info.derivedFrom == harness.store.root.lastPathComponent)
        // The outcome's critique survives the store.
        let line = try #require(Data(contentsOf: store.resultsURL).split(separator: 0x0A).first)
        #expect(try ContractCoding.decoder.decode(CaseOutcome.self, from: Data(line)) == outcomes[0])
    }

    @Test func everyCriticCallIsInTheLedger() async throws {
        let harness = try await source(profiles: .ids(["japandi", "mid-century-modern", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = critic(choosing: "none")
        let (outcomes, _, ledger) = try await critique(harness, critic: model)
        #expect(outcomes.count == 1)
        let entries = try await ledger.entries
        #expect(entries.count == model.requests.count)
        #expect(entries.count == 4)
        #expect(entries.allSatisfy { $0.model == "critic" && $0.outcome == .succeeded })
        // The outcome sums every call's latency.
        #expect(outcomes[0].record.latencySeconds >= 0)

        // A spent budget stops the run before its choice, with no outcome, and says so in run.json.
        let capped = BudgetLedger(url: harness.directory.appending(path: "capped.json"), cap: 2)
        let stopped = try await critique(harness, critic: critic(), ledger: capped)
        #expect(stopped.outcomes.isEmpty)
        #expect(try stopped.store.runInfo().status == .stoppedAtBudget)
        #expect(try await capped.subscriptionCallsUsed == 2)
    }

    @Test func aCaseWithOneValidCandidateIsNotCritiqued() async throws {
        let harness = try await source(profiles: .none)
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = critic()
        let (outcomes, store, ledger) = try await critique(harness, critic: model)
        #expect(model.requests.isEmpty)
        #expect(try await ledger.entries.isEmpty)
        let outcome = try #require(outcomes.first)
        #expect(!outcome.generated)
        // Its own reason, not a failure: it counts in no rate and is no error of the run.
        #expect(outcome.record.failure == nil)
        #expect(outcome.notCritiqued?.hasPrefix(CritiquedRun.notCritiquedPrefix) == true)
        #expect(outcome.notCritiqued?.contains("1 valid candidate (none)") == true)
        #expect(!outcome.countsForModel && !outcome.setupFailed)
        #expect(try store.runInfo().status == .completed)
        let summary = try #require(EvalMetrics.summarize(outcomes).first)
        #expect(summary.cases == 1 && summary.scored == 0 && summary.setupErrors == 0)
        // The report says why.
        let html = try String(contentsOf: store.reportURL, encoding: .utf8)
        #expect(html.contains(HTMLReport.escape(try #require(outcome.notCritiqued))))
    }

    @Test func theCritiquePromptIsRecorded() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let (_, store, _) = try await critique(harness, critic: critic())
        let record = try #require(try store.runInfo().prompts.last)
        #expect(record.templateDigest == PromptRecord.digest(CritiquePrompt.templateText()))
        let evalCase = try #require(try suiteCases([movieNights]).first)
        let text = CritiquePrompt.caseText(
            room: try fixtures.room("living-rect"), brief: evalCase.brief, playbook: try shippedPlaybook())
        #expect(record.caseDigests == [movieNights: PromptRecord.digest(text)])
        let template = try String(contentsOf: store.promptTemplateURL(for: record), encoding: .utf8)
        #expect(template == CritiquePrompt.templateText())
        let stored = try String(
            contentsOf: store.casePromptURL(caseID: movieNights, digest: PromptRecord.digest(text)), encoding: .utf8)
        #expect(stored == text)
        #expect(text.contains(evalCase.brief.text))
    }

    /// A critiqued run carries what its source's designer was asked for, so it does not pool with one whose source was
    /// asked for less, though their prompts agree (decision 1508).
    @Test func aCritiquedRunCarriesItsSourcesSettings() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let (_, plain, _) = try await critique(harness, critic: critic())
        #expect(try plain.runInfo().includeCoverings == nil && plain.runInfo().includeAppearance == nil)
        var info = try harness.store.runInfo()
        info.includeCoverings = true
        info.includeAppearance = true
        info.includeFinishes = true
        try harness.store.writeRunInfo(info)
        let (_, asked, _) = try await critique(harness, critic: critic(), named: "critiqued-asked")
        let written = try asked.runInfo()
        #expect(written.includeCoverings == true)
        #expect(written.includeAppearance == true && written.includeFinishes == true)
        #expect {
            try RunPooling.pool([plain, asked])
        } throws: { error in
            guard case RunPoolingError.settingsDiffer = error else { return false }
            return true
        }
    }

    /// A critic is told what the room looks like when the source's designer was: each review as its candidate would have
    /// it, the choice as the room is (decision 1801). A source made without `--appearance` gives the prompts it always
    /// did, whatever its layouts propose.
    @Test func theCriticIsToldTheAppearanceItsSourcesDesignerWas() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let japandi = try #require(harness.store.outcomes().first { $0.profileID == "japandi" })
        let url = harness.store.layoutURL(for: japandi)
        let bare = critic()
        let (_, bareStore, _) = try await critique(harness, critic: bare, named: "bare")

        var layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: url))
        layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .tile, color: LabColor(l: 30, a: 0, b: -10), name: "Made-up Slate", source: .lab))
        try ContractCoding.encoder.encode(layout).write(to: url)
        let quiet = critic()
        let (_, quietStore, _) = try await critique(harness, critic: quiet, named: "quiet")
        #expect(quiet.requests.map(\.prompt).sorted() == bare.requests.map(\.prompt).sorted())

        var info = try harness.store.runInfo()
        info.includeAppearance = true
        try harness.store.writeRunInfo(info)
        let told = critic()
        let (_, toldStore, _) = try await critique(harness, critic: told, named: "told")
        let prompts = told.requests.map(\.prompt)
        #expect(prompts.count == 3)
        let withNotes = prompts.filter { $0.contains(AppearancePromptSection.title) }
        #expect(withNotes.count == 1)
        #expect(withNotes.first?.contains("Made-up Slate") == true)
        #expect(withNotes.first?.contains("This review is of candidate japandi alone.") == true)
        // The room itself records nothing, so the other review and the choice are what they were.
        #expect(Set(prompts).subtracting(withNotes).isSubset(of: Set(bare.requests.map(\.prompt))))

        // The record tells the two apart, so they do not pool even where their settings read the same.
        let digests = try [bareStore, quietStore, toldStore].map { try $0.runInfo().prompts.last?.caseDigests }
        #expect(digests[0] == digests[1] && digests[1] != digests[2])
    }

    /// The recorded case text holds the room's notes, and is what it was without them.
    @Test func theRecordedCritiqueTextHoldsTheRoomsNotes() throws {
        let room = try fixtures.room("dining-cabinets")
        let brief = DesignBrief(
            text: "Made-up dinners.", roomType: room.roomType, requiredZones: [], requiredKinds: [], keptItems: [])
        let notes = AppearanceNotes.make(room: room, layout: nil)
        #expect(!notes.isEmpty)
        let plain = CritiquePrompt.caseText(room: room, brief: brief, playbook: nil)
        let told = CritiquePrompt.caseText(room: room, brief: brief, playbook: nil, appearance: notes)
        #expect(!plain.contains(AppearancePromptSection.title) && !plain.contains("review appearance"))
        #expect(told.contains(notes.text) && told.contains("=== review appearance ==="))
    }

    @Test func aUsageLimitStopsTheRunAndRecordsTheRestAsNotRun() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]), models: ["scripted:one", "scripted:two"])
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = ScriptedLanguageModel { _ in .failure(UsageLimit()) }
        let (outcomes, store, ledger) = try await critique(harness, critic: model)
        #expect(try store.runInfo().status == .stoppedAtLimit)
        #expect(model.requests.count == 1)
        #expect(outcomes.map(\.model) == ["scripted:one", "scripted:two"])
        #expect(outcomes.allSatisfy { $0.limitStopped && !$0.generated })
        #expect(outcomes[0].record.failure?.message.contains("usage limit") == true)
        #expect(outcomes[1].record.failure?.beforeModelCall == true)
        #expect(outcomes[1].record.failure?.message.contains("not critiqued") == true)
        // A call that met the usage limit is released, not counted.
        #expect(try await ledger.entries.isEmpty)
    }

    @Test func aTransportFailureOnTheChoiceEndsWithErrors() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = ScriptedLanguageModel { request in
            request.prompt.contains("How to choose")
                ? .failure(ModelFailure())
                : .text(#"{"keep": true, "rationale": "It works as it is.", "revisions": []}"#)
        }
        let (outcomes, store, ledger) = try await critique(harness, critic: model)
        #expect(try store.runInfo().status == .completedWithErrors)
        let outcome = try #require(outcomes.first)
        #expect(outcome.transportFailed && !outcome.generated)
        #expect(outcome.critique?.count == 1)
        #expect(try await ledger.entries.map(\.outcome) == [.succeeded, .succeeded, .failed])
    }

    @Test func aCriticSetupFailureEndsWithErrors() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = ScriptedLanguageModel { _ in .failure(CriticNotLoggedIn()) }
        let (outcomes, store, ledger) = try await critique(harness, critic: model)
        #expect(try store.runInfo().status == .completedWithErrors)
        let outcome = try #require(outcomes.first)
        #expect(outcome.setupFailed && outcome.notCritiqued == nil)
        // Two reviews and the choice, each failed before reaching the model, so none is counted.
        #expect(model.requests.count == 3)
        #expect(try await ledger.entries.isEmpty)
    }

    @Test func aCanceledRunEndsCanceledWithNoOutcome() async throws {
        let harness = try await source(profiles: .ids(["japandi", nil]))
        defer { try? FileManager.default.removeItem(at: harness.directory) }
        let model = critic()
        let destination = try EvalRunStore.newRun(in: harness.directory, name: "critiqued")
        let ledger = BudgetLedger(url: harness.directory.appending(path: "critic-ledger.json"), cap: nil)
        let playbook = try shippedPlaybook()
        let source = harness.store
        let outcomes = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CritiquedRun.make(
                from: source, into: destination, fixtures: fixtures, playbook: playbook,
                critic: descriptor("critic", model: model), ledger: ledger, cases: nil, rounds: 3, planSVG: nil,
                planImages: nil)
        }.value
        #expect(outcomes.isEmpty)
        #expect(model.requests.isEmpty)
        #expect(try destination.runInfo().status == .canceled)
        #expect(try await ledger.entries.isEmpty)
    }
}

/// A critic whose CLI is not logged in: a `setup` failure before any request reaches the model.
struct CriticNotLoggedIn: GenerationFailureClassifying, CustomStringConvertible {
    var failureKind: GenerationRecord.Failure.Kind { .setup }
    var rawAnswer: String? { nil }
    var precedesModelCall: Bool { true }
    var description: String { "Not logged in. Run /login." }
}
