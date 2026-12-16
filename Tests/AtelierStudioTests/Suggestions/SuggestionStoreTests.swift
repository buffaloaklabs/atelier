import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The suggestion index's files (decision 868), in a temporary data directory.
struct SuggestionStoreTests {
    static func judgment(_ productID: String, verdict: StyleVerdict = .typical) -> SuggestionJudgmentLine {
        SuggestionJudgmentLine(
            productID: productID,
            judgment: StyleJudgment(
                verdicts: ["japandi": verdict], kind: .sofa, notFurniture: false, materials: ["oak"],
                visualWeight: .light, legs: .exposed, ornament: .none, droppedMaterials: 0),
            model: "stand-in", promptVersion: 2, promptHash: "hash", profileVersions: ["japandi": 1],
            photoSHA256: nil, date: Date(timeIntervalSince1970: 1_797_000_000))
    }

    /// A stand-in's judgment is current only for a stand-in's pass; a real model's pass judges the product again
    /// (decision 934).
    @Test func aStandInsJudgmentIsNotARealModelsToSkip() {
        var line = Self.judgment("p1")
        #expect(line.model == SuggestionJudgmentLine.standInModel)
        #expect(line.isCurrent(promptHash: "hash", judgedBy: "stand-in"))
        #expect(!line.isCurrent(promptHash: "hash", judgedBy: "pcc"))
        #expect(!line.isCurrent(promptHash: "other", judgedBy: "stand-in"))
        line.model = "pcc"
        #expect(line.isCurrent(promptHash: "hash", judgedBy: "pcc"))
        #expect(line.isCurrent(promptHash: "hash", judgedBy: "on-device"))
    }

    @Test func productsRoundTrip() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(!store.hasIndex)
        #expect(try store.products().isEmpty)
        let products = SuggestionNormalizer.normalize(
            [SuggestionNormalizerTests.record("A")], source: "made-up", into: [],
            seenAt: SuggestionNormalizerTests.seen)
        try store.write(products: products)
        #expect(store.hasIndex)
        #expect(try store.products() == products)
    }

    @Test func writeIsAtomic() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.write(products: [])
        let names = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        #expect(names == ["products.json"])
    }

    @Test func latestJudgmentWins() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1", verdict: .off))
        try store.appendJudgment(Self.judgment("p2"))
        try store.appendJudgment(Self.judgment("p1", verdict: .typical))
        let judgments = try store.judgments()
        #expect(judgments.count == 2)
        #expect(judgments["p1"]?.judgment.verdicts["japandi"] == .typical)
    }

    @Test func aLineCutShortIsDroppedBeforeTheNextAppend() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1"))
        let handle = try FileHandle(forWritingTo: store.judgmentsFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"productID\":\"cut".utf8))
        try handle.close()
        #expect(try store.judgments().count == 1)
        try store.appendJudgment(Self.judgment("p2"))
        #expect(try store.judgments().keys.sorted() == ["p1", "p2"])
    }

    @Test func aNewerJudgmentVersionIsRefused() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\":99,\"productID\":\"p1\"}\n".utf8).write(to: store.judgmentsFile)
        #expect(throws: SuggestionStoreError.newerVersion(path: store.judgmentsFile.path, version: 99)) {
            try store.judgments()
        }
    }
}
