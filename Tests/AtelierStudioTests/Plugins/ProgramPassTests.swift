import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A program's catalog read over several runs, a pass (decisions 1151 and 1154): its cursor kept between runs, its
/// products merged until the pass ends, and each product stamped by its own fetch.
/// The `read` lines a scripted program was given.
final class ReadLog: Sendable {
    private let lines = Mutex<[String]>([])
    func append(_ line: String) { lines.withLock { $0.append(line) } }
    var all: [String] { lines.withLock { $0 } }
}

@Suite("ProgramPass")
struct ProgramPassTests {
    typealias Fixture = ProgramFixture

    static func state(_ cursor: String) -> String { #"{"type":"state","id":1,"cursor":"\#(cursor)"}"# }

    /// A program that sends `products`, then `cursor` as its state when given, then `done`; it records each `read` line.
    static func script(
        products: [String], cursor: String?, complete: Bool, reads: ReadLog
    ) -> StandInProgramHost.Script {
        { index, line in
            switch index {
            case 0: return [.line(Fixture.hello)]
            case 1:
                reads.append(line)
                var lines = products.map { StandInProgramHost.Reply.line(Fixture.product($0)) }
                if let cursor { lines.append(.line(state(cursor))) }
                return lines + [.line(Fixture.done(count: products.count, complete: complete))]
            default: return []
            }
        }
    }

    static func catalog(_ rig: ProgramRig) throws -> CatalogReadResult {
        let file = try #require(SourceRegistry.newestCatalogFile(in: rig.store.sourceFolder("example-program")))
        return CatalogReader.read(try Data(contentsOf: file), expectedSource: "example-program")
    }

    @Test func aPassOverTwoRunsKeepsBothRunsProductsAndDropsTheOlderOnes() async throws {
        let reads = ReadLog()
        let first = StandInProgramHost(
            script: Self.script(products: ["OLD-1"], cursor: nil, complete: true, reads: reads))
        let rig = try await ProgramRig(host: first)
        defer { rig.clean() }
        let folder = rig.store.sourceFolder("example-program")
        // A complete pass before: OLD-1, which the next pass will not list.
        _ = try await rig.runner().run("example-program")
        let before = rig.clock.now

        // The next pass's first run reads EX-1 and stops partway.
        rig.clock.advance(86_400)
        let runOne = rig.clock.now
        let partial = StandInProgramHost(
            script: Self.script(products: ["EX-1"], cursor: "page=2", complete: false, reads: reads))
        let one = try await rig.runner(host: partial).run("example-program")
        #expect(!one.complete && one.products == 2)
        let saved = try #require(
            ProgramPassState.read(in: folder, treeSHA256: try rig.plugins.verify("example-program").record.treeSHA256))
        #expect(saved.cursor == "page=2" && saved.passStartedAt == runOne)
        var read = try Self.catalog(rig)
        #expect(read.header?.fetchedAt == before)
        #expect(read.header?.itemFetchTimes == ["EX-1": runOne])

        // The second run resumes and ends the pass.
        rig.clock.advance(86_400)
        let runTwo = rig.clock.now
        let last = StandInProgramHost(
            script: Self.script(products: ["EX-2"], cursor: nil, complete: true, reads: reads))
        let two = try await rig.runner(host: last).run("example-program")
        #expect(two.complete, "\(two.problems)")
        read = try Self.catalog(rig)
        #expect(read.header?.complete == true)
        #expect(Set(read.products.map(\.itemID)) == ["EX-1", "EX-2"])
        #expect(read.header?.fetchedAt == runOne && read.header?.itemFetchTimes == ["EX-2": runTwo])
        #expect(!ProgramPassState.exists(in: folder))

        let lines = reads.all
        #expect(lines.count == 3)
        #expect(lines[0].contains("\"state\":null") && lines[1].contains("\"state\":null"))
        #expect(lines[2].contains(#""state":{"cursor":"page=2"}"#))

        // Indexed, each product expires from its own fetch.
        let registry = SourceRegistry.loadInstalled(store: rig.store)
        _ = try CatalogIndexer.index("example-program", store: rig.store, registry: registry, now: runTwo)
        let entries = try rig.store.products().flatMap(\.sources).filter { $0.source == "example-program" }
        let days = Double(rig.manifest.terms.refreshDays ?? 0) * 86_400
        #expect(entries.first { $0.itemID == "EX-1" }?.expiresAt == runOne.addingTimeInterval(days))
        #expect(entries.first { $0.itemID == "EX-2" }?.expiresAt == runTwo.addingTimeInterval(days))
        #expect(!entries.contains { $0.itemID == "OLD-1" })
    }

