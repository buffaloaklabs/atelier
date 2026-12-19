import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A product the kind model refuses goes to each fallback kind model in turn, once each, and then to the keyword table
/// (decisions
/// 1120 and 1121): stand-in seams, no model, no network.
struct SuggestionKindFallbackTests {
    /// A made-up product whose category the table does not map, with its own name.
    static func record(_ itemID: String, name: String) -> FeedRecord {
        FeedRecord(
            source: "made-up", itemID: itemID, identifiers: [], name: name, maker: "Made-Up Maker",
            category: "Furniture > Statement Pieces",
            dimensionFields: FeedDimensions(width: nil, depth: nil, height: nil),
            description: "", price: Money(amount: 499, currency: "USD"), pageURL: "https://shop.example.com/\(itemID)",
            photoURLs: [], evidence: [:])
    }

    /// A proposer that records each product's name it is asked about and answers from `answer`.
    final class Proposer: Sendable {
        let modelName: String
        let asked = Mutex<[String]>([])
        let answer: @Sendable (String, Int) -> KindProposalOutcome

        init(_ modelName: String, answer: @escaping @Sendable (_ name: String, _ call: Int) -> KindProposalOutcome) {
            self.modelName = modelName
            self.answer = answer
        }

        var proposer: StandInKindProposer {
            StandInKindProposer(modelName: modelName) { name, _ in
                let call = self.asked.withLock { asked in
                    asked.append(name)
                    return asked.count
                }
                return self.answer(name, call)
            }
        }

        var names: [String] { asked.withLock { $0 } }
    }

    static let refusal = KindProposalOutcome(
        reading: nil, errorKind: .answer, errorMessage: "May contain sensitive content", refused: true)
    static func kind(_ kind: FurnitureKind) -> KindProposalOutcome {
        KindProposalOutcome(reading: .kind(kind), errorKind: nil)
    }

