import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierCLIKit

#if os(macOS)
    import AtelierDevModels
#endif

/// A made-up finished room for the `--appearance` tests: a fixture room with a wood floor and a stored image on every
/// wall, both written under a temporary folder.
struct FinishedRoom {
    /// The room's JSON file.
    var url: URL
    var room: Room
    /// The folder `--images` names, which holds the walls' image, all `#4F6B57`, unless it was left out.
    var images: URL
    var wallImage: SurfaceImage

    init(_ name: String, in folder: URL, storesImage: Bool = true) throws {
        images = folder.appending(path: "images", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let unnamed = folder.appending(path: "swatch.png")
        let pixels = (0..<64).flatMap { _ -> [UInt8] in [0x4F, 0x6B, 0x57, 255] }
        #if os(macOS)
            try #require(FinishImage.writePNG(pixels, width: 8, height: 8, to: unnamed))
        #endif
        let bytes = try Data(contentsOf: unnamed)
        wallImage = SurfaceImage(digest: SHA256Digest.hex(of: bytes), fileExtension: .png)
        if storesImage { try bytes.write(to: images.appending(path: wallImage.fileName)) }
        room = try FixtureCatalog(root: fixturesRoot).room(name)
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, color: LabColor(srgbHex: "#D8C3A0"), name: "Made-up Oak", source: .hex),
            walls: SurfaceFinish(kind: .other, name: "Made-up Paper", source: .image, image: wallImage))
        room.schemaVersion = room.lowestSchemaVersion
        room = try room.validated()
        url = folder.appending(path: "\(name).room.json")
        try ContractCoding.encoder.encode(room).write(to: url)
    }

    /// What the prompt says of the walls' image when its color was read.
    var wallColorWords: String {
        get throws { "mostly \(ColorWords.describe(try #require(LabColor(srgbHex: "#4F6B57"))))" }
    }

    /// Writes the room again, `dining-cabinets`, with its floor and walls unfinished and the walls' image tiled on
    /// `island-1`.
    func tileTheIslandAlone() throws {
        var room = room
        room.surfaces = nil
        var image = wallImage
        image.tile = SurfaceTile(
            width: 0.3, height: 0.3, match: .straight, repeatWidth: 0.3, repeatHeight: 0.3, widthSource: .owner,
            heightSource: .owner,
            original: SurfaceTile.Original(digest: image.digest, fileExtension: .png, pixelWidth: 8, pixelHeight: 8),
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 8, height: 8))
        let index = try #require(room.fixedFeatures.firstIndex { $0.id == "island-1" })
        room.fixedFeatures[index].bodyFinish = SurfaceFinish(kind: .tile, source: .image, image: image)
        try ContractCoding.encoder.encode(try room.validated()).write(to: url)
    }
}

/// `atelier design --appearance --finishes --images` (decision 1270), against a stand-in `claude` CLI and a scripted
/// model, in a temporary data directory.
extension StandInCLISuites {
    @Suite(.serialized) struct DesignCommandTests {
        private static let finishesJSON = """
            "finishes": {"floor": {"kind": "wood", "colorHex": "#5C4033", "name": "Dark walnut"},
                         "walls": [{"wallID": "wall-3", "kind": "paint", "colorHex": "#2F4A3C", "name": "Deep sage"}]}
            """

        private static func addingFinishes(_ finishesJSON: String = finishesJSON, to json: String) -> String {
            let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
            precondition(trimmed.hasSuffix("}"))
            return "\(trimmed.dropLast()),\n \(finishesJSON)}"
        }

        private func variables(data: URL) -> [String: String] {
            [
                "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
                "ATELIER_PLAYBOOK_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
                    .path,
            ]
        }

