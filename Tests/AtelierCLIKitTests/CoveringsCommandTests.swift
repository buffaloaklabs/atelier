import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

struct CoveringsCommandTests {
    private func environment(data: URL, model: ScriptedLanguageModel) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path,
                "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
                "ATELIER_PLAYBOOK_DIR":
                    fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook").path,
            ],
            knownModels: ["scripted:one"],
            resolveModel: { name in
                ModelDescriptor(name: name, billing: .subscription, concurrency: 2) { model }
            })
    }

    private func jsonWithCoverings(_ baseJSON: String, coveringsJSON: String) -> String {
        let trimmed = baseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(trimmed.hasSuffix("}"))
        return String(trimmed.dropLast()) + ",\n \"coverings\": \(coveringsJSON)}"
    }

    @Test func designFlagDefaultsOffAndProposesCoveringsWhenGiven() async throws {
        #expect(
            try DesignCommand.parse([
                "living-rect", "--brief", "Movies.", "--model", "m",
            ]).coverings == false)
        #expect(
            try DesignCommand.parse([
                "living-rect", "--brief", "Movies.", "--model", "m", "--coverings",
            ]).coverings == true)

        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }

        // Without --coverings, the prompt omits the coverings section.
        let plainModel = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        let plainOut = data.appendingPathComponent("plain.json")
        try await CommandEnvironment.$current.withValue(environment(data: data, model: plainModel)) {
            try await DesignCommand.parse([
                "living-rect", "--brief", "Movies.", "--model", "scripted:one",
                "--output", plainOut.path, "--no-image",
            ]).run(console: CapturedConsole().console)
        }
        #expect(plainModel.requests.first?.prompt.contains("## Window coverings") == false)
        let plainLayout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: plainOut))
        #expect(plainLayout.proposedCoverings == nil)

        // With --coverings on the direct path, proposedCoverings are written onto the layout.
        let directAnswer = jsonWithCoverings(
            ScriptedProposals.livingRect,
            coveringsJSON: #"[{"openingID": "window-1", "type": "honeycomb", "mount": "inside"}]"#)
        let directModel = ScriptedLanguageModel { _ in .text(directAnswer) }
        let directOut = data.appendingPathComponent("direct-coverings.json")
        try await CommandEnvironment.$current.withValue(environment(data: data, model: directModel)) {
            try await DesignCommand.parse([
                "living-rect", "--brief", "Movies.", "--model", "scripted:one",
                "--coverings", "--output", directOut.path, "--no-image",
            ]).run(console: CapturedConsole().console)
        }
        #expect(directModel.requests.first?.prompt.contains("## Window coverings") == true)
        let directLayout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: directOut))
        #expect(directLayout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(directLayout.proposedCoverings?.first?.covering.source == .designer)

        // With --coverings on the intent path, proposedCoverings reach the solved layout too.
        let intentAnswer = jsonWithCoverings(
            ScriptedProposals.officeSmallIntent,
            coveringsJSON: #"[{"openingID": "window-1", "type": "roller", "mount": "outside"}]"#)
        let intentModel = ScriptedLanguageModel { _ in .text(intentAnswer) }
        let intentOut = data.appendingPathComponent("intent-coverings.json")
        try await CommandEnvironment.$current.withValue(environment(data: data, model: intentModel)) {
            try await DesignCommand.parse([
                "office-small", "--brief", "A quiet office.", "--model", "scripted:one",
                "--path", "intent", "--budget", "150", "--coverings",
                "--output", intentOut.path, "--no-image",
            ]).run(console: CapturedConsole().console)
        }
        #expect(intentModel.requests.first?.prompt.contains("## Window coverings") == true)
        let intentLayout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: intentOut))
        #expect(intentLayout.proposedCoverings?.map(\.openingID) == ["window-1"])
        #expect(intentLayout.proposedCoverings?.first?.covering.type == .roller)
        #expect(intentLayout.proposedCoverings?.first?.covering.source == .designer)
    }

    @Test func evalRunCoveringsFlagIsRecordedKeptOnResumeAndRefusedWhenChanged() async throws {
        let plain = RunInfo(name: "plain", startedAt: Date(), models: ["m"], cases: [], attachPlanImage: false)
        var withCoverings = plain
        withCoverings.includeCoverings = true
        let noFlag = try EvalCommand.Run.parse(["--models", "m"])
        #expect(noFlag.coverings == false)
        #expect(noFlag.coveringsSetting(resuming: nil) == false)
        #expect(noFlag.coveringsSetting(resuming: plain) == false)
        #expect(noFlag.coveringsSetting(resuming: withCoverings) == true)
        let withFlag = try EvalCommand.Run.parse(["--models", "m", "--coverings"])
        #expect(withFlag.coverings == true)
        #expect(withFlag.coveringsSetting(resuming: nil) == true)
        #expect(withFlag.coveringsSetting(resuming: withCoverings) == true)
        #expect(withFlag.coveringsSetting(resuming: plain) == true)

        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }

        // Start a run with --coverings.
        let answer = jsonWithCoverings(
            ScriptedProposals.livingRect,
            coveringsJSON: #"[{"openingID": "window-1", "type": "honeycomb", "mount": "inside"}]"#)
        let model = ScriptedLanguageModel { _ in .text(answer) }
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--family-movie-nights", "--models", "scripted:one",
                "--name", "with-coverings", "--coverings", "--no-image",
            ]).execute(console: captured.console)
        }
        #expect(status == .completed, "\(captured.errorText)")
        #expect(captured.outputText.contains("coverings on"), "\(captured.outputText)")
        let evalsDir = data.appendingPathComponent("evals")
        let coveringRunName = try #require(
            try FileManager.default.contentsOfDirectory(atPath: evalsDir.path)
                .first { $0.hasSuffix("-with-coverings") })
        let coveringStore = EvalRunStore(root: evalsDir.appendingPathComponent(coveringRunName))
        #expect(try coveringStore.runInfo().includeCoverings == true)
        #expect(try coveringStore.runInfo().usesCoverings == true)
        let outcome = try #require(coveringStore.outcomes().first)
        let storedLayout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: coveringStore.layoutURL(for: outcome)))
        #expect(storedLayout.proposedCoverings?.map(\.openingID) == ["window-1"])

        // Resuming without --coverings keeps the run's setting.
        let resumeModel = ScriptedLanguageModel { _ in .text(answer) }
        let resumed = CapturedConsole()
        let resumeStatus = try await CommandEnvironment.$current.withValue(
            environment(data: data, model: resumeModel)
        ) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--family-movie-nights", "--models", "scripted:one",
                "--resume", coveringStore.root.path, "--no-image",
            ]).execute(console: resumed.console)
        }
        #expect(resumeStatus == .completed, "\(resumed.errorText)")
        #expect(resumed.outputText.contains("coverings on"), "\(resumed.outputText)")
        #expect(resumeModel.requests.isEmpty)

        // Start a run without --coverings, then try to resume with --coverings -> refused before any call.
        let plainModel = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        _ = try await CommandEnvironment.$current.withValue(environment(data: data, model: plainModel)) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--family-movie-nights", "--models", "scripted:one",
                "--name", "plain", "--no-image",
            ]).execute(console: CapturedConsole().console)
        }
        let plainRunName = try #require(
            try FileManager.default.contentsOfDirectory(atPath: evalsDir.path)
                .first { $0.hasSuffix("-plain") })
        let plainStore = EvalRunStore(root: evalsDir.appendingPathComponent(plainRunName))
        #expect(try plainStore.runInfo().includeCoverings == nil)

        let changedModel = ScriptedLanguageModel { _ in .text(answer) }
        let changedConsole = CapturedConsole()
        await #expect(throws: ExitCode(2)) {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: changedModel)) {
                _ = try await EvalCommand.Run.parse([
                    "--cases", "living-rect--family-movie-nights", "--models", "scripted:one",
                    "--resume", plainStore.root.path, "--coverings", "--no-image",
                ]).execute(console: changedConsole.console)
            }
        }
        #expect(changedConsole.errorText.contains("coverings"), "\(changedConsole.errorText)")
        #expect(changedModel.requests.isEmpty)
    }
}
