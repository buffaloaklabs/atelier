import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierEvals

struct CoveringsEvalTests {
    private let movieNights = "living-rect--family-movie-nights"
    private let officeCalls = "office-small--video-calls"

    private func shippedPlaybook() throws -> Playbook {
        try Playbook.load(from: repositoryRoot.appending(path: "Playbook"))
    }

    private func suiteCases(_ ids: [String]) throws -> [EvalCase] {
        let all = try EvalSuite.load(from: repositoryRoot.appending(path: "Evals/cases"), fixtures: fixtures)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    private func jsonWithCoverings(_ baseJSON: String, coveringsJSON: String) -> String {
        let trimmed = baseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(trimmed.hasSuffix("}"))
        return String(trimmed.dropLast()) + ",\n \"coverings\": \(coveringsJSON)}"
    }

    @Test func runWithoutCoveringsLeavesRunInfoAndPromptsUnchanged() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EvalRunStore.newRun(in: directory, name: "plain")
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let model = scriptedModel()
        let runner = EvalRunner(
            cases: try suiteCases([movieNights]), models: [descriptor("scripted:one", model: model)],
            fixtures: fixtures, store: store, ledger: ledger, attachPlanImage: false)
        #expect(try await runner.run { _ in } == .completed)

        let info = try store.runInfo()
        #expect(info.includeCoverings == nil)
        #expect(info.usesCoverings == false)
        let raw = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: store.runInfoURL)) as? [String: Any])
        #expect(raw["includeCoverings"] == nil)
        #expect(info.prompts.last?.templateDigest == PromptRecord.digest(DirectLayoutPrompt.templateText))
    }

    @Test func runWithCoveringsRecordsSettingAndCoveringsOnBothPaths() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let playbook = try shippedPlaybook()

        // Direct path
        let directStore = try EvalRunStore.newRun(in: directory, name: "direct-coverings")
        let directLedger = BudgetLedger(url: directory.appending(path: "ledger-d.json"), cap: nil)
        let directAnswer = jsonWithCoverings(
            ScriptedProposals.livingRect,
            coveringsJSON: #"[{"openingID": "window-1", "type": "drapery", "mount": "outside", "length": "floor"}]"#)
        let directModel = ScriptedLanguageModel { _ in .text(directAnswer) }
        let directRunner = EvalRunner(
            cases: try suiteCases([movieNights]), models: [descriptor("scripted:one", model: directModel)],
            fixtures: fixtures, store: directStore, ledger: directLedger, attachPlanImage: false,
            playbook: playbook, coverings: true)
        #expect(try await directRunner.run { _ in } == .completed)

        let directInfo = try directStore.runInfo()
        #expect(directInfo.includeCoverings == true)
        #expect(directInfo.usesCoverings == true)
        #expect(
            directInfo.prompts.last?.templateDigest
                == PromptRecord.digest(DirectLayoutPrompt.templateText(coverings: true)))
        let directOutcome = try #require(directStore.outcomes().first)
        let directLayout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: directStore.layoutURL(for: directOutcome)))
        #expect(directLayout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(directLayout.proposedCoverings?.first?.covering.source == .designer)

        // Intent path
        let intentStore = try EvalRunStore.newRun(in: directory, name: "intent-coverings")
        let intentLedger = BudgetLedger(url: directory.appending(path: "ledger-i.json"), cap: nil)
        let intentAnswer = jsonWithCoverings(
            ScriptedProposals.officeSmallIntent,
            coveringsJSON: #"[{"openingID": "window-1", "type": "honeycomb", "mount": "inside"}]"#)
        let intentModel = ScriptedLanguageModel { _ in .text(intentAnswer) }
        let intentRunner = EvalRunner(
            cases: try suiteCases([officeCalls]), models: [descriptor("scripted:one", model: intentModel)],
            fixtures: fixtures, store: intentStore, ledger: intentLedger, attachPlanImage: false,
            path: .intent, solverOptions: SolverOptions(evaluationBudget: 150), playbook: playbook,
            coverings: true)
        #expect(try await intentRunner.run { _ in } == .completed)

        let intentInfo = try intentStore.runInfo()
        #expect(intentInfo.includeCoverings == true)
        #expect(
            intentInfo.prompts.last?.templateDigest
                == PromptRecord.digest(IntentPrompt.templateText(coverings: true)))
        let intentOutcome = try #require(intentStore.outcomes().first)
        let intentLayout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: intentStore.layoutURL(for: intentOutcome)))
        #expect(intentLayout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(intentLayout.proposedCoverings?.first?.covering.type == .honeycomb)
        #expect(intentLayout.proposedCoverings?.first?.covering.source == .designer)
    }

    @Test func resumeRefusesAChangedCoveringsSetting() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = BudgetLedger(url: directory.appending(path: "ledger.json"), cap: nil)
        let answer = jsonWithCoverings(
            ScriptedProposals.livingRect,
            coveringsJSON: #"[{"openingID": "window-1", "type": "none"}]"#)

        // Started with coverings: true -> resuming with coverings: false is refused.
        let withCoverings = try EvalRunStore.newRun(in: directory, name: "on")
        let modelOn = ScriptedLanguageModel { _ in .text(answer) }
        #expect(
            try await EvalRunner(
                cases: try suiteCases([movieNights]), models: [descriptor("m", model: modelOn)],
                fixtures: fixtures, store: withCoverings, ledger: ledger, attachPlanImage: false,
                coverings: true
            ).run { _ in } == .completed)

        let modelOffRetry = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        await #expect(throws: EvalRunError.settingDiffers(setting: "coverings", recorded: "on", requested: "off")) {
            _ = try await EvalRunner(
                cases: try suiteCases([movieNights]), models: [descriptor("m", model: modelOffRetry)],
                fixtures: fixtures, store: withCoverings, ledger: ledger, attachPlanImage: false,
                coverings: false
            ).run { _ in }
        }
        #expect(modelOffRetry.requests.isEmpty)

        // Started with coverings: false -> resuming with coverings: true is refused.
        let withoutCoverings = try EvalRunStore.newRun(in: directory, name: "off")
        let modelOff = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        #expect(
            try await EvalRunner(
                cases: try suiteCases([movieNights]), models: [descriptor("m", model: modelOff)],
                fixtures: fixtures, store: withoutCoverings, ledger: ledger, attachPlanImage: false,
                coverings: false
            ).run { _ in } == .completed)

        let modelOnRetry = ScriptedLanguageModel { _ in .text(answer) }
        await #expect(throws: EvalRunError.settingDiffers(setting: "coverings", recorded: "off", requested: "on")) {
            _ = try await EvalRunner(
                cases: try suiteCases([movieNights]), models: [descriptor("m", model: modelOnRetry)],
                fixtures: fixtures, store: withoutCoverings, ledger: ledger, attachPlanImage: false,
                coverings: true
            ).run { _ in }
        }
        #expect(modelOnRetry.requests.isEmpty)

        // Pooling refuses mixing coverings and non-coverings runs.
        #expect(throws: RunPoolingError.self) {
            try RunPooling.pool([withCoverings, withoutCoverings])
        }
    }
}
