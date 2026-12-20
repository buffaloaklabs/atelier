import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("ProgramCheck")
struct ProgramCheckTests {
    typealias Fixture = ProgramFixture

    /// A program plugin folder with one test case, `basic`.
    static func plugin(in parent: URL, expected: String? = nil) throws -> URL {
        var manifest = Fixture.manifest()
        manifest.settings = [PluginSetting(key: "storeID", label: "Store")]
        let folder = try writeMadeUpPlugin(
            in: parent, named: "example-program", manifest: manifest,
            extra: [
                "bin/plugin": "#!/bin/sh\n",
                "tests/basic/responses.jsonl":
                    #"{"url":"https://api.example.com/v1/items?store=123","status":200,"body":"{\"items\":[1]}"}"#
                    + "\n",
                "tests/basic/settings.json": #"{"storeID":"123"}"#,
            ])
        if let expected { try Data(expected.utf8).write(to: folder.appending(path: "tests/basic/expected.jsonl")) }
        return folder
    }

    /// The program of the case: it answers `check`, and for `read` fetches the items and sends one product.
    static func program(checkReply: String? = #"{"type":"check","id":1,"ok":true}"#) -> StandInProgramHost.Script {
        { index, line in
            switch index {
            case 0: return [.line(Fixture.hello)]
            case 1:
                if line.contains("\"type\":\"check\"") { return checkReply.map { [.line($0)] } ?? [] }
                return [
                    .line(
                        #"{"type":"fetch","id":"f1","method":"GET","url":"https://api.example.com/v1/items?store={storeID}"}"#
                    )
                ]
            case 2:
                guard line.contains("\"type\":\"response\"") else { return [] }
                return [.line(Fixture.product("EX-1")), .line(Fixture.done(count: 1, fetches: 1))]
            default: return []
            }
        }
    }