    static func run(
        _ records: [FeedRecord], proposer: Proposer, fallbacks: [Proposer],
        sleeps: SuggestionIndexPassTests.Sleeps =
            SuggestionIndexPassTests.Sleeps()
    ) async throws -> (SuggestionPassSummary, SuggestionPassLog, SuggestionStore) {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pass = SuggestionIndexPass(
            store: store, source: SuggestionIndexPassTests.TermsSource(keepsPhotos: false), records: records,
            judge: SuggestionIndexPassTests.Recorder().judge(), kindProposer: proposer.proposer,
            kindFallbacks: fallbacks.map(\.proposer), transport: nil, limit: nil, sleep: sleeps.sleep)
        let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Date())
        return (try await pass.run(log: log), log, store)
    }

    static func product(named name: String, in store: SuggestionStore) throws -> SuggestionProduct? {
        try store.products().first { $0.name == name }
    }

    @Test func aRefusalIsAnsweredByTheFallback() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in Self.kind(.armchair) }
        let (summary, log, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Statement Piece")], proposer: onDevice, fallbacks: [pcc])
        let product = try #require(try Self.product(named: "Made-Up Statement Piece", in: store))
        #expect(product.kind == .armchair)
        #expect(product.kindProposed)
        #expect(product.kindProposedBy == .model)
        #expect(onDevice.names == ["Made-Up Statement Piece"])
        #expect(pcc.names == ["Made-Up Statement Piece"])
        #expect(summary.proposed == 1)
        #expect(summary.proposedByFallback == [pcc.modelName: 1])
        #expect(summary.proposedByKeywords == 0)
        #expect(summary.failed == [.answer: 1])
        // The fallback's call is its own pair of lines under its own model, so the pass's ledger entry counts it.
        let kindLines = try log.calls().filter { $0.role == .kind && $0.phase == .ended }
        #expect(kindLines.map(\.model) == ["on-device", "pcc"])
        #expect(kindLines.map(\.errorKind) == [.answer, nil])
        let counts = try log.callCounts()
        #expect(counts.contains(SuggestionCallCount(model: "on-device", calls: 1, failed: 1)))
        #expect(counts.contains(SuggestionCallCount(model: "pcc", calls: 1, failed: 0)))
        let info = try #require(try log.info())
        #expect(info.kindFallbackModels == ["pcc"])
        #expect(info.proposedByFallback == ["pcc": 1])
        #expect(info.failures.isEmpty)
    }

    @Test func whenBothRefuseTheKeywordTableDecides() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in Self.refusal }
        let (summary, log, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Velvet Accent Chair")], proposer: onDevice, fallbacks: [pcc])
        let product = try #require(try Self.product(named: "Made-Up Velvet Accent Chair", in: store))
        #expect(product.kind == .armchair)
        #expect(product.kindProposed)
        #expect(product.kindProposedBy == .keywords)
        #expect(summary.proposedByKeywords == 1)
        #expect(summary.proposedByFallback.isEmpty)
        #expect(summary.failed == [.answer: 2])
        #expect(try log.info()?.proposedByKeywords == 1)
        // A keyword kind is furniture like any other, so the product is judged.
        #expect(summary.judged == 1)
    }

    @Test func withNoFallbackARefusalGoesStraightToTheKeywords() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let (summary, log, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Round Coffee Table")], proposer: onDevice, fallbacks: [])
        #expect(try Self.product(named: "Made-Up Round Coffee Table", in: store)?.kind == .coffeeTable)
        #expect(summary.proposedByKeywords == 1)
        #expect(try log.calls().filter { $0.role == .kind }.allSatisfy { $0.model == "on-device" })
        #expect(try log.info()?.kindFallbackModels == nil)
    }

    @Test func anAmbiguousNameIsLeftUnmapped() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in Self.refusal }
        let (summary, log, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Sofa Bed"), Self.record("A2", name: "Made-Up Statement Piece")],
            proposer: onDevice, fallbacks: [pcc])
        #expect(try Self.product(named: "Made-Up Sofa Bed", in: store)?.kindReading == .unmapped)
        #expect(try Self.product(named: "Made-Up Statement Piece", in: store)?.kindReading == .unmapped)
        #expect(summary.proposed == 0)
        #expect(summary.judged == 0)
        #expect(try log.info()?.failures.count == 2)
    }

    @Test func anInvalidWordIsNotARefusalAndAsksNoFallback() async throws {
        let onDevice = Proposer("on-device") { _, _ in
            KindProposalOutcome(
                reading: nil, errorKind: .answer,
                errorMessage: "The answer's kind is settee, which is not one of the "
                    + "listed words.")
        }
        let pcc = Proposer("pcc") { _, _ in Self.kind(.sofa) }
        let (summary, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Linen Sofa")], proposer: onDevice, fallbacks: [pcc])
        #expect(pcc.names.isEmpty)
        // Nor the keywords, though the name reads as a sofa: only a refusal goes on.
        #expect(try Self.product(named: "Made-Up Linen Sofa", in: store)?.kindReading == .unmapped)
        #expect(summary.proposed == 0)
    }

    @Test func theFirstFallbackRefusingTheSecondAnswers() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in Self.refusal }
        let claude = Proposer("claude-code:claude-sonnet-5-5") { _, _ in Self.kind(.bench) }
        let (summary, log, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Statement Piece")], proposer: onDevice, fallbacks: [pcc, claude])
        #expect(try Self.product(named: "Made-Up Statement Piece", in: store)?.kind == .bench)
        #expect([onDevice.names.count, pcc.names.count, claude.names.count] == [Int](repeating: 1, count: 3))
        #expect(summary.proposedByFallback == ["claude-code:claude-sonnet-5-5": 1])
        #expect(summary.proposedByKeywords == 0)
        let kindLines = try log.calls().filter { $0.role == .kind && $0.phase == .ended }
        #expect(kindLines.map(\.model) == ["on-device", "pcc", "claude-code:claude-sonnet-5-5"])
        let counts = try log.callCounts()
        #expect(counts.contains(SuggestionCallCount(model: "claude-code:claude-sonnet-5-5", calls: 1, failed: 0)))
        #expect(counts.contains(SuggestionCallCount(model: "pcc", calls: 1, failed: 1)))
        let info = try #require(try log.info())
        #expect(info.kindFallbackModels == ["pcc", "claude-code:claude-sonnet-5-5"])
        #expect(info.proposedByFallback == ["claude-code:claude-sonnet-5-5": 1])
    }

    @Test func theWholeChainRefusingLeavesItToTheKeywords() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in Self.refusal }
        let claude = Proposer("claude-code:claude-sonnet-5-5") { _, _ in Self.refusal }
        let (summary, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Wool Area Rug")], proposer: onDevice, fallbacks: [pcc, claude])
        let product = try #require(try Self.product(named: "Made-Up Wool Area Rug", in: store))
        #expect(product.kind == .rug)
        #expect(product.kindProposedBy == .keywords)
        #expect([onDevice.names.count, pcc.names.count, claude.names.count] == [Int](repeating: 1, count: 3))
        #expect(summary.proposedByKeywords == 1)
        #expect(summary.failed == [.answer: 3])
    }

    @Test func anInvalidWordFromAFallbackStopsTheChain() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in KindProposalOutcome(reading: nil, errorKind: .answer) }
        let claude = Proposer("claude-code:claude-sonnet-5-5") { _, _ in Self.kind(.bench) }
        let (summary, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Wool Area Rug")], proposer: onDevice, fallbacks: [pcc, claude])
        #expect(claude.names.isEmpty)
        #expect(try Self.product(named: "Made-Up Wool Area Rug", in: store)?.kindReading == .unmapped)
        #expect(summary.proposed == 0)
    }

    @Test func aPassWrittenWithOneFallbackStringReadsAsAList() throws {
        let json = """
            {"schemaVersion":1,"source":"made-up","judgeModel":"pcc","kindModel":"on-device",\
            "kindFallbackModel":"pcc","promptHash":"h","startedAt":"2026-12-18T10:00:00.000Z","products":1,\
            "judged":0,"proposed":0,"photosFailed":0,"failures":{},"problems":[],"summarized":false}
            """
        let info = try ContractCoding.decoder.decode(SuggestionPassInfo.self, from: Data(json.utf8))
        #expect(info.kindFallbackModels == ["pcc"])
        let written = String(decoding: try ContractCoding.encoder.encode(info), as: UTF8.self)
        #expect(written.contains("\"kindFallbackModels\""))
        #expect(!written.contains("\"kindFallbackModel\""))
    }

    @Test func aThrottledFallbackBacksOffAndAsksTheFallbackAgain() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, call in
            call <= 2 ? KindProposalOutcome(reading: nil, errorKind: .rateLimited) : Self.kind(.ottoman)
        }
        let sleeps = SuggestionIndexPassTests.Sleeps()
        let (summary, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Statement Piece")], proposer: onDevice, fallbacks: [pcc], sleeps: sleeps)
        #expect(sleeps.waits == [.seconds(60), .seconds(120)])
        // The model that refused is asked once; each retry goes to the fallback.
        #expect(onDevice.names.count == 1)
        #expect(pcc.names.count == 3)
        #expect(try Self.product(named: "Made-Up Statement Piece", in: store)?.kind == .ottoman)
        #expect(summary.proposedByFallback == [pcc.modelName: 1])
        #expect(summary.status == .finished)
    }

    @Test func aFallbackThrottledToTheCapStopsThePass() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let pcc = Proposer("pcc") { _, _ in KindProposalOutcome(reading: nil, errorKind: .quotaLimitReached) }
        let (summary, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Accent Chair")], proposer: onDevice, fallbacks: [pcc])
        #expect(summary.status == .throttled)
        // A throttle is not a refusal: the keywords never read the product, and the next pass asks again.
        #expect(try Self.product(named: "Made-Up Accent Chair", in: store)?.kindReading == .unmapped)
        #expect(onDevice.names.count == 1)
    }

    @Test func aKeywordKindIsClearedWhenTheTableLaterMapsTheCategory() async throws {
        let onDevice = Proposer("on-device") { _, _ in Self.refusal }
        let (_, _, store) = try await Self.run(
            [Self.record("A1", name: "Made-Up Accent Chair")], proposer: onDevice, fallbacks: [])
        var record = Self.record("A1", name: "Made-Up Accent Chair")
        record.category = "Furniture > Living Room > Sofas"
        let products = SuggestionNormalizer.normalize(
            [record], source: "made-up", into: try store.products(), seenAt: Date(), complete: true, stamp: nil)
        let product = try #require(products.first)
        #expect(product.kind == .sofa)
        #expect(!product.kindProposed)
        #expect(product.kindProposedBy == nil)
    }

    @Test func aProductWrittenBeforeTheOriginReadsAsAModelsProposal() throws {
        var product = SuggestionNormalizer.normalize(
            [Self.record("A1", name: "Made-Up Statement Piece")], source: "made-up", into: [], seenAt: Date(),
            complete: true, stamp: nil)[0]
        product = SuggestionNormalizer.proposing(.kind(.bench), for: product)
        #expect(product.kindProposedBy == .model)
        let data = try ContractCoding.encoder.encode(product)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["kindProposedBy"] = nil
        let older = try ContractCoding.decoder.decode(
            SuggestionProduct.self, from: try JSONSerialization.data(withJSONObject: json))
        #expect(older.kindProposed)
        #expect(older.kindProposedBy == nil)
    }
}

