import AtelierCore
import Foundation
import Synchronization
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

    /// A profile the judge was asked about and gave no verdict for is on record (decision 1594).
    @Test func aMissingPersonalVerdictIsOnRecord() {
        var line = Self.judgment("p1")
        #expect(line.unjudgedProfiles.isEmpty)
        line.profileVersions["owner"] = 2
        #expect(line.unjudgedProfiles == ["owner"])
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

    /// A line torn in the middle of the file (two writers once overwrote each other; decision 1350) is skipped and
    /// counted, and every whole line around it is read.
    @Test func aTornLineInTheMiddleIsSkippedAndCounted() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1"))
        let handle = try FileHandle(forWritingTo: store.judgmentsFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("ments\":[\"oak\"],\"visualWeight\":\"light\"}}\n".utf8))
        try handle.close()
        try store.appendJudgment(Self.judgment("p2"))
        let reading = try store.readJudgments()
        #expect(reading.latest.keys.sorted() == ["p1", "p2"])
        #expect(reading.skippedLines == [UnreadableLine(number: 2, reason: "not valid JSON")])
        #expect(try store.judgments().keys.sorted() == ["p1", "p2"])
    }

    /// A whole JSON line that is not a judgment is skipped and counted too.
    @Test func aLineThatDoesNotDecodeIsSkippedAndCounted() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\":1,\"productID\":\"p0\"}\n".utf8).write(to: store.judgmentsFile)
        try store.appendJudgment(Self.judgment("p1"))
        let reading = try store.readJudgments()
        #expect(reading.latest.keys.sorted() == ["p1"])
        #expect(reading.skippedLines == [UnreadableLine(number: 1, reason: "no 'judgment'")])
    }

    /// Each skipped line is told by its number, empty lines counted, and by a field of its own, never by what it holds
    /// (decision 1522).
    @Test func aSkippedLineSaysWhereAndWhyButNotWhatItHolds() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1"))
        let whole = try #require(
            try String(contentsOf: store.judgmentsFile, encoding: .utf8).split(separator: "\n").first)
        var fields = try #require(try JSONSerialization.jsonObject(with: Data(whole.utf8)) as? [String: Any])
        func line(_ change: (inout [String: Any]) -> Void) throws -> String {
            var changed = fields
            change(&changed)
            return String(decoding: try JSONSerialization.data(withJSONObject: changed), as: UTF8.self)
        }
        fields["productID"] = "made-up-secret"
        let lines = [
            String(whole), "", "[\"made-up-secret\"]", try line { $0["date"] = "made-up-secret" },
            try line { $0["profileVersions"] = ["made-up-secret": "made-up-secret"] }, try line { $0["model"] = nil },
            String(whole), "{\"productID\":\"made-up-secret",
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: store.judgmentsFile)
        #expect(
            try store.readJudgments().skippedLines == [
                UnreadableLine(number: 3, reason: "not a JSON object"),
                UnreadableLine(number: 4, reason: "a 'date' that can't be read"),
                UnreadableLine(number: 5, reason: "a 'profileVersions' that can't be read"),
                UnreadableLine(number: 6, reason: "no 'model'"),
                UnreadableLine(number: 8, reason: "not valid JSON"),
            ])
    }

    /// A newer version after a torn line is still refused: skipping never hides a newer build's file.
    @Test func aNewerVersionIsRefusedAfterATornLine() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data("torn\n{\"schemaVersion\":99,\"productID\":\"p1\"}\n".utf8).write(to: store.judgmentsFile)
        #expect(throws: SuggestionStoreError.newerVersion(path: store.judgmentsFile.path, version: 99)) {
            try store.readJudgments()
        }
    }

    /// Many writers appending at once, each through its own descriptor as two processes would, leave every line whole
    /// (decision 1350). Threads stand in for processes: `flock` locks an open file description, so two descriptors
    /// in one process exclude each other as two processes' do.
    @Test func concurrentAppendsLeaveEveryLineWhole() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let writers = 8
        let each = 40
        let failures = Mutex<[String]>([])
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for index in 0..<each {
                do {
                    try store.appendJudgment(Self.judgment("w\(writer)-\(index)"))
                } catch {
                    failures.withLock { $0.append("\(error)") }
                }
            }
        }
        #expect(failures.withLock { $0 }.isEmpty)
        let reading = try store.readJudgments()
        #expect(reading.skippedLines.isEmpty)
        #expect(reading.latest.count == writers * each)
    }

    /// An append waits for another writer's lock, and does not cut off that writer's line while it is unfinished
    /// (decision 1350).
    @Test func anAppendWaitsForAnotherWritersLine() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1"))
        let other = open(store.judgmentsFile.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        #expect(other >= 0)
        defer { close(other) }
        #expect(flock(other, LOCK_EX) == 0)
        var line = try JSONLines.compactEncoder.encode(Self.judgment("other"))
        line.append(0x0A)
        let half = line.count / 2
        _ = line.prefix(half).withUnsafeBytes { write(other, $0.baseAddress, $0.count) }
        let appending = Task { try await onItsOwnThread { try store.appendJudgment(Self.judgment("p2")) } }
        try await Task.sleep(for: .milliseconds(200))
        _ = line.dropFirst(half).withUnsafeBytes { write(other, $0.baseAddress, $0.count) }
        #expect(flock(other, LOCK_UN) == 0)
        try await appending.value
        let reading = try store.readJudgments()
        #expect(reading.skippedLines.isEmpty)
        #expect(reading.latest.keys.sorted() == ["other", "p1", "p2"])
    }

    /// An append waiting while the file is rewritten through a rename (`removeJudgments(of:)`) writes to the new file,
    /// not the one replaced (decision 1350).
    @Test func anAppendWaitingThroughARewriteLandsInTheNewFile() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.appendJudgment(Self.judgment("p1"))
        try store.appendJudgment(Self.judgment("gone"))
        let old = open(store.judgmentsFile.path, O_RDWR | O_CLOEXEC)
        #expect(old >= 0)
        defer { close(old) }
        #expect(flock(old, LOCK_EX) == 0)
        let appending = Task { try await onItsOwnThread { try store.appendJudgment(Self.judgment("p2")) } }
        try await Task.sleep(for: .milliseconds(200))
        var kept = try JSONLines.compactEncoder.encode(Self.judgment("p1"))
        kept.append(0x0A)
        try kept.write(to: store.judgmentsFile, options: .atomic)
        #expect(flock(old, LOCK_UN) == 0)
        try await appending.value
        #expect(try store.judgments().keys.sorted() == ["p1", "p2"])
    }

    /// `removeJudgments(of:)` drops only the named products' lines, and an append after it goes on as before.
    @Test func removeJudgmentsKeepsTheRestAndLaterAppends() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(try store.removeJudgments(of: ["p1"]) == 0)
        try store.appendJudgment(Self.judgment("p1"))
        try store.appendJudgment(Self.judgment("p2"))
        #expect(try store.removeJudgments(of: ["p1"]) == 1)
        try store.appendJudgment(Self.judgment("p3"))
        #expect(try store.judgments().keys.sorted() == ["p2", "p3"])
    }
}
