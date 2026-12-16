import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `Fixtures/plugins/example-sh-api` (decision 968): the made-up `/bin/sh` program, replayed from the exchanges recorded
/// by running it under the real sandbox. No process starts here; `OwnersSandboxTests` runs the script itself.
@Suite("ProgramSample")
struct ProgramSampleTests {
    static let folder = MadeUpPluginsTests.folder("example-sh-api")

    static func text(_ path: String) throws -> String {
        try String(contentsOf: folder.appending(path: path), encoding: .utf8)
    }

    /// A host whose program replays the recorded check or read exchange, whichever its first request asks for.
    static func replayHost(strict: Bool, log: StandInProgramHost.MismatchLog = .init()) throws -> StandInProgramHost {
        let read = StandInProgramHost.replaying(try text("tests/basic/exchange.jsonl"), strict: strict, mismatches: log)
        let check = StandInProgramHost.replaying(
            try text("tests/check.exchange.jsonl"), strict: strict, mismatches: log)
        return StandInProgramHost {
            let chosen = Mutex<StandInProgramHost.Script?>(nil)
            return { index, line in
                if index == 1 { chosen.withLock { $0 = line.contains("\"type\":\"check\"") ? check : read } }
                return (chosen.withLock { $0 } ?? read)(index, line)
            }
        }
    }

    @Test func theManifestAndFilesAreClean() throws {
        let manifest = try PluginManifest.read(try Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        #expect(manifest.tier == 2 && manifest.program?.interpreter == "/bin/sh")
        #expect(PluginManifestValidator.validate(manifest) == [])
        #expect(ProgramFiles.findings(for: manifest, in: Self.folder) == [])
        #expect(manifest.network.hosts.allSatisfy { $0.hasSuffix("example.com") })
    }

    @Test func itChecksCleanByReplayingItsRecordedExchanges() async throws {
        let log = StandInProgramHost.MismatchLog()
        let host = try Self.replayHost(strict: true, log: log)
        let report = await PluginCheck.runProgram(folder: Self.folder, host: host, ownerTrusts: true)
        #expect(report.isClean, "\(report)")
        #expect(log.all.isEmpty, "\(log.all)")
        #expect(report.cases.map(\.name) == ["(check)", "basic"] && report.cases[1].products == 3)
        #expect(report.cases[1].compared && report.cases[1].difference == nil)
    }

    @Test func aHostLineThatChangedFailsTheReplay() async throws {
        let manifestData = try Data(contentsOf: Self.folder.appending(path: "plugin.json"))
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let copy = parent.appending(path: "example-sh-api")
        try FileManager.default.copyItem(at: Self.folder, to: copy)
        try manifestData.write(to: copy.appending(path: "plugin.json"))
        try Data("{\"storeID\": \"999\"}".utf8).write(to: copy.appending(path: "tests/basic/settings.json"))
        let log = StandInProgramHost.MismatchLog()
        let report = await PluginCheck.runProgram(
            folder: copy, host: try Self.replayHost(strict: true, log: log), ownerTrusts: true)
        #expect(!report.isClean && !log.all.isEmpty)
    }

    @Test func itRunsEndToEndOverItsRecordedResponsesAndTheKeyReachesOnlyTheNetwork() async throws {
        let data = try pluginTestFolder("sample-data")
        defer { try? FileManager.default.removeItem(at: data) }
        let plugins = PluginStore(dataDirectory: data)
        try PluginStoreTests.install(plugins, from: Self.folder)
        try plugins.updateSettings { $0.values["example-sh-api"] = ["storeID": "123"] }
        let secrets = InMemoryPluginSecrets()
        let key = "sk_made_up_0123456789"
        try secrets.save(key, plugin: "example-sh-api", key: "apiKey")
        let transport: StandInTransport = try PluginCheck.recordedTransport(
            Self.folder.appending(path: "tests/basic/responses.jsonl"))
        let host = try Self.replayHost(strict: false)
        let summary = try await PluginRunner(
            store: SuggestionStore(dataDirectory: data), plugins: plugins, transport: transport, secrets: secrets,
            now: { Date(timeIntervalSince1970: 1_797_315_300) }, sleep: { _ in }, programs: host
        ).run("example-sh-api")
        #expect(summary.products == 3 && summary.complete && summary.requests == 2)
        #expect(transport.requests.allSatisfy { $0.headers["Authorization"] == "Bearer \(key)" })
        let written = try #require(host.processes.first).written.joined(separator: "\n")
        #expect(!written.contains(key) && written.contains("\"apiKey\":{\"secret\":true,\"set\":true}"))
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-sh-api")
        #expect(read.header?.terms.attribution == "Products from Example Shell API")
        #expect(read.products.map(\.itemID) == ["EX-SH-1", "EX-SH-2", "EX-SH-3"])
        try plugins.remove("example-sh-api")
    }
}