/// Where a kind came from is recorded and counted, never read by what measures, matches or prompts (decision 1121):
/// only the pass that records it, the normalizer that clears it, the product that holds it and the CLI's counts name
/// it.
struct SuggestionKindOriginGuardTests {
    @Test func onlyTheRecordersAndTheCountsNameTheOrigin() throws {
        let allowed: Set<String> = [
            "SuggestionIndexPass.swift", "SuggestionNormalizer.swift", "SuggestionProduct.swift",
            "SuggestionsIndexCommand.swift",
        ]
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(
            at: repoRoot.appending(path: "Sources"), includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", !allowed.contains(url.lastPathComponent) else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in ["kindProposedBy", "SuggestionKindOrigin"] where text.contains(name) {
                found.append("\(url.lastPathComponent): \(name)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}

/// The keyword table (decision 1121): whole words, the longest phrase first, one kind or none.
struct SuggestionKindKeywordsTests {
    @Test(arguments: [
        ("Made-Up Linen Sofa", FurnitureKind.sofa), ("Made-Up Modular Sectional", .sectional),
        ("Made-Up Love Seat", .loveseat), ("Made-Up Velvet Accent Chair", .armchair),
        ("Made-Up Lounge Chair", .armchair), ("Made-Up Woven Pouf", .ottoman), ("Made-Up Entry Bench", .bench),
        ("Made-Up Oak Coffee Table", .coffeeTable), ("Made-Up End Table", .sideTable),
        ("Made-Up Sofa Table", .consoleTable), ("Made-Up Console Table", .consoleTable),
        ("Made-Up Night Stand", .nightstand), ("Made-Up Six-Drawer Dresser", .dresser),
        ("Made-Up Ladder Bookshelf", .bookshelf), ("Made-Up Jute Area Rug", .rug),
        ("Made-Up Arc Floor Lamp", .floorLamp),
        ("Made-Up Ceramic Table Lamp", .tableLamp), ("Made-Up Brass Sconce", .wallLamp),
        ("Made-Up Globe Pendant", .ceilingLight), ("Made-Up Crystal Chandelier", .ceilingLight),
        ("Made-Up Platform Bed, Queen", .bed), ("Made-Up Writing Desk", .desk),
        ("Made-Up Ergonomic Office Chair", .deskChair), ("Made-Up Extending Dining Table", .diningTable),
        ("Made-Up Bentwood Dining Chair", .diningChair), ("Made-Up TV Stand", .tvStand),
    ])
    func aClearPhraseNamesItsKind(name: String, kind: FurnitureKind) {
        #expect(SuggestionKindKeywords.kind(name: name, category: nil) == kind)
    }

    @Test(arguments: [
        "Made-Up Sofa Bed", "Made-Up Accent Chair with Ottoman", "Made-Up Statement Piece", "Made-Up Table",
        "Made-Up Chair", "Made-Up Bar Stool", "Made-Up Sofabed", "Made-Up Bedroom Set",
    ])
    func noneOrSeveralKindsIsNoKind(name: String) {
        #expect(SuggestionKindKeywords.kind(name: name, category: nil) == nil)
    }

    @Test func theCategoryIsReadToo() {
        #expect(SuggestionKindKeywords.kind(name: "Made-Up Aurora", category: "Lighting > Pendants") == .ceilingLight)
        #expect(SuggestionKindKeywords.kind(name: "Made-Up Aurora Sofa", category: "Lighting > Pendants") == nil)
        #expect(SuggestionKindKeywords.kind(name: "Made-Up Aurora Sofa", category: "Living Room > Sofas") == .sofa)
    }

    @Test func noPhraseIsListedForTwoKinds() {
        var seen: [[String]: FurnitureKind] = [:]
        for (kind, phrases) in SuggestionKindKeywords.phrases {
            for phrase in phrases {
                let words = DatasetText.words(phrase)
                #expect(seen[words] == nil, "\(phrase) is listed twice")
                seen[words] = kind
            }
        }
    }
}
