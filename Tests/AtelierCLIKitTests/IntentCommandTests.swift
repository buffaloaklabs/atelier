import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import AtelierTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

/// `atelier design --path intent` and `atelier eval run --path`, against a scripted model.
struct IntentCommandTests {
    /// An environment whose data directory is `data`, whose fixtures are the repo's, and whose models all answer with
    /// `answer`.
    private func environment(data: URL, answer: String) -> CommandEnvironment {
        environment(data: data, model: ScriptedLanguageModel { _ in .text(answer) })
    }

    /// An environment whose data directory is `data`, whose fixtures and playbook are the repo's, and whose models are
    /// all `model`.
    private func environment(data: URL, model: ScriptedLanguageModel) -> CommandEnvironment {
        CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
                "ATELIER_PLAYBOOK_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
                    .path,
            ],
            knownModels: ["scripted:one"],
            resolveModel: { name in
                ModelDescriptor(name: name, billing: .subscription, concurrency: 2) { model }
            })
    }

    @Test func designIntentPathPrintsRelationsAndLayout() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let layoutURL = data.appendingPathComponent("out/layout.json")
        let captured = CapturedConsole()
        let answer = ScriptedProposals.officeSmallIntent.replacingOccurrences(
            of: #"{"kind": "centeredOn""#, with: #"{"kind": "levitates""#)
        await #expect(throws: Never.self) {
            try await CommandEnvironment.$current.withValue(environment(data: data, answer: answer)) {
                try await DesignCommand.parse([
                    "office-small", "--brief", "A quiet office for video calls.", "--model", "scripted:one",
                    "--path", "intent", "--budget", "150", "--output", layoutURL.path, "--no-image",
                ]).run(console: captured.console)
            }
        }
        let text = captured.outputText
        // In a debug build the intent path warns once that its solver times are not comparable, and names the release
        // command for `design`; a release build prints nothing.
        let warnings = captured.errorText.components(separatedBy: "this is a debug build").count - 1
        #if DEBUG
            #expect(warnings == 1, "\(captured.errorText)")
            #expect(captured.errorText.contains("`swift run --configuration release atelier design …`"))
            #expect(!captured.errorText.contains("just eval-release"))
        #else
            #expect(warnings == 0, "\(captured.errorText)")
        #endif
        #expect(text.contains("Intent: 1 zones, 5 items, 3 relations."), "\(text)")
        #expect(text.contains("Relation 0: againstWall, item \"desk-1\""), "\(text)")
        #expect(text.contains("Relation 1: seatedAt, desk \"desk-1\", item \"desk-chair-1\""), "\(text)")
        #expect(text.contains("Conversion: /relations/3/kind: is 'levitates'"), "\(text)")
        #expect(text.contains("Dropped relations: 3"), "\(text)")
        #expect(text.contains("#  soft  preferences  dropped  repaired  stepped"), "\(text)")
        #expect(text.contains("evaluations "), "\(text)")
        #expect(text.contains("VALID"), "\(text)")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
        #expect(layout.provenance.path == .intent)
        #expect(layout.items.contains { $0.id == "desk-1" })

        // `--budget` is refused while parsing, before the room is read: without `--path intent`, or below 1.
        #expect(throws: (any Error).self) {
            try DesignCommand.parse(["office-small", "--brief", "x", "--model", "scripted:one", "--budget", "150"])
        }
        #expect(throws: (any Error).self) {
            try DesignCommand.parse([
                "no-such-room", "--brief", "x", "--model", "m", "--path", "intent", "--budget", "0",
            ])
        }
    }

    @Test func designWithAProfileRecordsItOnTheLayout() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        let outputs = data.appendingPathComponent("out")
        let captured = CapturedConsole()
        await #expect(throws: Never.self) {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                try await DesignCommand.parse([
                    "living-rect", "--brief", "Movies every night.", "--model", "scripted:one", "--profile", "japandi",
                    "--output", outputs.path, "--no-image",
                ]).run(console: captured.console)
            }
        }
        let text = captured.outputText
        let layout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: outputs.appendingPathComponent("japandi.json")))
        #expect(layout.provenance.profileID == "japandi")
        #expect(text.contains("== japandi (Japandi) =="), "\(text)")
        // The report is evaluated under the profile, and the fit follows it.
        #expect(text.contains("profile japandi"), "\(text)")
        #expect(text.contains("japandi (Japandi): "), "\(text)")
        #expect(text.contains("targets met"), "\(text)")
        let prompt = try #require(model.requests.first?.prompt)
        #expect(prompt.contains("## Design playbook"))
        #expect(prompt.contains("## Design profile: Japandi"))
        let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
        #expect(try await ledger.entries.count == 1)
    }

    /// Every shipped profile's ID, in the playbook's order, which `--profiles all` designs under before none.
    private static func shippedProfileIDs() throws -> [String] {
        try Playbook.load(from: fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")).profiles
            .map(\.id)
    }

    @Test func designUnderEveryProfileMakesOneCountedCallEach() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        let outputs = data.appendingPathComponent("out")
        let captured = CapturedConsole()
        await #expect(throws: Never.self) {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                try await DesignCommand.parse([
                    "living-rect", "--brief", "Movies every night.", "--model", "scripted:one", "--profiles", "all",
                    "--output", outputs.path, "--plan", outputs.path, "--no-image",
                ]).run(console: captured.console)
            }
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: outputs.path).sorted()
        let shipped = try Self.shippedProfileIDs()
        let ids = shipped + ["none"]
        #expect(names == ids.flatMap { ["\($0).json", "\($0).svg"] }.sorted())
        for id in ids {
            let layout = try ContractCoding.decoder.decode(
                Layout.self, from: Data(contentsOf: outputs.appendingPathComponent("\(id).json")))
            #expect(layout.provenance.profileID == (id == "none" ? nil : id))
        }
        #expect(model.requests.count == ids.count)
        #expect(model.requests.filter { $0.prompt.contains("## Design profile") }.count == shipped.count)
        #expect(captured.outputText.contains("== no profile =="), "\(captured.outputText)")
        #expect(captured.outputText.contains("Readings, no profile:"), "\(captured.outputText)")
        let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
        #expect(try await ledger.entries.count == ids.count)

        // Without the playbook the prompt is the one before it; a profile then needs it.
        let plain = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        await #expect(throws: Never.self) {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: plain)) {
                try await DesignCommand.parse([
                    "living-rect", "--brief", "Movies every night.", "--model", "scripted:one", "--playbook", "off",
                    "--no-image",
                ]).run(console: CapturedConsole().console)
            }
        }
        #expect(plain.requests.first?.prompt.contains("## Design playbook") == false)
        #expect(throws: (any Error).self) {
            try DesignCommand.parse([
                "living-rect", "--brief", "x", "--model", "m", "--playbook", "off", "--profile", "japandi",
            ])
        }
        #expect(throws: (any Error).self) {
            try DesignCommand.parse(["living-rect", "--brief", "x", "--model", "m", "--profiles", "some"])
        }
    }

    @Test func anInterruptStopsTheProfilesStillToCome() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        // The model cancels the command's task while answering the first call, as Ctrl-C does through `Interrupt`.
        let command = Mutex<Task<Void, any Error>?>(nil)
        let model = ScriptedLanguageModel { _ in
            try? await Wait.until("the command's task") { command.withLock { $0 != nil } }
            command.withLock { $0?.cancel() }
            return .text(ScriptedProposals.livingRect)
        }
        let captured = CapturedConsole()
        let environment = environment(data: data, model: model)
        let parsed = try DesignCommand.parse([
            "living-rect", "--brief", "Movies every night.", "--model", "scripted:one", "--profiles", "all",
            "--no-image",
        ])
        let task = Task {
            try await CommandEnvironment.$current.withValue(environment) {
                try await parsed.run(console: captured.console)
            }
        }
        command.withLock { $0 = task }
        await #expect(throws: ExitCode(130)) { try await task.value }
        #expect(model.requests.count == 1)
        let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
        #expect(try await ledger.entries.count == 1)
        let calls = try Self.shippedProfileIDs().count + 1
        #expect(
            captured.errorText.contains("Interrupted; \(calls - 1) of \(calls) calls not made."),
            "\(captured.errorText)")
    }

    @Test func designWithAnUnknownProfileMakesNoCall() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
        let captured = CapturedConsole()
        await #expect(throws: ExitCode(2)) {
            try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                try await DesignCommand.parse([
                    "living-rect", "--brief", "Movies.", "--model", "scripted:one", "--profile", "no-such-profile",
                ]).run(console: captured.console)
            }
        }
        #expect(captured.errorText.contains("No profile with ID 'no-such-profile'"), "\(captured.errorText)")
        #expect(model.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "evals/ledger.json").path))
    }

    @Test func designIntentPathSaysWhyNoIntentCameBack() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        await #expect(throws: ExitCode.failure) {
            try await CommandEnvironment.$current.withValue(environment(data: data, answer: "not JSON {")) {
                try await DesignCommand.parse([
                    "office-small", "--brief", "x", "--model", "scripted:one", "--path", "intent", "--no-image",
                ]).run(console: captured.console)
            }
        }
        #expect(captured.errorText.contains("No usable intent (answer)"), "\(captured.errorText)")
        #expect(captured.errorText.contains("Raw answer: not JSON {"))
    }

    /// The playbook is on by default (decision 235), a resume keeps the run's own setting, and `--playbook` overrides
    /// both.
    @Test func evalRunsPlaybookIsOnByDefaultAndAResumeKeepsItsRunsSetting() throws {
        let plain = RunInfo(name: "plain", startedAt: Date(), models: ["m"], cases: [], attachPlanImage: false)
        var withPlaybook = plain
        withPlaybook.playbook = true
        let noFlag = try EvalCommand.Run.parse(["--models", "m"])
        #expect(noFlag.playbookSetting(resuming: nil) == .on)
        #expect(noFlag.playbookSetting(resuming: plain) == .off)
        #expect(noFlag.playbookSetting(resuming: withPlaybook) == .on)
        let off = try EvalCommand.Run.parse(["--models", "m", "--playbook", "off"])
        #expect(off.playbookSetting(resuming: nil) == .off)
        #expect(off.playbookSetting(resuming: withPlaybook) == .off)
        let on = try EvalCommand.Run.parse(["--models", "m", "--playbook", "on"])
        #expect(on.playbookSetting(resuming: plain) == .on)
        #expect(throws: (any Error).self) {
            try EvalCommand.Run.parse(["--models", "m", "--playbook", "off", "--profile", "japandi"])
        }
        #expect(try EvalCommand.Run.parse(["--models", "m", "--profile", "japandi"]).playbook == nil)
    }

    @Test func evalRunAcceptsPath() async throws {
        #expect(try EvalCommand.Run.parse(["--models", "m"]).path == .direct)
        #expect(try EvalCommand.Run.parse(["--models", "m", "--path", "intent"]).path == .intent)
        #expect(throws: (any Error).self) { try EvalCommand.Run.parse(["--models", "m", "--path", "sideways"]) }

        // A run on the intent path records its path; this answer states no usable item, so no solver runs.
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let unknown = ScriptedProposals.officeSmallIntent.replacingOccurrences(
            of: #""kind": "(desk|deskChair|bookshelf|tableLamp|ceilingLight)""#, with: #""kind": "hovercraft""#,
            options: .regularExpression)
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, answer: unknown)) {
            try await EvalCommand.Run.parse([
                "--cases", "office-small--video-calls", "--models", "scripted:one", "--name", "intent", "--no-image",
                "--path", "intent",
            ]).execute(console: captured.console)
        }
        #expect(status == .completed, "\(captured.errorText)")
        #expect(captured.outputText.contains("on the intent path"), "\(captured.outputText)")
        let warnings = captured.errorText.components(separatedBy: "this is a debug build").count - 1
        #if DEBUG
            #expect(warnings == 1, "\(captured.errorText)")
            #expect(captured.errorText.contains("`just eval-release run …`"))
        #else
            #expect(warnings == 0, "\(captured.errorText)")
        #endif

        // The direct path never warns.
        let direct = CapturedConsole()
        _ = try await CommandEnvironment.$current.withValue(
            environment(data: data, answer: ScriptedProposals.livingRect)
        ) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--family-movie-nights", "--models", "scripted:one", "--name", "direct",
                "--no-image",
            ]).execute(console: direct.console)
        }
        #expect(!direct.errorText.contains("this is a debug build"), "\(direct.errorText)")
        #expect(captured.outputText.contains("ERROR answer"), "\(captured.outputText)")
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
            .filter { $0.hasSuffix("-intent") }
        let run = EvalRunStore(root: data.appendingPathComponent("evals/\(try #require(runs.first))"))
        #expect(try run.runInfo().path == "intent")
        #expect(run.outcomes().map(\.path) == ["intent"])

        // Its resume on the direct path is refused as a usage error.
        await #expect(throws: ExitCode(2)) {
            try await CommandEnvironment.$current.withValue(environment(data: data, answer: unknown)) {
                _ = try await EvalCommand.Run.parse([
                    "--cases", "office-small--video-calls", "--models", "scripted:one", "--resume", run.root.path,
                ]).execute(console: CapturedConsole().console)
            }
        }
    }
}
