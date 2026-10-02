import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier design --path intent` and `atelier eval run --path`, against a scripted model.
struct IntentCommandTests {
    /// An environment whose data directory is `data`, whose fixtures are the repo's, and whose models all answer with
    /// `answer`.
    private func environment(data: URL, answer: String) -> CommandEnvironment {
        let model = ScriptedLanguageModel { _ in .text(answer) }
        return CommandEnvironment(
            variables: [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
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
