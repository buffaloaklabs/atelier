import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Testing

@testable import AtelierCLIKit

#if os(macOS)
    import AtelierDevModels
#endif

/// `atelier critique`, against a stand-in `claude` CLI and a scripted model, in a temporary data directory.
extension StandInCLISuites {
    @Suite(.serialized) struct CritiqueCommandTests {
        /// The repo's variables, with `data` as the data directory.
        private func variables(data: URL) -> [String: String] {
            [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_PLAYBOOK_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
                    .path,
            ]
        }

        private func environment(data: URL, model: ScriptedLanguageModel) -> CommandEnvironment {
            CommandEnvironment(
                variables: variables(data: data), knownModels: ["scripted:one"],
                resolveModel: { name in ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model } })
        }

        #if os(macOS)
            /// A stand-in `claude`: it logs each call's prompt to `calls/<n>`, answers a choice (its schema names
            /// `candidateID`) by choosing `plant-beside-door`, answers its first review by asking to remove an item no
            /// candidate has, and keeps every candidate after that.
            private static let standIn = #"""
                #!/bin/sh
                dir="$ATELIER_STAND_IN_DIR"
                mkdir -p "$dir/calls"
                n=$(ls "$dir/calls" | wc -l | tr -d ' ')
                cat > "$dir/calls/$n"
                case "$*" in
                  *candidateID*) answer='{"candidateID":"plant-beside-door","rationale":"The plant clears the door."}' ;;
                  *) if [ "$n" = 0 ]; then
                       answer='{"keep":false,"rationale":"Take out the stray piece.","revisions":[{"operation":"remove","itemID":"ghost-1"}]}'
                     else
                       answer='{"keep":true,"rationale":"It works.","revisions":[]}'
                     fi ;;
                esac
                printf '{"type":"result","subtype":"success","is_error":false,"result":"","structured_output":%s,"usage":{"input_tokens":100,"output_tokens":20}}\n' "$answer"
                """#

            @Test func critiqueCommandPrintsTheRoundsAndChoice() async throws {
                let data = try temporaryDirectory()
                defer { try? FileManager.default.removeItem(at: data) }
                let script = data.appending(path: "claude")
                try Data(Self.standIn.utf8).write(to: script)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
                let cli = [
                    "ATELIER_CLAUDE_PATH": script.path, "ATELIER_STAND_IN_DIR": data.path, "HOME": data.path,
                    "PATH": "/usr/bin:/bin",
                ]
                let environment = CommandEnvironment(
                    variables: variables(data: data), knownModels: [],
                    resolveModel: { name in
                        ModelDescriptor(name: name, billing: .subscription, concurrency: 1) {
                            ClaudeCodeLanguageModel(model: "stand-in", environment: cli)
                        }
                    })
                let output = data.appending(path: "out/chosen.json")
                let captured = CapturedConsole()
                await #expect(throws: Never.self) {
                    try await CommandEnvironment.$current.withValue(environment) {
                        try await CritiqueCommand.parse([
                            "living-rect", "--brief", "Movies every night.", "--model", "claude-code:stand-in",
                            "--profile-of", "good=japandi", "--no-image", "--output", output.path, "good",
                            "plant-beside-door",
                        ]).run(console: captured.console)
                    }
                }
                let text = captured.outputText
                #expect(text.contains("Round 1:\n  good: revise, 1 proposed, 0 applied, 1 refused"), "\(text)")
                #expect(text.contains("refused unknownItem: Revision 0 names 'ghost-1'"), "\(text)")
                #expect(text.contains("  plant-beside-door: keep, 0 proposed"), "\(text)")
                #expect(text.contains("Round 2:\n  good: keep"), "\(text)")
                #expect(!text.contains("Round 3:"), "\(text)")
                #expect(text.contains(CandidateComparison.header), "\(text)")
                #expect(text.contains("good  Japandi  valid"), "\(text)")
                #expect(text.contains("Chose plant-beside-door: The plant clears the door."), "\(text)")
                #expect(text.contains("4 calls"), "\(text)")

                // Each call's prompt: the reviews see one candidate each, and the second review of `good` hears why its
                // revision was refused.
                let prompts = try (0..<4).map {
                    try String(contentsOf: data.appending(path: "calls/\($0)"), encoding: .utf8)
                }
                #expect(prompts[0].contains("## Candidate good"))
                #expect(prompts[0].contains("## Design profile: Japandi"))
                #expect(prompts[1].contains("## Candidate plant-beside-door"))
                #expect(prompts[2].contains("was refused (unknownItem)"))
                #expect(prompts[3].contains("## How to choose"))

                let chosen = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: output))
                let fixture = try FixtureCatalog(root: fixturesRoot).layout(
                    room: "living-rect", variant: "plant-beside-door")
                #expect(chosen.items == fixture.items)
                #expect(
                    chosen.provenance.critique
                        == CritiqueNote(
                            model: "claude-code:stand-in", rounds: 2, rationale: "The plant clears the door.",
                            revised: false))
                let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
                let entries = try await ledger.entries
                #expect(entries.count == 4)
                #expect(entries.allSatisfy { $0.outcome == .succeeded && $0.model == "claude-code:stand-in" })
            }
        #endif

        @Test func critiqueWithOneLayoutStillChooses() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = ScriptedLanguageModel { request in
                request.prompt.contains("## How to choose")
                    ? .text(#"{"candidateID": "good", "rationale": "The only one."}"#)
                    : .text(#"{"keep": true, "rationale": "Fine.", "revisions": []}"#)
            }
            let captured = CapturedConsole()
            await #expect(throws: Never.self) {
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse([
                        "living-rect", "--brief", "Movies every night.", "--model", "scripted:one", "--no-image",
                        "good",
                    ]).run(console: captured.console)
                }
            }
            #expect(model.requests.count == 2)
            #expect(captured.outputText.contains("Chose good: The only one."), "\(captured.outputText)")
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.entries.count == 2)
        }

        /// Without `--critic-adds` the critic is not told it may add, and an add is no revision; with it, Add to Room's
        /// placer places the lamp (decision 1217).
        @Test func criticAddsIsOffByDefault() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            #expect(try !CritiqueCommand.parse(["living-rect", "--brief", "x", "--model", "m", "good"]).criticAdds)
            for adds in [false, true] {
                let model = ScriptedLanguageModel { request in
                    request.prompt.contains("## How to choose")
                        ? .text(ScriptedCritiqueAnswers.choose("no-lamps"))
                        : .text(
                            #"{"keep": false, "rationale": "Light the chair.", "revisions": [{"operation": "add", "#
                                + #""itemID": "", "kind": "tableLamp", "zoneID": "media"}]}"#)
                }
                let output = data.appending(path: "chosen-\(adds).json")
                let captured = CapturedConsole()
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse(
                        [
                            "living-rect", "--brief", "x", "--model", "scripted:one", "--no-image", "--rounds", "1",
                            "--output", output.path, "no-lamps",
                        ] + (adds ? ["--critic-adds"] : [])
                    ).run(console: captured.console)
                }
                let prompt = try #require(model.requests.first?.prompt)
                #expect(prompt.contains("No revision may add, swap or resize") == !adds)
                #expect(prompt.contains("An add names a kind of furniture and a zone") == adds)
                let chosen = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: output))
                #expect(chosen.items.contains { $0.kind == .tableLamp } == adds, "\(captured.outputText)")
            }
        }

        /// Each review carries its own candidate's proposals; the choice the room's appearance alone (decision 1265).
        @Test func critiquePassesEachCandidatesNotes() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("living-rect", in: data)
            // One candidate as the room is, and one that would paint every wall.
            let plain = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
            var painted = plain
            painted.proposedSurfaces = RoomSurfaces(
                walls: SurfaceFinish(
                    kind: .paint, color: LabColor(srgbHex: "#2F4A3C"), name: "Deep sage", source: .designer))
            painted.schemaVersion = painted.lowestSchemaVersion
            for (name, layout) in [("plain", plain), ("painted", painted)] {
                try ContractCoding.encoder.encode(layout).write(to: data.appending(path: "\(name).layout.json"))
            }
            let output = data.appending(path: "chosen.json")
            for asks in [true, false] {
                let model = ScriptedLanguageModel { request in
                    request.prompt.contains("## How to choose")
                        ? .text(ScriptedCritiqueAnswers.choose("painted"))
                        : .text(#"{"keep": true, "rationale": "Fine.", "revisions": []}"#)
                }
                let captured = CapturedConsole()
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse(
                        [
                            finished.url.path, "--brief", "x", "--model", "scripted:one", "--no-image", "--output",
                            output.path, data.appending(path: "plain.layout.json").path,
                            data.appending(path: "painted.layout.json").path,
                        ] + (asks ? ["--appearance", "--images", finished.images.path] : [])
                    ).run(console: captured.console)
                }
                let prompts = model.requests.map(\.prompt)
                try #require(prompts.count == 3)
                #expect(prompts.allSatisfy { $0.contains("## The room's appearance") == asks })
                #expect(prompts.allSatisfy { $0.contains("\"Made-up Oak\"") == asks })
                let wallColor = try finished.wallColorWords
                #expect(prompts.map { $0.contains(wallColor) } == [asks, false, asks])
                #expect(prompts.map { $0.contains("\"Deep sage\"") } == [false, asks, false])
                let chosen = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: output))
                #expect(chosen.proposedSurfaces == painted.proposedSurfaces)
                #expect(chosen.schemaVersion == Layout.designerFinishSchemaVersion)
            }
        }

        /// A built-in's image is read from `--images` for the reviews and the choice alike (decision 1379).
        @Test func critiqueReadsABuiltInsImage() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("dining-cabinets", in: data)
            try finished.tileTheIslandAlone()
            let layout = try FixtureCatalog(root: fixturesRoot).layout(room: "dining-cabinets", variant: "good")
            let candidate = data.appending(path: "good.layout.json")
            try ContractCoding.encoder.encode(layout).write(to: candidate)
            let model = ScriptedLanguageModel { request in
                request.prompt.contains("## How to choose")
                    ? .text(ScriptedCritiqueAnswers.choose("good"))
                    : .text(#"{"keep": true, "rationale": "Fine.", "revisions": []}"#)
            }
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                try await CritiqueCommand.parse([
                    finished.url.path, "--brief", "x", "--model", "scripted:one", "--no-image", "--appearance",
                    "--images", finished.images.path, candidate.path,
                ]).run(console: captured.console)
            }
            let prompts = model.requests.map(\.prompt)
            #expect(prompts.count == 2)
            let color = try finished.wallColorWords
            #expect(prompts.allSatisfy { $0.contains("- island-1: tile, carrying a tiled image, ") })
            #expect(prompts.allSatisfy { $0.contains(color) })
            #expect(!captured.outputText.contains("Note:"), "\(captured.outputText)")
        }

        @Test func anUnknownChoiceExitsOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = ScriptedLanguageModel { request in
                request.prompt.contains("## How to choose")
                    ? .text(#"{"candidateID": "nobody", "rationale": "?"}"#)
                    : .text(#"{"keep": true, "rationale": "Fine.", "revisions": []}"#)
            }
            let captured = CapturedConsole()
            await #expect(throws: ExitCode.failure) {
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse([
                        "living-rect", "--brief", "x", "--model", "scripted:one", "--no-image", "good",
                    ]).run(console: captured.console)
                }
            }
            #expect(captured.outputText.contains("Chose nothing."))
            #expect(captured.errorText.contains("No choice (answer)"), "\(captured.errorText)")
        }

        @Test func aSpentBudgetExitsThree() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = ScriptedLanguageModel { _ in .text(#"{"keep": true, "rationale": "Fine.", "revisions": []}"#) }
            let captured = CapturedConsole()
            // One call fits the cap: the review. The choice is refused before it is made.
            await #expect(throws: ExitCode(3)) {
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse([
                        "living-rect", "--brief", "x", "--model", "scripted:one", "--no-image", "--cap", "1", "good",
                    ]).run(console: captured.console)
                }
            }
            #expect(model.requests.count == 1)
            #expect(captured.outputText.contains("Chose nothing."))
        }

        @Test func usageErrorsExitTwoBeforeAnyCall() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = ScriptedLanguageModel(responses: [])
            // A profile the playbook does not hold.
            let captured = CapturedConsole()
            await #expect(throws: ExitCode(2)) {
                try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
                    try await CritiqueCommand.parse([
                        "living-rect", "--brief", "x", "--model", "scripted:one", "--profile-of", "good=no-such-style",
                        "good",
                    ]).run(console: captured.console)
                }
            }
            #expect(captured.errorText.contains("No profile with ID 'no-such-style'"), "\(captured.errorText)")
            #expect(model.requests.isEmpty)
            // Refused while parsing: a --profile-of for a layout not given, too many rounds, no layout at all.
            for arguments in [
                ["living-rect", "--brief", "x", "--model", "m", "--profile-of", "other=japandi", "good"],
                ["living-rect", "--brief", "x", "--model", "m", "--rounds", "4", "good"],
                ["living-rect", "--brief", "x", "--model", "m"],
                ["living-rect", "--brief", "x", "--model", "m", "--profile-of", "good", "good"],
            ] {
                #expect(throws: (any Error).self, "\(arguments)") { try CritiqueCommand.parse(arguments) }
            }
            #expect(
                CritiqueCommand.candidateIDs(["a/good.layout.json", "b/good.json", "good"]) == [
                    "good", "good-2", "good-3",
                ])
        }
    }
}