    static func expectedLine() throws -> String {
        let product = CatalogProduct(
            source: "example-program", itemID: "EX-1", name: "Example Harbor Sofa",
            pageURL: "https://shop.example.com/p/EX-1",
            offers: [CatalogOffer(amount: "1899.00", currency: "USD", seenAt: PluginCheck.checkDate)])
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(CatalogLine.product(product)), as: UTF8.self)
    }

    @Test func aCleanProgramChecksOverRecordedResponsesAndNeverTouchesTheNetwork() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent, expected: try Self.expectedLine() + "\n")
        let host = StandInProgramHost(script: Self.program())
        let report = await PluginCheck.runProgram(folder: folder, host: host, ownerTrusts: true)
        #expect(report.isClean, "\(report)")
        #expect(report.cases.map(\.name) == ["(check)", "basic"])
        #expect(report.cases[1].products == 1 && report.cases[1].compared && report.cases[1].difference == nil)
        #expect(host.launches.count == 2)
        let read = try #require(host.processes.last).written.dropFirst().first ?? ""
        #expect(read.contains("\"offline\":true") && read.contains("\"storeID\":\"123\""))
    }

    @Test func nothingRunsBeforeTheOwnersTrust() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent)
        let host = StandInProgramHost(script: Self.program())
        let report = await PluginCheck.runProgram(folder: folder, host: host, ownerTrusts: false)
        #expect(!report.isClean && report.cases.isEmpty && host.launches.isEmpty && host.signatureChecks.isEmpty)
        #expect(report.findings.contains { $0.message.contains("trust") })
    }

    @Test func aDifferenceFromExpectedNamesTheLine() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent, expected: "{}\n")
        let report = await PluginCheck.runProgram(
            folder: folder, host: StandInProgramHost(script: Self.program()), ownerTrusts: true)
        #expect(!report.isClean && report.cases[1].difference?.contains("line 1") == true)
    }

    @Test func aCheckThatIsNotReadyOrNotOfferedOrAProgramThatFails() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent, expected: try Self.expectedLine() + "\n")
        let notReady = await PluginCheck.runProgram(
            folder: folder,
            host: StandInProgramHost(
                script: Self.program(checkReply: #"{"type":"check","id":1,"ok":false,"message":"no key"}"#)),
            ownerTrusts: true)
        #expect(!notReady.isClean && notReady.cases[0].difference?.contains("no key") == true)
        let hello =
            #"{"type":"hello","protocol":1,"formatVersion":1,"id":"example-program","version":"0.3.0","capabilities":["read"]}"#
        let none = await PluginCheck.runProgram(
            folder: folder,
            host: StandInProgramHost { index, line in
                if index == 0 { return [.line(hello)] }
                return line.contains("\"type\":\"shutdown\"") ? [] : Self.program()(index, line)
            }, ownerTrusts: true)
        #expect(none.isClean && none.cases[0].problems.contains { $0.contains("offers no check") }, "\(none)")
        let crash = await PluginCheck.runProgram(
            folder: folder, host: StandInProgramHost { _, _ in [.line("garbage")] }, ownerTrusts: true)
        #expect(!crash.isClean && crash.cases.allSatisfy { $0.difference?.contains("failed") == true }, "\(crash)")
    }

    @Test func aBadManifestOrMissingFilesAreFindingsAndNothingRuns() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try writeMadeUpPlugin(in: parent, named: "example-program", manifest: Fixture.manifest())
        let host = StandInProgramHost(script: Self.program())
        let report = await PluginCheck.runProgram(folder: folder, host: host, ownerTrusts: true)
        #expect(
            report.findings.contains { $0.path == "/program/executable" } && !report.isClean && host.launches.isEmpty)
        let noSandbox = await PluginCheck.runProgram(
            folder: try Self.plugin(in: parent, expected: nil), host: StandInProgramHost(probe: .unavailable("no")),
            ownerTrusts: true)
        #expect(!noSandbox.isClean && noSandbox.cases.first?.difference?.contains("sandbox") == true)
    }

    @Test func writingFilesRecordsAnExchangeTheStandInReplaysToTheSameResult() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent)
        let first = await PluginCheck.runProgram(
            folder: folder, host: StandInProgramHost(script: Self.program()), ownerTrusts: true, writeFiles: true)
        #expect(first.isClean, "\(first)")
        let expected = try String(contentsOf: folder.appending(path: "tests/basic/expected.jsonl"), encoding: .utf8)
        #expect(expected == (try Self.expectedLine()) + "\n")
        let exchange = try String(contentsOf: folder.appending(path: "tests/basic/exchange.jsonl"), encoding: .utf8)
        #expect(
            exchange.hasPrefix("> {") && exchange.contains("\n< {\"type\":\"fetch\"")
                && exchange.contains("\"type\":\"response\""))
        let mismatches = StandInProgramHost.MismatchLog()
        let replay = await PluginCheck.runProgram(
            folder: folder,
            host: StandInProgramHost(script: StandInProgramHost.replaying(exchange, mismatches: mismatches)),
            ownerTrusts: true)
        // The recorded case replays; the (check) run has no recording, so its host lines differ and it is reported.
        #expect(replay.cases[1].difference == nil, "\(replay.cases[1])")
        #expect(mismatches.all.count >= 1)
    }

    /// A case's `state.json` is handed to the program as `read`'s `state`, as a real run's kept cursor is (decision 1160),
    /// and one that is not `{"cursor": "<text>"}` fails its case before the program runs.
    @Test func aCasesStateFileIsTheReadsStartingState() async throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try Self.plugin(in: parent)
        let state = folder.appending(path: "tests/basic/\(PluginCheck.stateFileName)")
        try Data(#"{"cursor": "page=2"}"#.utf8).write(to: state)
        let host = StandInProgramHost(script: Self.program())
        let report = await PluginCheck.runProgram(folder: folder, host: host, ownerTrusts: true)
        #expect(report.isClean, "\(report)")
        let read = try #require(host.processes.last?.written.dropFirst().first)
        #expect(read.contains(#""state":{"cursor":"page=2"}"#), "\(read)")

        for (bad, words) in [
            (#"{"cursor": 2}"#, "only a text"), (#"{"cursor": "a", "page": 2}"#, "only a text"),
            ("[]", "is not an object"), ("not json", "is not an object"),
            (
                #"{"cursor": "\#(String(repeating: "x", count: ProgramProtocol.maximumCursorBytes + 1))"}"#,
                "longer than"
            ),
        ] {
            try Data(bad.utf8).write(to: state)
            let refused = StandInProgramHost(script: Self.program())
            let result = await PluginCheck.runProgram(folder: folder, host: refused, ownerTrusts: true)
            let basic = try #require(result.cases.first { $0.name == "basic" })
            #expect(basic.difference?.contains(words) == true, "\(bad): \(basic)")
            // Only the (check) run started a program.
            #expect(refused.launches.count == 1)
        }
    }
}
