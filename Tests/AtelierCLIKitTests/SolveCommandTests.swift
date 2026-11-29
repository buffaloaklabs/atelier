import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct SolveCommandTests {
    /// The repository's shipped `Playbook/`.
    private static let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")

    /// Runs `atelier solve` with the shipped playbook and an empty data directory, so the owner's override is never
    /// read, and returns its exit status and what it printed.
    private func solve(_ arguments: [String]) async throws -> (status: Int32, output: String, errors: String) {
        var command = try SolveCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let environment = CommandEnvironment(
            variables: ["ATELIER_PLAYBOOK_DIR": Self.shipped.path, "ATELIER_DATA_DIR": data.path],
            knownModels: [], resolveModel: { _ in throw ArgumentParser.ValidationError("no models in these tests") })
        var output = ""
        var errors = ""
        do {
            try await CommandEnvironment.$current.withValue(environment) {
                try await command.run(output: &output, errors: &errors)
            }
            return (0, output, errors)
        } catch let exit as ExitCode {
            return (exit.rawValue, output, errors)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func solveCommandWritesLayoutsReportsAndPlans() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await solve([
            "office-small", "--intent", "office-small--video-calls", "--budget", "150", "--count", "2",
            "--workers", "2", "--output", directory.path, "--plans",
        ])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("#  soft  preferences  dropped  repaired  stepped"), "\(result.output)")
        #expect(result.output.contains("evaluations "), "\(result.output)")
        let layoutURL = directory.appendingPathComponent("layout-1.json")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
        let room = try FixtureCatalog(root: fixturesRoot).room("office-small")
        #expect(RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room)).isValid)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("layout-1.report.json").path))
        let plan = try String(contentsOf: directory.appendingPathComponent("layout-1.svg"), encoding: .utf8)
        #expect(plan.contains("<svg"))
    }

    @Test func solveCommandExitsOneWhenNothingFits() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intent = DesignIntent(
            zones: [ZoneIntent(id: "zone", purpose: .conversation)],
            items: [
                ItemIntent(
                    id: "sofa-1", kind: .sofa, zoneID: "zone", widthRange: LengthRange(min: 9, max: 9.5),
                    depthRange: LengthRange(min: 0.9, max: 1), heightRange: LengthRange(min: 0.8, max: 0.9),
                    required: true, isAnchor: true, mount: .floor)
            ],
            relationships: [.againstWall(item: "sofa-1", wallID: nil)], rationale: "Too wide for any wall.")
        let url = directory.appendingPathComponent("wide.intent.json")
        try ContractCoding.encoder.encode(intent).write(to: url)
        let output = directory.appendingPathComponent("out")
        let result = try await solve([
            "living-rect", "--intent", url.path, "--budget", "100", "--output", output.path,
        ])
        #expect(result.status == 1)
        #expect(result.output.contains("No layout."), "\(result.output)")
        #expect(result.output.contains("Unplaced sofa-1: No pose for sofa-1"), "\(result.output)")
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("layout-1.json").path))
    }

    @Test func usageErrorsStillExitTwo() async throws {
        let unknownRoom = try await solve(["no-such-room", "--intent", "office-small--video-calls"])
        #expect(unknownRoom.status == 2)
        #expect(unknownRoom.errors.contains("No fixture named 'no-such-room'"), "\(unknownRoom.errors)")
        let unknownIntent = try await solve(["office-small", "--intent", "no-such-intent"])
        #expect(unknownIntent.status == 2)
        #expect(!unknownIntent.errors.isEmpty)
        for arguments in [
            ["office-small"], ["office-small", "--intent", "office-small--video-calls", "--count", "0"],
            ["office-small", "--intent", "office-small--video-calls", "--plans"],
            ["office-small", "--intent", "office-small--video-calls", "--seed", "minus-one"],
        ] {
            do {
                _ = try AtelierCommand.parseAsRoot(["solve"] + arguments)
                Issue.record("\(arguments) parsed")
            } catch {
                #expect(AtelierCommand.exitStatus(for: error) == 2, "\(arguments): \(error)")
            }
        }
    }

    /// `--profiles all` solves within each of the four shipped profiles and then with none, each into a directory of its
    /// own, and the table gives each layout's profile and fit share.
    @Test func solveWithProfilesAllWritesOneDirectoryPerProfile() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await solve([
            "office-small", "--intent", "office-small--video-calls", "--budget", "150", "--count", "1",
            "--workers", "2", "--output", directory.path, "--profiles", "all",
        ])
        #expect(result.status == 0, "\(result.errors)")
        let names = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern", "none"]
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == names)
        #expect(result.output.contains("profile             #  soft  fit         preferences"), "\(result.output)")
        for name in names {
            let layoutURL = directory.appendingPathComponent("\(name)/layout-1.json")
            let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
            #expect(layout.provenance.profileID == (name == "none" ? nil : name))
            let report = try ContractCoding.decoder.decode(
                RuleReport.self,
                from: Data(contentsOf: directory.appendingPathComponent("\(name)/layout-1.report.json")))
            #expect(report.profileID == layout.provenance.profileID)
            #expect(result.output.contains("\n\(name.padding(toLength: 18, withPad: " ", startingAt: 0))  1  "))
        }
        #expect(result.output.contains("none                1  "), "\(result.output)")
        // With no profile the row's fit share is a dash.
        let noneRow = try #require(result.output.split(separator: "\n").first { $0.hasPrefix("none ") })
        #expect(noneRow.contains("  -  "), "\(noneRow)")
    }

    @Test func solveWithAnUnknownProfileExitsTwo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await solve([
            "office-small", "--intent", "office-small--video-calls", "--budget", "150", "--output", directory.path,
            "--profile", "no-such-profile",
        ])
        #expect(result.status == 2)
        #expect(result.errors.contains("No profile with ID 'no-such-profile'"), "\(result.errors)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        do {
            _ = try AtelierCommand.parseAsRoot([
                "solve", "office-small", "--intent", "office-small--video-calls", "--profiles", "some",
            ])
            Issue.record("--profiles some parsed")
        } catch {
            #expect(AtelierCommand.exitStatus(for: error) == 2)
        }
    }
}
