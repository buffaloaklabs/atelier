import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// The indexing pass over stand-in seams and a stand-in transport (decision 869): no model, no network.
struct SuggestionIndexPassTests {
    static let judgment = StyleJudgment(
        verdicts: ["japandi": .typical], kind: .sofa, notFurniture: false, materials: ["oak"], visualWeight: .light,
        legs: .exposed, ornament: .none, droppedMaterials: 0)

    static func records() -> [FeedRecord] {
        [
            SuggestionNormalizerTests.record("S1"),
            SuggestionNormalizerTests.record("S2"),
            SuggestionNormalizerTests.record("P1", category: "Home Decor > Pillows"),
            SuggestionNormalizerTests.record("U1", category: "Furniture > Statement Seating"),
        ]
    }

    /// A judge that records each request and answers from `script` in turn, then succeeds.
    final class Recorder: Sendable {
        let requests = Mutex<[ProductJudgingRequest]>([])
        let script: Mutex<[JudgeErrorKind?]>
        init(_ script: [JudgeErrorKind?] = []) { self.script = Mutex(script) }

        func judge(hash: String = "hash-1") -> StandInProductJudge {
            StandInProductJudge(promptHash: hash, profileVersions: ["japandi": 1]) { request in
                self.requests.withLock { $0.append(request) }
                let next = self.script.withLock { $0.isEmpty ? nil : $0.removeFirst() }
                if let next { return ProductJudgingOutcome(judgment: nil, errorKind: next) }
                return ProductJudgingOutcome(judgment: SuggestionIndexPassTests.judgment, errorKind: nil)
            }
        }
    }

    static let sofaProposer = StandInKindProposer { _, _ in KindProposalOutcome(reading: .kind(.sofa), errorKind: nil) }

    final class Sleeps: Sendable {
        let durations = Mutex<[Duration]>([])
        var sleep: @Sendable (Duration) async throws -> Void {
            { duration in self.durations.withLock { $0.append(duration) } }
        }
        var waits: [Duration] { durations.withLock { $0 }.filter { $0 >= .seconds(60) } }
    }

    static func pass(
        _ store: SuggestionStore, judge: StandInProductJudge, proposer: (any KindProposing)? = sofaProposer,
        transport: (any HTTPTransport)? = nil, keepPhotos: Bool = false, limit: Int? = nil, sleeps: Sleeps = Sleeps()
    ) -> SuggestionIndexPass {
        SuggestionIndexPass(
            store: store, source: TermsSource(keepsPhotos: keepPhotos), records: records(), judge: judge,
            kindProposer: proposer, transport: transport, limit: limit, sleep: sleeps.sleep)
    }

    /// The made-up source with its photo term set, so the pass's keeping follows the source's terms (decision 874).
    struct TermsSource: SuggestionSource {
        var keepsPhotos: Bool
        var id: String { "made-up" }
        var fileExtensions: [String] { ["csv"] }
        var terms: SuggestionSourceTerms {
            SuggestionSourceTerms(
                mayStoreProducts: true, mayKeepPhotos: keepsPhotos, mayShowInApp: true, refreshDays: nil)
        }
        func read(_ data: Data) -> FeedReadResult { MadeUpFeedReader.read(data) }
    }

    static func run(_ pass: SuggestionIndexPass) async throws -> (SuggestionPassSummary, SuggestionPassLog) {
        let log = try SuggestionPassLog.create(in: pass.store, source: pass.source.id, date: Date())
        return (try await pass.run(log: log), log)
    }

