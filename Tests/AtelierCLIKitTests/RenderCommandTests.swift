import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

/// The repo's `Fixtures/` directory, found from this source file's location.
let fixturesRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

struct RenderCommandTests {
    private func render(_ arguments: [String]) throws -> (output: String, errors: String) {
        var command = try RenderCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        try command.run(output: &output, errors: &errors)
        return (output, errors)
    }

    @Test func rendersAFixtureLayoutToSVGAndPNG() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["plan.svg", "plan.png"] {
            let url = directory.appendingPathComponent(name)
            let result = try render(["living-rect", "chair-in-door-swing", "--report", "--output", url.path])
            #expect(result.output == "Wrote \(url.path)\n")
            #expect(result.errors.isEmpty)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        let svg = try String(contentsOf: directory.appendingPathComponent("plan.svg"), encoding: .utf8)
        #expect(svg.contains("class=\"violation\""))
    }

    /// An ignored failure is not drawn; `--no-ignores` draws the plan of the layout with nothing ignored.
    @Test func noIgnoresDrawsAnIgnoredFailure() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        layout.ignoredFindings = zip(report.findings, report.findingIdentities).compactMap { finding, identity in
            guard finding.ruleID == "doorSwingClear", finding.status == .fail, let identity else { return nil }
            return IgnoredFinding(finding, identity: identity, note: nil, at: Date(timeIntervalSince1970: 0))
        }
        #expect(layout.ignoredFindings?.count == 1)
        layout.schemaVersion = Layout.ignoredFindingsSchemaVersion
        let file = directory.appendingPathComponent("layout.json")
        try ContractCoding.encoder.encode(layout).write(to: file)
        func svg(_ layout: String, _ flags: [String]) throws -> String {
            let url = directory.appendingPathComponent("plan.svg")
            _ = try render(["living-rect", layout, "--output", url.path] + flags)
            return try String(contentsOf: url, encoding: .utf8)
        }
        #expect(try !svg(file.path, ["--report"]).contains("class=\"violation\""))
        #expect(
            try svg(file.path, ["--report", "--no-ignores"]) == svg("chair-in-door-swing", ["--report"]))
        #expect(throws: (any Error).self) {
            try RenderCommand.parse(["living-rect", "good", "--output", "plan.svg", "--no-ignores"])
        }
    }

    @Test func renderTakesALook() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("plan.svg")
        _ = try render(["living-rect", "good", "--look", "blueprint", "--output", url.path])
        #expect(try String(contentsOf: url, encoding: .utf8).contains("#e8eef6"))
        let png = directory.appendingPathComponent("plan.png")
        _ = try render(["living-rect", "good", "--look", "blueprint", "--theme", "dark", "--output", png.path])
        #expect(FileManager.default.fileExists(atPath: png.path))
    }

    @Test func renderDefaultsToClassic() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("plan.svg")
        _ = try render(["living-rect", "good", "--report", "--output", url.path])
        let room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        let layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
        let expected = SVGPlanWriter.svg(
            PlanSceneBuilder.build(
                room: room, layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout),
                options: PlanOptions()))
        #expect(try String(contentsOf: url, encoding: .utf8) == expected)
    }

    @Test func aDarkPNGNeedsThePNGOutput() throws {
        var command = try RenderCommand.parse(["living-rect", "--theme", "dark", "--output", "unused.svg"])
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        #expect(throws: ExitCode(2)) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("--theme"))
    }

    @Test func rendersARoomFileByPath() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let room = fixturesRoot.appendingPathComponent("rooms/bedroom-bay.room.json").path
        let url = directory.appendingPathComponent("room.svg")
        _ = try render([room, "--no-dimensions", "--output", url.path])
        let svg = try String(contentsOf: url, encoding: .utf8)
        #expect(svg.contains("DOOR door-1"))
        #expect(!svg.contains("class=\"dimension\""))
    }

    @Test func unknownFixtureExitsTwo() throws {
        var command = try RenderCommand.parse(["no-such-room", "--output", "unused.svg"])
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        #expect(throws: ExitCode(2)) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("no-such-room"))
        #expect(output.isEmpty)
    }

    @Test func rejectsBadArguments() {
        #expect(throws: (any Error).self) { try RenderCommand.parse(["living-rect", "--output", "plan.jpg"]) }
        #expect(throws: (any Error).self) { try RenderCommand.parse(["living-rect", "--report", "--output", "p.svg"]) }
    }

    @Test func rendersALayoutFileByPath() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let layout = fixturesRoot.appendingPathComponent("layouts/office-small/good.layout.json").path
        let url = directory.appendingPathComponent("plan.svg")
        _ = try render(["office-small", layout, "--report", "--output", url.path])
        let svg = try String(contentsOf: url, encoding: .utf8)
        #expect(svg.contains("data-id=\"desk-1\""))
    }

    @Test func allClearancesDrawsPassingWalkways() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = directory.appendingPathComponent("failing.svg")
        let all = directory.appendingPathComponent("all.svg")
        _ = try render(["living-rect", "good", "--report", "--output", failing.path])
        _ = try render(["living-rect", "good", "--report", "--all-clearances", "--output", all.path])
        #expect(!(try String(contentsOf: failing, encoding: .utf8)).contains("class=\"walkway\""))
        #expect(try String(contentsOf: all, encoding: .utf8).contains("class=\"walkway\""))
    }

    @Test func noTicksLeavesOutTheRulers() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let with = directory.appendingPathComponent("with.svg")
        let without = directory.appendingPathComponent("without.svg")
        _ = try render(["office-small", "--output", with.path])
        _ = try render(["office-small", "--no-ticks", "--output", without.path])
        #expect(try String(contentsOf: with, encoding: .utf8).contains("class=\"ruler\""))
        #expect(!(try String(contentsOf: without, encoding: .utf8)).contains("class=\"ruler\""))
    }
}