        /// Runs `design` over `room` with `arguments` on `model`; what it printed.
        private func design(
            _ room: String, _ arguments: [String], data: URL, model: ScriptedLanguageModel
        ) async throws -> CapturedConsole {
            let environment = CommandEnvironment(
                variables: variables(data: data), knownModels: ["scripted:one"],
                resolveModel: { name in ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model } })
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment) {
                try await DesignCommand.parse(
                    [room, "--brief", "Movies.", "--model", "scripted:one", "--no-image"] + arguments
                ).run(console: captured.console)
            }
            return captured
        }

        #if os(macOS)
            /// A stand-in `claude`: it keeps the prompt in `prompt` and answers with `answer.json`.
            private static let standIn = #"""
                #!/bin/sh
                cat > "$ATELIER_STAND_IN_DIR/prompt"
                printf '{"type":"result","subtype":"success","is_error":false,"result":"","structured_output":'
                cat "$ATELIER_STAND_IN_DIR/answer.json"
                printf ',"usage":{"input_tokens":100,"output_tokens":20}}\n'
                """#

            @Test func designPassesAppearanceAndFinishes() async throws {
                let data = try temporaryDirectory()
                defer { try? FileManager.default.removeItem(at: data) }
                let finished = try FinishedRoom("living-rect", in: data)
                let script = data.appending(path: "claude")
                try Data(Self.standIn.utf8).write(to: script)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
                // On one line, as the CLI prints its result.
                let answer = try JSONSerialization.jsonObject(
                    with: Data(Self.addingFinishes(to: ScriptedProposals.livingRect).utf8))
                try JSONSerialization.data(withJSONObject: answer).write(to: data.appending(path: "answer.json"))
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
                let output = data.appending(path: "out/layout.json")
                let captured = CapturedConsole()
                // `--finishes` alone brings the appearance, with the image's color.
                try await CommandEnvironment.$current.withValue(environment) {
                    try await DesignCommand.parse([
                        finished.url.path, "--brief", "Movies.", "--model", "claude-code:stand-in", "--finishes",
                        "--images", finished.images.path, "--no-image", "--output", output.path,
                    ]).run(console: captured.console)
                }
                let prompt = try String(contentsOf: data.appending(path: "prompt"), encoding: .utf8)
                #expect(prompt.components(separatedBy: "## The room's appearance").count == 2)
                #expect(prompt.contains("Floor: wood, "))
                #expect(prompt.contains("Made-up Oak"))
                #expect(prompt.contains(try finished.wallColorWords))
                #expect(prompt.contains("## Wall and floor colors"))
                #expect(!prompt.contains(finished.wallImage.digest))

                let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: output))
                #expect(layout.schemaVersion == Layout.designerFinishSchemaVersion)
                #expect(layout.proposedSurfaces?.floor?.name == "Dark walnut")
                #expect(layout.proposedSurfaces?.floor?.source == .designer)
                #expect(layout.proposedSurfaces?.wallFinishes.map(\.wallID) == ["wall-3"])
                _ = try layout.validated(in: finished.room)

                let text = captured.outputText
                #expect(
                    text.contains(
                        "\nFloor: wood, dark brown (LRV 6), named \"Dark walnut\" (proposed for this layout).\n"
                            + "wall-3: paint, dark muted green (LRV 6), named \"Deep sage\" (proposed for this layout).\n"
                    ),
                    "\(text)")
                #expect(!text.contains("Made-up"), "only what the layout proposes: \(text)")
                #expect(!text.contains("Note:"), "\(text)")
            }
        #endif

        @Test func appearanceAloneAsksForNoFinishesAndNeitherSaysNothing() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("living-rect", in: data)
            for asks in [true, false] {
                let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
                let captured = try await design(
                    finished.url.path, asks ? ["--appearance"] : [], data: data, model: model)
                let prompt = try #require(model.requests.first?.prompt)
                #expect(prompt.contains("## The room's appearance") == asks)
                #expect(prompt.contains("Made-up Paper") == asks)
                // Without `--images` the image has no color, and nothing is said about a file.
                #expect(!prompt.contains("mostly"))
                #expect(!prompt.contains("## Wall and floor colors"))
                #expect(!captured.outputText.contains("Note:"), "\(captured.outputText)")
                #expect(!captured.outputText.contains("finishes"), "\(captured.outputText)")
            }
        }

        /// The solver knows nothing of finishes, so the best layout must be given them (decision 1267).
        @Test func theIntentPathWritesTheProposedFinishes() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("office-small", in: data)
            let model = ScriptedLanguageModel { _ in
                .text(Self.addingFinishes(to: ScriptedProposals.officeSmallIntent))
            }
            let output = data.appending(path: "layout.json")
            let captured = try await design(
                finished.url.path,
                [
                    "--path", "intent", "--budget", "150", "--finishes", "--images", finished.images.path, "--output",
                    output.path,
                ], data: data, model: model)
            let prompt = try #require(model.requests.first?.prompt)
            #expect(prompt.contains(try finished.wallColorWords))
            #expect(prompt.contains("## Wall and floor colors"))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: output))
            #expect(layout.schemaVersion == Layout.designerFinishSchemaVersion)
            #expect(layout.proposedSurfaces?.floor?.name == "Dark walnut")
            #expect(layout.proposedSurfaces?.wallFinishes.map(\.finish.source) == [.designer])
            #expect(captured.outputText.contains("\"Dark walnut\" (proposed for this layout)."))
        }

        @Test func askingForFinishesSaysWhenNoneCameBack() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = ScriptedLanguageModel { _ in
                .text(Self.addingFinishes(#""finishes": {"walls": []}"#, to: ScriptedProposals.livingRect))
            }
            let captured = try await design("living-rect", ["--finishes"], data: data, model: model)
            #expect(captured.outputText.contains("No wall or floor finishes proposed."), "\(captured.outputText)")
        }

        @Test func anImageThatCannotBeReadIsNotedAndHasNoColor() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("living-rect", in: data, storesImage: false)
            let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
            let captured = try await design(
                finished.url.path, ["--appearance", "--images", finished.images.path], data: data, model: model)
            let prompt = try #require(model.requests.first?.prompt)
            #expect(prompt.contains("carrying an image"))
            #expect(!prompt.contains("mostly"))
            #expect(
                captured.outputText.contains(
                    "Note: No color could be read from the image \(finished.wallImage.fileName)"),
                "\(captured.outputText)")
        }

        /// A built-in's image is found in the same folder as a wall's (decision 1379).
        @Test func aBuiltInsImageIsReadFromTheImagesFolder() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let finished = try FinishedRoom("dining-cabinets", in: data)
            try finished.tileTheIslandAlone()
            let model = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) }
            // The answer is another room's, so whether its layout passes does not matter here.
            _ = try? await design(
                finished.url.path, ["--appearance", "--images", finished.images.path], data: data, model: model)
            let prompt = try #require(model.requests.first?.prompt)
            #expect(prompt.contains("- island-1: tile, carrying a tiled image, "))
            #expect(prompt.contains(try finished.wallColorWords))
        }

        @Test func imagesWithoutAppearanceIsAUsageError() throws {
            let design = ["design", "living-rect", "--brief", "x", "--model", "m", "--images", "path/to/images"]
            let critique = [
                "critique", "living-rect", "--brief", "x", "--model", "m", "good", "--images", "path/to/images",
            ]
            for arguments in [design, critique] {
                let error = #expect(throws: (any Error).self) { try AtelierCommand.parseAsRoot(arguments) }
                #expect(AtelierCommand.exitStatus(for: try #require(error)) == 2)
                #expect(AtelierCommand.fullMessage(for: try #require(error)).contains("--images needs --appearance"))
                #expect(throws: Never.self) { try AtelierCommand.parseAsRoot(arguments + ["--appearance"]) }
            }
            #expect(throws: Never.self) { try AtelierCommand.parseAsRoot(design + ["--finishes"]) }
        }

        #if os(macOS)
            @Test func theCoderReadsAnImageAndRefusesALargeOne() throws {
                let data = try temporaryDirectory()
                defer { try? FileManager.default.removeItem(at: data) }
                let url = data.appending(path: "swatch.png")
                let pixels = (0..<12).flatMap { _ -> [UInt8] in [0x5C, 0x40, 0x33, 255] }
                try #require(FinishImage.writePNG(pixels, width: 4, height: 3, to: url))
                let bytes = try Data(contentsOf: url)
                let read = try #require(ImageColorCoder().decode(bytes))
                #expect(read.width == 4 && read.height == 3)
                #expect(
                    try #require(read.meanColor()).deltaE2000(try #require(LabColor(srgbHex: "#5C4033"))) < 0.5)
                #expect(ImageColorCoder(maximumPixels: 12).decode(bytes) != nil)
                #expect(ImageColorCoder(maximumPixels: 11).decode(bytes) == nil)
                #expect(ImageColorCoder().decode(Data("<html>not an image</html>".utf8)) == nil)
                #expect(ImageColorCoder().decode(Data()) == nil)
                #expect(ImageColorCoder().png(read) == nil && ImageColorCoder().jpeg(read) == nil)
            }
        #endif
    }
}
