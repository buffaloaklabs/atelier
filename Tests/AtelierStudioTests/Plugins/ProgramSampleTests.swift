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

    /// The recorded read exchanges, by case.
    static let readCases = ["basic", "resume"]

    /// A host whose program replays the recorded check exchange, or the read exchange whose `read` line is the one the
    /// host sends (each case's settings and starting state make its line its own).
    static func replayHost(strict: Bool, log: StandInProgramHost.MismatchLog = .init()) throws -> StandInProgramHost {
        let reads = try readCases.map { name in
            let exchange = try text("tests/\(name)/exchange.jsonl")
            let hostLines = exchange.split(separator: "\n").filter { $0.hasPrefix(">") }
            let readLine =
                hostLines.count > 1 ? String(hostLines[1].dropFirst()).trimmingCharacters(in: .whitespaces) : ""
            return (readLine, StandInProgramHost.replaying(exchange, strict: strict, mismatches: log))
        }
        let check = StandInProgramHost.replaying(
            try text("tests/check.exchange.jsonl"), strict: strict, mismatches: log)
        return StandInProgramHost {
            let chosen = Mutex<StandInProgramHost.Script?>(nil)
            return { index, line in
                if index == 1 {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    let script =
                        line.contains("\"type\":\"check\"")
                        ? check : (reads.first { $0.0 == trimmed } ?? reads[0]).1
                    chosen.withLock { $0 = script }
                }
                return (chosen.withLock { $0 } ?? reads[0].1)(index, line)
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
        #expect(report.cases.map(\.name) == ["(check)", "basic", "resume"] && report.cases[1].products == 3)
        #expect(report.cases[1].compared && report.cases[1].difference == nil)
        // The resumed case starts at page 2 from its `state.json`, as a real run would from its kept cursor (1160).
        #expect(report.cases[2].products == 2 && report.cases[2].compared && report.cases[2].difference == nil)
    }

    @Test func theResumedCaseIsHandedItsCursorInTheRead() async throws {
        let log = StandInProgramHost.MismatchLog()
        let host = try Self.replayHost(strict: true, log: log)
        _ = await PluginCheck.runProgram(folder: Self.folder, host: host, ownerTrusts: true)
        let reads = host.processes.compactMap { $0.written.count > 1 ? $0.written[1] : nil }
            .filter { $0.contains("\"type\":\"read\"") }
        #expect(reads.count == 2)
        #expect(reads.contains { $0.contains(#""state":null"#) })
        #expect(reads.contains { $0.contains(#""state":{"cursor":"page=2"}"#) })
        #expect(log.all.isEmpty, "\(log.all)")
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
