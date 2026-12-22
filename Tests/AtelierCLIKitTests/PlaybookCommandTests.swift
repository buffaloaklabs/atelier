import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct PlaybookCommandTests {
    /// `Tests/Support/Playbook/`.
    private static let support = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Support/Playbook")

    /// The repository's shipped `Playbook/`.
    private static let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")

    /// An environment whose shipped playbook is `playbook` and whose data directory is `data`, which holds no
    /// override unless a test writes one.
    private func environment(playbook: URL, data: URL) -> CommandEnvironment {
        CommandEnvironment(
            variables: ["ATELIER_PLAYBOOK_DIR": playbook.path, "ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { _ in throw ArgumentParser.ValidationError("no models in these tests") })
    }

    /// Runs `atelier playbook <arguments>` and returns its exit status and what it printed.
    private func run(
        _ arguments: [String], playbook: URL = shipped, data: URL? = nil
    ) throws -> (status: Int32, output: String, errors: String) {
        let data = try data ?? temporaryDirectory()
        var output = ""
        var errors = ""
        let parsed = try PlaybookCommand.parseAsRoot(arguments)
        let status: Int32 = CommandEnvironment.$current.withValue(environment(playbook: playbook, data: data)) {
            do {
                switch parsed {
                case let check as PlaybookCommand.Check: try check.run(output: &output, errors: &errors)
                case let select as PlaybookCommand.Select: try select.run(output: &output, errors: &errors)
                default: Issue.record("unexpected command \(parsed)")
                }
                return 0
            } catch let exit as ExitCode {
                return exit.rawValue
            } catch {
                Issue.record("unexpected error \(error)")
                return -1
            }
        }
        return (status, output, errors)
    }

    @Test func checkExitsZeroOnTheShippedPlaybook() throws {
        let result = try run(["check"])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.errors.isEmpty)
        #expect(result.output.contains("5 files, 16 profiles"), "\(result.output)")
        // Japandi's entries all cite a source checked against the text (decision 278); Bohemian keeps one unsourced
        // line.
        #expect(!result.output.contains("warning  shipped profiles/japandi.md (japandi): "), "\(result.output)")
        #expect(
            result.output.contains("warning  shipped profiles/eclectic-bohemian.md (eclectic-bohemian): "),
            "\(result.output)")
        #expect(result.output.contains("no lint findings"), "\(result.output)")
    }

    @Test func checkExitsOneOnALintFinding() throws {
        let result = try run(["check"], playbook: Self.support.appendingPathComponent("lint-failing"))
        #expect(result.status == 1)
        #expect(result.errors.contains("general.md:7"), "\(result.errors)")
        #expect(result.errors.contains("'18 inches'"), "\(result.errors)")
    }

    @Test func checkReadsTheOverride() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let override = data.appendingPathComponent("playbook")
        try FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: Self.support.appendingPathComponent("lint-failing/general.md"),
            to: override.appendingPathComponent("general.md"))
        let result = try run(["check"], data: data)
        #expect(result.status == 1)
        #expect(result.errors.contains("playbook/general.md:7"), "\(result.errors)")
    }

    @Test func checkExitsTwoWhenItCannotLoad() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        try FileManager.default.createDirectory(
            at: data.appendingPathComponent("playbook/profiles"), withIntermediateDirectories: true)
        try "not a profile".write(
            to: data.appendingPathComponent("playbook/profiles/broken.md"), atomically: true, encoding: .utf8)
        let result = try run(["check"], data: data)
        #expect(result.status == 2)
        #expect(result.errors.contains("broken.md"), "\(result.errors)")

        let missing = data.appendingPathComponent("no-such-playbook")
        #expect(try run(["check"], playbook: missing, data: data).status == 2)
    }

    @Test func selectPrintsTheEstimatedTokens() throws {
        let result = try run(["select", "livingRoom", "--profile", "japandi"])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("Japandi"))
        #expect(result.output.contains("m ("), "placeholders are filled: \(result.output)")
        #expect(!result.output.contains("{threshold:"))
        let last = try #require(result.output.split(separator: "\n").last)
        #expect(last.hasPrefix("Estimated tokens: "), "\(last)")

        let tight = try run(["select", "bedroom", "--budget", "100"])
        #expect(tight.status == 0)
        #expect(tight.output.contains("entries left out"), "\(tight.output)")
    }

    @Test func selectRefusesAnUnknownProfileOrRoomType() throws {
        #expect(try run(["select", "livingRoom", "--profile", "no-such-profile"]).status == 2)
        #expect(throws: (any Error).self) { try PlaybookCommand.parseAsRoot(["select", "kitchen"]) }
    }

    @Test func checkReadsTheLearnedTargetsOfTheDataDirectory() throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let file = Playbook.standardLearnedTargets(environment: ["ATELIER_DATA_DIR": data.path])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var learned = LearnedTargets()
        learned.targets = [
            LearnedTargets.Target(
                tendency: Tendency(measure: .lowness, minimum: 0.6, maximum: nil),
                acceptedAt: Date(timeIntervalSince1970: 1_790_000_000), liked: 6, disliked: 4, roomTypes: [.livingRoom])
        ]
        try ContractCoding.encoder.encode(learned).write(to: file)
        let result = try run(["check"], data: data)
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("the personal profile 'learned-taste'"), "\(result.output)")

        // A bad file is a warning, and the playbook still loads.
        try Data("not JSON".utf8).write(to: file)
        let bad = try run(["check"], data: data)
        #expect(bad.status == 0, "\(bad.errors)")
        #expect(bad.output.contains("warning  learned targets \(file.path): "), "\(bad.output)")
        #expect(!bad.output.contains("the personal profile"), "\(bad.output)")
    }

    @Test func fixturesLoadsAndLintsThePlaybook() throws {
        let good = try FixturesCommand.parse(["--root", fixturesRoot.path, "--playbook", Self.shipped.path])
        var output = ""
        var errors = ""
        try good.run(output: &output, errors: &errors)
        #expect(errors.isEmpty, "\(errors)")
        #expect(output.contains("ok  playbook  5 files, 16 profiles"), "\(output)")

        let bad = try FixturesCommand.parse([
            "--root", fixturesRoot.path, "--playbook", Self.support.appendingPathComponent("lint-failing").path,
        ])
        output = ""
        errors = ""
        #expect(throws: ExitCode.failure) { try bad.run(output: &output, errors: &errors) }
        #expect(errors.contains("FAIL playbook"), "\(errors)")
        #expect(errors.contains("'18 inches'"), "\(errors)")
    }
}