    @Test func everyFurnitureProductIsJudgedOnce() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let recorder = Recorder()
        let (summary, log) = try await Self.run(Self.pass(store, judge: recorder.judge()))
        #expect(summary.status == .finished)
        #expect(summary.judged == 3)
        #expect(summary.proposed == 1)
        #expect(summary.remaining == 0)
        #expect(try store.judgments().count == 3)
        #expect(
            try log.callCounts() == [
                SuggestionCallCount(model: "stand-in", calls: 3, failed: 0),
                SuggestionCallCount(model: "stand-in-kinds", calls: 1, failed: 0),
            ])
        #expect(try log.info()?.status == .finished)
    }

    /// Another source's products wait for that source's own pass, which alone reaches their photos (decision 1417).
    @Test func aPassJudgesItsOwnSourcesProductsAlone() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        _ = try store.updateProducts { existing in
            SuggestionNormalizer.normalize(
                [SuggestionNormalizerTests.record("OTHER", source: "example-other")], source: "example-other",
                into: existing, seenAt: Date())
        }
        let recorder = Recorder()
        let (summary, _) = try await Self.run(Self.pass(store, judge: recorder.judge()))
        #expect(summary.judged == 3)
        #expect(summary.remaining == 0)
        let stored = try store.products().map { "\($0.name) \($0.sources.map(\.source))" }.sorted()
        #expect(stored.count == 5, "\(stored)")
    }

    @Test func retryingPhotosJudgesAgainOnlyWhatNowHasOne() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        _ = try await Self.run(Self.pass(store, judge: Recorder().judge()))
        let recorder = Recorder()
        let transport = StandInTransport(["https://img.example.com/S1.jpg": .body(Data("photo".utf8))])
        var pass = Self.pass(store, judge: recorder.judge(), transport: transport)
        _ = try await Self.run(pass)
        #expect(recorder.requests.withLock { $0.isEmpty })
        pass.retriesPhotos = true
        let (summary, _) = try await Self.run(pass)
        #expect(recorder.requests.withLock { $0.map(\.name) } == ["Made-Up S1"])
        #expect(summary.photosFailed == 2)
        #expect(try store.judgments().values.filter { $0.photoSHA256 != nil }.count == 1)
        // A product with its photo is not judged a third time.
        _ = try await Self.run(pass)
        #expect(recorder.requests.withLock { $0.count } == 1)
    }

    @Test func aJudgmentWithAPhotoIsKeptOverALaterOneOnText() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        func line(_ id: String, model: String, photo: String?, hash: String = "h", at seconds: Double) throws {
            try store.appendJudgment(
                SuggestionJudgmentLine(
                    productID: id, judgment: Self.judgment, model: model, promptVersion: 2, promptHash: hash,
                    profileVersions: [:],
                    photoSHA256: photo, date: Date(timeIntervalSince1970: seconds)))
        }
        try line("a", model: "example-judge", photo: "p1", at: 1)
        try line("a", model: "example-judge", photo: nil, at: 2)
        try line("b", model: "example-judge", photo: "p1", at: 1)
        try line("b", model: "example-judge", photo: "p2", at: 2)
        try line("c", model: "example-judge", photo: "p1", at: 1)
        try line("c", model: "example-judge", photo: nil, hash: "newer", at: 2)
        try line("d", model: SuggestionJudgmentLine.standInModel, photo: "p1", at: 1)
        try line("d", model: "example-judge", photo: nil, at: 2)
        let latest = try store.judgments()
        #expect(latest["a"]?.photoSHA256 == "p1")
        #expect(latest["b"]?.photoSHA256 == "p2")
        #expect(latest["c"]?.promptHash == "newer")
        #expect(latest["d"]?.model == "example-judge")
    }

    @Test func notFurnitureIsNeverJudged() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let recorder = Recorder()
        _ = try await Self.run(Self.pass(store, judge: recorder.judge()))
        let names = recorder.requests.withLock { $0.map(\.name) }
        #expect(!names.contains("Made-Up P1"))
    }

    @Test func unmappedGetsAProposedKind() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        _ = try await Self.run(Self.pass(store, judge: Recorder().judge()))
        let product = try #require(try store.products().first { $0.name == "Made-Up U1" })
        #expect(product.kind == .sofa)
        #expect(product.kindProposed)
    }

    @Test func withoutAProposerUnmappedIsLeftAlone() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (summary, _) = try await Self.run(Self.pass(store, judge: Recorder().judge(), proposer: nil))
        #expect(summary.judged == 2)
        #expect(try store.products().first { $0.name == "Made-Up U1" }?.kindReading == .unmapped)
    }

    @Test func resumeSkipsJudgedProducts() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        _ = try await Self.run(Self.pass(store, judge: Recorder().judge(), limit: 2))
        let second = Recorder()
        let (summary, _) = try await Self.run(Self.pass(store, judge: second.judge()))
        #expect(summary.judged == 2)
        #expect(second.requests.withLock { $0.count } == 2)
        #expect(try store.judgments().count == 3)
    }

    @Test func aChangedPromptHashJudgesAgain() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        _ = try await Self.run(Self.pass(store, judge: Recorder().judge()))
        let again = Recorder()
        let (summary, _) = try await Self.run(Self.pass(store, judge: again.judge(hash: "hash-2")))
        #expect(summary.judged == 3)
    }

    @Test func throttleBacksOffDoubling() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let sleeps = Sleeps()
        let recorder = Recorder([.rateLimited, .rateLimited, .quotaLimitReached])
        let (summary, _) = try await Self.run(Self.pass(store, judge: recorder.judge(), sleeps: sleeps))
        #expect(sleeps.waits == [.seconds(60), .seconds(120), .seconds(240)])
        #expect(summary.judged == 3)
        #expect(summary.status == .finished)
    }

    @Test func threeThrottlesAtTheCapStop() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let sleeps = Sleeps()
        let recorder = Recorder(Array(repeating: .rateLimited, count: 20))
        let (summary, _) = try await Self.run(Self.pass(store, judge: recorder.judge(), sleeps: sleeps))
        #expect(summary.status == .throttled)
        #expect(sleeps.waits == [60, 120, 240, 480, 960, 960].map { .seconds($0) })
        #expect(summary.judged == 0)
        #expect(summary.remaining == 3)
    }

    @Test func anAnswerFailureMovesOn() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (summary, log) = try await Self.run(Self.pass(store, judge: Recorder([.answer]).judge()))
        #expect(summary.judged == 2)
        #expect(summary.failed == [.answer: 1])
        #expect(summary.remaining == 1)
        #expect(try log.info()?.failures.values.contains(.answer) == true)
    }

    @Test func limitStopsThePass() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (summary, _) = try await Self.run(Self.pass(store, judge: Recorder().judge(), limit: 2))
        #expect(summary.status == .stoppedAtLimit)
        #expect(summary.calls == 2)
        #expect(store.hasIndex)
    }

    @Test func aHomePageInAPhotosPlaceIsNoPhoto() {
        #expect(SuggestionIndexPass.isWebPage(Data("<!doctype html><html></html>".utf8)))
        #expect(SuggestionIndexPass.isWebPage(Data("\u{FEFF}\r\n <html>".utf8)))
        #expect(!SuggestionIndexPass.isWebPage(Data([0xFF, 0xD8, 0xFF, 0xE0])))
        #expect(!SuggestionIndexPass.isWebPage(Data([0x89, 0x50, 0x4E, 0x47])))
        #expect(!SuggestionIndexPass.isWebPage(Data()))
    }

    @Test func photoIsDownloadedThroughTheTransportAndDeletedUnlessKept() async throws {
        for keep in [false, true] {
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            var stubs: [String: StandInTransport.Stub] = [:]
            for id in ["S1", "S2", "U1"] {
                stubs["https://img.example.com/\(id).jpg"] = .body(Data("photo \(id)".utf8))
            }
            let transport = StandInTransport(stubs)
            let recorder = Recorder()
            let sleeps = Sleeps()
            let (summary, _) = try await Self.run(
                Self.pass(store, judge: recorder.judge(), transport: transport, keepPhotos: keep, sleeps: sleeps))
            #expect(summary.photosFailed == 0)
            #expect(transport.requests.count == 3)
            #expect(recorder.requests.withLock { $0.allSatisfy { $0.photoFile != nil } })
            #expect(sleeps.durations.withLock { $0 } == [.seconds(1), .seconds(1)])
            let kept = (try? FileManager.default.contentsOfDirectory(atPath: store.photos.path)) ?? []
            #expect(kept.count == (keep ? 3 : 0))
            #expect(try store.judgments().values.allSatisfy { $0.photoSHA256 != nil })
        }
    }

    @Test func aMissingPhotoIsJudgedOnTextAndCounted() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let recorder = Recorder()
        let (summary, _) = try await Self.run(
            Self.pass(store, judge: recorder.judge(), transport: StandInTransport()))
        #expect(summary.photosFailed == 3)
        #expect(summary.judged == 3)
        #expect(recorder.requests.withLock { $0.allSatisfy { $0.photoFile == nil } })
    }

    @Test func aCrashedPassIsCountedOnce() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Date())
        try log.write(
            SuggestionPassInfo(
                source: "made-up", judgeModel: "pcc", kindModel: nil, promptHash: "h", startedAt: Date()))
        let id = UUID()
        try log.append(
            SuggestionCallLine(id: id, phase: .started, productID: "p", role: .judge, model: "pcc", startedAt: Date()))
        #expect(SuggestionPassLog.unsummarized(in: store).map(\.folder) == [log.folder])
        #expect(try log.callCounts() == [SuggestionCallCount(model: "pcc", calls: 1, failed: 1)])
        try log.markSummarized()
        #expect(SuggestionPassLog.unsummarized(in: store).isEmpty)
    }

    /// Decision 1419: another process's running pass is not one that crashed.
    @Test func aRunningPassIsNotTakenForACrashedOne() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Date())
        let hold = try log.hold()
        try log.write(
            SuggestionPassInfo(
                source: "made-up", judgeModel: "pcc", kindModel: nil, promptHash: "h", startedAt: Date()))
        #expect(SuggestionPassLog.unsummarized(in: store).isEmpty)
        #expect(throws: SuggestionStoreError.self) { try log.hold() }
        hold.release()
        #expect(SuggestionPassLog.unsummarized(in: store).map(\.folder) == [log.folder])
    }

    @Test func passFoldersAreNumberedWithinADay() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let first = try SuggestionPassLog.create(in: store, source: "made-up", date: date)
        let second = try SuggestionPassLog.create(in: store, source: "made-up", date: date)
        #expect(first.folder.lastPathComponent == "2026-12-11-made-up")
        #expect(second.folder.lastPathComponent == "2026-12-11-made-up-2")
    }

    @Test func anotherWritersChangesDuringAPassStandAndADroppedProductStaysDropped() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let dropped = SuggestionNormalizer.productID(source: "made-up", itemID: "U1")
        let renamed = SuggestionNormalizer.productID(source: "made-up", itemID: "S2")
        let flag = Mutex(false)
        let judge = StandInProductJudge(promptHash: "hash-1", profileVersions: ["japandi": 1]) { _ in
            if flag.withLock({
                let was = $0
                $0 = true
                return !was
            }) {
                // Another writer, while the pass is judging: renames one product, drops the one the pass proposed a kind
                // for and adds a new one.
                _ = try? store.updateProducts { products in
                    var next = products.filter { $0.id != dropped }
                    if let index = next.firstIndex(where: { $0.id == renamed }) {
                        next[index].name = "Renamed by another writer"
                    }
                    var added = SuggestionMatcherTests.product("added-meanwhile")
                    added.sources = [ProductSourceRef(source: "example-lamps", itemID: "A1")]
                    next.append(added)
                    return next
                }
            }
            return ProductJudgingOutcome(judgment: SuggestionIndexPassTests.judgment, errorKind: nil)
        }
        _ = try await Self.run(Self.pass(store, judge: judge))
        #expect(flag.withLock { $0 })
        let products = try store.products()
        #expect(products.contains { $0.id == "added-meanwhile" })
        #expect(products.contains { $0.name == "Renamed by another writer" })
        #expect(!products.contains { $0.id == dropped })
    }

    @Test func anOutOfDateCatalogsProductsAreJudged() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let recorder = Recorder()
        // Listed like any other, they are judged like any other (decision 1868): stamps long out of date (refresh after 1 day, fetched long ago).
        let stamp = SourceStamp(fetchedAt: Date(timeIntervalSince1970: 1_000_000), refreshDays: 1, termsVersion: "1")
        let pass = SuggestionIndexPass(
            store: store, source: TermsSource(keepsPhotos: false), records: Self.records(), stamp: stamp,
            judge: recorder.judge(), kindProposer: Self.sofaProposer, transport: nil, limit: nil, sleep: { _ in })
        let (summary, _) = try await Self.run(pass)
        #expect(summary.judged > 0 && summary.calls > 0)
        #expect(recorder.requests.withLock { !$0.isEmpty })
    }

    // MARK: Kinds kept as they are proposed (decision 1587)

    @Test func proposedKindsAreInTheIndexBeforeAnythingIsJudged() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let kinds = Mutex<[FurnitureKind?]>([])
        let judge = StandInProductJudge(promptHash: "hash-1", profileVersions: ["japandi": 1]) { _ in
            let kind = (try? store.products())?.first { $0.name == "Made-Up U1" }?.kind
            kinds.withLock { $0.append(kind) }
            return ProductJudgingOutcome(judgment: Self.judgment, errorKind: nil)
        }
        _ = try await Self.run(Self.pass(store, judge: judge))
        #expect(kinds.withLock { $0 } == [.sofa, .sofa, .sofa])
    }

    @Test func proposedKindsAreWrittenDuringALongRunOfThem() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let calls = Mutex(0)
        let kept = Mutex(0)
        let proposer = StandInKindProposer { _, _ in
            let call = calls.withLock {
                $0 += 1
                return $0
            }
            if call == 250 {
                let count = ((try? store.products()) ?? []).filter { $0.kind == .sofa }.count
                kept.withLock { $0 = count }
            }
            return KindProposalOutcome(reading: .kind(.sofa), errorKind: nil)
        }
        let records = (1...250).map {
            SuggestionNormalizerTests.record("U\($0)", category: "Furniture > Statement Seating")
        }
        let pass = SuggestionIndexPass(
            store: store, source: TermsSource(keepsPhotos: false), records: records, judge: Recorder().judge(),
            kindProposer: proposer, transport: nil, limit: 250, sleep: { _ in })
        let (summary, _) = try await Self.run(pass)
        #expect(summary.proposed == 250)
        #expect(kept.withLock { $0 } >= 200)
    }

    // MARK: A source removed or tightened during a pass (decision 1593)

    @Test(arguments: [true, false]) func aPassStopsWhenItsSourceIsRemovedOrTightened(removed: Bool) async throws {
        let id = "example-furniture"
        let store = try SourceRegistryTests.store([
            "\(id)/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: id)
        ])
        let source = try #require(SourceRegistry.loadInstalled(store: store).source(id: id))
        let asked = Mutex(0)
        let judge = StandInProductJudge(promptHash: "hash-1", profileVersions: ["japandi": 1]) { _ in
            let first = asked.withLock {
                $0 += 1
                return $0 == 1
            }
            if first {
                if removed {
                    _ = try? store.removeSource(id)
                } else {
                    let text = SourceRegistryTests.header(source: id)
                        .replacingOccurrences(of: "\"automatedAccess\":\"feed\"", with: "\"automatedAccess\":\"none\"")
                    try? Data(text.utf8).write(
                        to: store.sourceFolder(id).appending(path: "2026-12-01.catalog.jsonl"))
                }
            }
            return ProductJudgingOutcome(judgment: Self.judgment, errorKind: nil)
        }
        let transport = StandInTransport([
            "https://img.example.com/S1.jpg": .body(Data("one".utf8)),
            "https://img.example.com/S2.jpg": .body(Data("two".utf8)),
        ])
        let pass = SuggestionIndexPass(
            store: store, source: source,
            records: ["S1", "S2"].map { SuggestionNormalizerTests.record($0, source: id) }, judge: judge,
            kindProposer: nil, transport: transport, limit: nil, sleep: { _ in })
        let (summary, _) = try await Self.run(pass)
        #expect(asked.withLock { $0 } == 1 && transport.requests.count == 1)
        #expect(summary.status == .interrupted)
        #expect(try store.judgments().isEmpty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: store.photos.path)) ?? []).isEmpty)
    }
}