    @Test func aRunWithNoStateLeavesTheKeptOneAndACopyChangeForgetsIt() async throws {
        let reads = ReadLog()
        let host = StandInProgramHost(
            script: Self.script(products: ["EX-1"], cursor: "c1", complete: false, reads: reads))
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        let folder = rig.store.sourceFolder("example-program")
        _ = try await rig.runner().run("example-program")
        let hash = try rig.plugins.verify("example-program").record.treeSHA256
        #expect(ProgramPassState.read(in: folder, treeSHA256: hash)?.cursor == "c1")

        rig.clock.advance(60)
        let quiet = StandInProgramHost(
            script: Self.script(products: ["EX-2"], cursor: nil, complete: false, reads: reads))
        _ = try await rig.runner(host: quiet).run("example-program")
        #expect(ProgramPassState.read(in: folder, treeSHA256: hash)?.cursor == "c1")

        // A state written by another copy is not handed back.
        #expect(ProgramPassState.read(in: folder, treeSHA256: String(repeating: "0", count: 64)) == nil)
        // An oversized file is ignored.
        try Data(repeating: 0x20, count: PluginCeilings.programStateFileBytes + 1).write(
            to: folder.appending(path: ProgramPassState.fileName))
        #expect(ProgramPassState.read(in: folder, treeSHA256: hash) == nil)
    }

    @Test func termsThatStopProductsBeingKeptClearThePass() async throws {
        let reads = ReadLog()
        let host = StandInProgramHost(
            script: Self.script(products: ["EX-1"], cursor: "c1", complete: false, reads: reads))
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        _ = try await rig.runner().run("example-program")
        let folder = rig.store.sourceFolder("example-program")
        #expect(ProgramPassState.exists(in: folder))
        try rig.plugins.updateTrust {
            $0.plugins["example-program"]?.tightenings = TermsTightenings(storeProducts: false)
        }
        _ = StoredTerms.enforce("example-program", suggestions: rig.store, now: rig.clock.now)
        #expect(!ProgramPassState.exists(in: folder))
    }

    @Test func aProgramMidPassIsDueAndOneWithNoFeedAddressCannotRun() async throws {
        let reads = ReadLog()
        let host = StandInProgramHost(
            script: Self.script(products: ["EX-1"], cursor: "c1", complete: false, reads: reads))
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        _ = try await rig.runner().run("example-program")
        let summary = try #require(
            try PluginSummary.read(store: rig.plugins, suggestions: rig.store, secrets: rig.secrets, now: rig.clock.now)
                .first)
        #expect(summary.midPass)
        #expect(PluginRefresh.verdict(summary, now: rig.clock.now, all: false) == .due("it is partway through a pass"))
        var bare = summary
        bare.lacksFeedAddress = true
        if case .cannot = PluginRefresh.verdict(bare, now: rig.clock.now, all: true) {
        } else {
            Issue.record("a program with no feed address was due")
        }
    }

    @Test func feedTermsWithNoFeedAddressRefuseTheRun() async throws {
        let reads = ReadLog()
        let host = StandInProgramHost(
            script: Self.script(products: ["EX-1"], cursor: nil, complete: true, reads: reads))
        let rig = try await ProgramRig(host: host, manifest: Fixture.manifest { $0.program?.feeds = [] })
        defer { rig.clean() }
        do {
            _ = try await rig.runner().run("example-program")
            Issue.record("ran with feed terms and no feed address")
        } catch {
            #expect(
                error
                    == .termsForbid(
                        "they allow only the source's feed, and the program names no feed address in program.feeds"))
        }
        #expect(host.launches.isEmpty)
    }

    @Test func aHeaderReadsOnlyLaterFetches() {
        let start = Date(timeIntervalSince1970: 1_797_315_300)
        let header = CatalogHeader(
            source: "example-program", termsVersion: "1", complete: true,
            terms: CatalogTerms(mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false, mayShowInApp: true),
            fetchedAt: start,
            laterFetches: [
                CatalogFetchGroup(fetchedAt: start.addingTimeInterval(60), itemIDs: ["A"]),
                CatalogFetchGroup(fetchedAt: start.addingTimeInterval(-60), itemIDs: ["B"]),
            ])
        #expect(header.itemFetchTimes == ["A": start.addingTimeInterval(60)])
        let stamp = SourceStamp(
            fetchedAt: start, refreshDays: 1, termsVersion: "1", itemFetchTimes: header.itemFetchTimes)
        #expect(stamp.expiresAt(of: "A") == start.addingTimeInterval(60 + 86_400))
        #expect(stamp.expiresAt(of: "B") == start.addingTimeInterval(86_400))
    }
}
