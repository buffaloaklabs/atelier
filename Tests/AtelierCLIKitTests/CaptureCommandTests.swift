import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct CaptureCommandTests {
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func run(_ arguments: [String]) throws {
        var command = try AtelierCommand.parseAsRoot(arguments)
        try command.run()
    }

    @Test func endToEndSynthesizeExtractCompare() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = { (name: String) in directory.appendingPathComponent(name).path }

        for source in ["vision", "roomplan"] {
            try run([
                "capture", "synthesize", "--room", "living-rect", "--source", source, "--noise", "standard",
                "--fixtures", fixtures.path, "--output", path("\(source).capture.json"),
            ])
            try run([
                "capture", "extract", "--source", source, path("\(source).capture.json"), "--name", "Living room",
                "--output", path("\(source).room.json"), "--log", path("\(source).log.json"),
            ])
        }
        let room = try ContractCoding.decoder.decode(
            Room.self, from: Data(contentsOf: URL(fileURLWithPath: path("vision.room.json"))))
        #expect(room.walls.count == 4)
        #expect(room.provenance.source == .visionPro)
        let log = try ContractCoding.decoder.decode(
            ExtractionLog.self, from: Data(contentsOf: URL(fileURLWithPath: path("vision.log.json"))))
        #expect(!log.entries.isEmpty)

        try run([
            "capture", "compare", "--truth",
            fixtures.appendingPathComponent("ground-truth/living-rect.truth.json").path,
            path("vision.room.json"), path("roomplan.room.json"), "--output", path("report.md"),
        ])
        let report = try String(contentsOfFile: path("report.md"), encoding: .utf8)
        // Every truth wall matched for both captures, in the summary table's "Walls matched" column.
        #expect(report.contains("| vision | 4/4 |") && report.contains("| roomplan | 4/4 |"), "\(report)")
        #expect(report.contains(" mm"))

        // The same comparison, structurally: every wall and opening matched, and either a recommendation or the
        // within-5-mm refusal, never a refusal for another reason.
        let truth = try ContractCoding.decoder.decode(
            GroundTruth.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("ground-truth/living-rect.truth.json")))
        let candidates = try ["vision", "roomplan"].map { label in
            (
                label: label,
                room: try ContractCoding.decoder.decode(
                    Room.self, from: Data(contentsOf: URL(fileURLWithPath: path("\(label).room.json")))),
                log: ExtractionLog()
            )
        }
        let result = CaptureComparison.compare(truth: truth, candidates: candidates)
        for candidate in result.candidates {
            #expect(candidate.unmatchedTruthWalls.isEmpty && candidate.unmatchedCandidateWalls.isEmpty)
            #expect(candidate.unmatchedTruthOpenings.isEmpty, "\(candidate.label)")
        }
        let recommendation = result.recommendation
        #expect(
            recommendation.hasPrefix("Recommend ")
                || (recommendation.hasPrefix("No recommendation: the mean absolute wall errors")
                    && recommendation.contains("within 5 mm")),
            "\(recommendation)")
        #expect(report.contains("## Recommendation\n\n\(recommendation)"))
    }

    @Test(arguments: ["vision", "roomplan"])
    func extractSquaresWallsUnlessToldNotTo(_ source: String) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = { (name: String) in directory.appendingPathComponent(name).path }
        try run([
            "capture", "synthesize", "--room", "living-rect", "--source", source, "--noise", "standard",
            "--fixtures", fixtures.path, "--output", path("capture.json"),
        ])
        func squaringEntries(_ extra: [String]) throws -> Int {
            try run(
                [
                    "capture", "extract", "--source", source, path("capture.json"), "--name", "Living room",
                    "--output", path("room.json"), "--log", path("log.json"),
                ] + extra)
            let log = try ContractCoding.decoder.decode(
                ExtractionLog.self, from: Data(contentsOf: URL(fileURLWithPath: path("log.json"))))
            return log.entries.filter { $0.message.contains("to square it") }.count
        }
        #expect(try squaringEntries([]) > 0)
        #expect(try squaringEntries(["--no-squaring"]) == 0)
    }

    @Test func squaringDegreesSetsTheToleranceAndConflictsWithNoSquaring() throws {
        let base = ["--source", "vision", "in.json", "--name", "R", "--output", "out.json"]
        #expect(try CaptureCommand.Extract.parse(base).tolerances.squaringAngleDegrees == 2)
        #expect(
            try CaptureCommand.Extract.parse(base + ["--squaring-degrees", "3.5"]).tolerances.squaringAngleDegrees
                == 3.5)
        #expect(try CaptureCommand.Extract.parse(base + ["--no-squaring"]).tolerances.squaringAngleDegrees == 0)
        #expect(throws: (any Error).self) {
            try CaptureCommand.Extract.parse(base + ["--no-squaring", "--squaring-degrees", "3"])
        }
        #expect(throws: (any Error).self) { try CaptureCommand.Extract.parse(base + ["--squaring-degrees", "-1"]) }
    }

    @Test func extractSummaryAlwaysStatesSquaring() {
        let on = ExtractionLog(squaring: .init(toleranceDegrees: 2, turnedWalls: 3, largestTurnDegrees: 0.42))
        #expect(
            CaptureCommand.Extract.squaringSummary(on) == [
                "Squaring on (within 2.0°): turned 3 walls, largest turn 0.42°."
            ])
        let steep = ExtractionLog(squaring: .init(toleranceDegrees: 2, turnedWalls: 1, largestTurnDegrees: 1.5))
        let lines = CaptureCommand.Extract.squaringSummary(steep)
        #expect(lines.count == 2)
        #expect(lines[0] == "Squaring on (within 2.0°): turned 1 wall, largest turn 1.50°.")
        #expect(lines[1].hasPrefix("Warning:") && lines[1].contains("1.50°") && lines[1].contains("--no-squaring"))
        let noGrid = ExtractionLog(
            squaring: .init(
                toleranceDegrees: 2, turnedWalls: 0, largestTurnDegrees: 0, foundDominantDirection: false))
        #expect(
            CaptureCommand.Extract.squaringSummary(noGrid) == [
                "Squaring found no dominant direction; every wall is as measured."
            ])
        let off = ExtractionLog(squaring: .init(toleranceDegrees: 0, turnedWalls: 0, largestTurnDegrees: 0))
        #expect(CaptureCommand.Extract.squaringSummary(off) == ["Squaring off: every wall keeps its measured angle."])
    }

    @Test func extractAddsPassagesByHand() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = { (name: String) in directory.appendingPathComponent(name).path }
        try run([
            "capture", "synthesize", "--room", "living-rect", "--source", "vision", "--noise", "clean",
            "--fixtures", fixtures.path, "--output", path("capture.json"),
        ])
        let base = [
            "capture", "extract", "--source", "vision", path("capture.json"), "--name", "Living room", "--output",
            path("room.json"), "--log", path("log.json"),
        ]
        try run(base)
        let plain = try ContractCoding.decoder.decode(
            Room.self, from: Data(contentsOf: URL(fileURLWithPath: path("room.json"))))
        let wall = try #require(plain.walls.max { $0.length < $1.length })
        let offset = wall.length - 1.2
        try run(base + ["--passage", "\(wall.id):\(offset):0.9"])
        let room = try ContractCoding.decoder.decode(
            Room.self, from: Data(contentsOf: URL(fileURLWithPath: path("room.json"))))
        let passage = try #require(room.openings.first { $0.kind == .passage })
        #expect(passage.wallID == wall.id)
        #expect(abs(passage.offset - offset) < 1e-9 && abs(passage.width - 0.9) < 1e-9)
        let log = try ContractCoding.decoder.decode(
            ExtractionLog.self, from: Data(contentsOf: URL(fileURLWithPath: path("log.json"))))
        #expect(log.entries.contains { $0.message.contains("added by hand") })

        #expect(throws: (any Error).self) { try run(base + ["--passage", "\(wall.id):\(wall.length):0.9"]) }
        #expect(throws: (any Error).self) { try run(base + ["--passage", "wall-1:half:0.9"]) }
    }

    @Test func extractSummaryNamesPossiblePassages() {
        let log = ExtractionLog(
            entries: [], isComplete: true,
            possiblePassages: [PassageSpan(wallID: "wall-2", offset: 1.2, width: 0.95)])
        let lines = CaptureCommand.Extract.passageSummary(log)
        #expect(lines.first?.contains("wall-2") == true)
        // The value to copy is alone on its line, with nothing after it.
        #expect(lines.last == "  --passage wall-2:1.200:0.950")
        #expect(CaptureCommand.Extract.passageSummary(ExtractionLog()).isEmpty)
    }

    @Test func passageErrorQuotesTheValueGiven() {
        do {
            _ = try AtelierCommand.parseAsRoot([
                "capture", "extract", "--source", "vision", "in.json", "--name", "R", "--output", "out.json",
                "--passage", "wall-1:half:0.9",
            ])
            Issue.record("parsed a malformed --passage")
        } catch {
            #expect(AtelierCommand.message(for: error).contains("'wall-1:half:0.9'"))
        }
    }

    @Test func truthRefusesAWorksheetThatIsNotUTF8() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let worksheet = directory.appendingPathComponent("worksheet.txt")
        try #require("room: Office\nceiling: 8'\n".data(using: .utf16)).write(to: worksheet)
        do {
            try run([
                "capture", "truth", "--worksheet", worksheet.path, "--output",
                directory.appendingPathComponent("truth.json").path,
            ])
            Issue.record("read a UTF-16 worksheet")
        } catch {
            let message = String(describing: error) + AtelierCommand.message(for: error)
            #expect(message.contains("UTF-8"), "\(message)")
        }
    }

    @Test func truthConvertsAWorksheet() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let worksheet = directory.appendingPathComponent("worksheet.txt")
        try """
        room: Office
        ceiling: 8'
        wall A: 10' 0"
        wall B: 11' 0"
        wall C: 10' 0"
        wall D: 11' 0"
        opening door: door on A at 8" width 2' 8"
        """.write(to: worksheet, atomically: true, encoding: .utf8)
        let output = directory.appendingPathComponent("truth.json")
        try run(["capture", "truth", "--worksheet", worksheet.path, "--output", output.path])
        let truth = try ContractCoding.decoder.decode(GroundTruth.self, from: Data(contentsOf: output))
        #expect(truth.walls.count == 4 && truth.openings.count == 1)
        #expect(abs(truth.walls[0].length - 3.048) < 1e-9)
    }

    @Test func extractReportsAnUndecodableFileInFull() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("broken.json")
        try Data(#"{"walls": [{"transform": [1, 0, 0]}]}"#.utf8).write(to: input)
        let result = CaptureCommand.Extract.decode(
            source: .roomplan, data: try Data(contentsOf: input), path: input.path)
        guard case .failure(let failure) = result else {
            Issue.record("a surface without dimensions decoded")
            return
        }
        #expect(failure.message.contains("dimensions"))
        #expect(failure.message.contains("walls"))

        let good = try ContractCoding.encoder.encode(
            SyntheticCapture.roomPlan(
                from: try FixtureCatalog(root: fixtures).room("office-small"),
                worldFromRoom: SyntheticCapture.examplePlacement, noise: .clean, seed: 1))
        guard
            case .success(.roomPlan(let capture)) = CaptureCommand.Extract.decode(
                source: .roomplan, data: good, path: "good.json")
        else {
            Issue.record("a synthetic RoomPlan capture did not decode")
            return
        }
        #expect(capture.walls.count == 4)
    }

    /// After its warnings, `extract` lists what is still to supply by hand, or says the room is ready.
    @Test func gapSummaryListsWhatIsLeftOrSaysTheRoomIsReady() throws {
        let fixture = try FixtureCatalog(root: fixtures).room("living-rect")
        let extracted = try RoomPlanExtractor(capturedAt: fixture.provenance.capturedAt).extract(
            SyntheticCapture.roomPlan(
                from: fixture, worldFromRoom: SyntheticCapture.examplePlacement, noise: .clean, seed: 1),
            name: "Living")
        let gaps = extracted.room.annotationGaps
        #expect(gaps.contains(.roomTypeUnspecified))
        #expect(
            CaptureCommand.Extract.gapSummary(extracted.room)
                == ["Still to supply by hand:"] + gaps.map { "  - \($0.description)" })

        #expect(
            CaptureCommand.Extract.gapSummary(fixture) == [
                "Ready to design in: nothing is left to supply by hand."
            ])
    }

    @Test func rootCommandListsCapture() {
        #expect(AtelierCommand.helpMessage().contains("capture"))
        let help = CaptureCommand.helpMessage()
        for subcommand in ["extract", "truth", "compare", "synthesize"] {
            #expect(help.contains(subcommand), "\(subcommand)")
        }
    }

    @Test func groundTruthFixtureValidates() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("ground-truth/living-rect.truth.json"))
        #expect(
            JSONSchemaValidator.validate(
                data, against: GroundTruth.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
    }
}
