import AtelierCore
import Foundation
import Synchronization

/// One line of a pass's `calls.jsonl`: a call's start, then its end (decision 869).
public struct SuggestionCallLine: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public enum Phase: String, Codable, Sendable { case started, ended }
    public enum Role: String, Codable, Sendable { case judge, kind }

    public var schemaVersion: Int
    /// The call's ID; its two lines share it.
    public var id: UUID
    public var phase: Phase
    public var productID: String
    public var role: Role
    public var model: String
    public var startedAt: Date
    public var endedAt: Date?
    public var latencySeconds: Double?
    /// The failure's kind; nil for a success, and on a `started` line.
    public var errorKind: JudgeErrorKind?
    /// The failure's message, redacted and cut to `maximumMessageLength`; nil for a success, on a `started` line and on
    /// a line written before it existed (decision 1110).
    public var errorMessage: String?

    public init(
        id: UUID, phase: Phase, productID: String, role: Role, model: String, startedAt: Date, endedAt: Date? = nil,
        latencySeconds: Double? = nil, errorKind: JudgeErrorKind? = nil, errorMessage: String? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.phase = phase
        self.productID = productID
        self.role = role
        self.model = model
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.latencySeconds = latencySeconds
        self.errorKind = errorKind
        self.errorMessage = errorMessage.flatMap(Self.cleaned)
    }

    public static let maximumMessageLength = 500

    /// A failure's message made safe to keep: whitespace collapsed, a key, token or secret read as a credential
    /// replaced with `[redacted]`, any long unbroken run of key-like characters too, and the whole cut to
    /// `maximumMessageLength` characters. nil when nothing is left.
    public static func cleaned(_ message: String) -> String? {
        var text = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let patterns = [
            #"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#,
            #"(?i)\b(api[_-]?key|access[_-]?token|auth[a-z_-]*|token|secret|password|key)\b["']?\s*[:=]\s*["']?[^\s"',;&]+"#,
            #"\b(sk|pk|key|tok|ghp|gho|xox[a-z])[-_][A-Za-z0-9_-]{8,}"#,
            #"[A-Za-z0-9_+/=-]{32,}"#,
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "[redacted]", options: .regularExpression)
        }
        text = String(text.prefix(maximumMessageLength))
        return text.isEmpty ? nil : text
    }
}

/// How a pass ended.
public enum SuggestionPassStatus: String, Codable, Sendable {
    case finished, stoppedAtLimit, throttled, interrupted
}

/// A pass's `pass.json`: what it ran with, how it ended, its counts and failures, and whether its calls are in the
/// ledger.
public struct SuggestionPassInfo: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var source: String
    public var judgeModel: String
    public var kindModel: String?
    /// The kind models asked in turn about a product `kindModel` refused; nil when none was, and in a pass written
    /// before they existed (decision 1120). A pass that wrote one model as the string `kindFallbackModel` reads as a
    /// list of it.
    public var kindFallbackModels: [String]?
    /// The judges asked once `judgeModel` reaches its usage limit, or about a product it refused; nil when none was, and
    /// in a pass written before they existed (decision 1180).
    public var judgeFallbackModels: [String]?
    public var promptHash: String
    public var startedAt: Date
    public var endedAt: Date?
    public var status: SuggestionPassStatus?
    public var products: Int
    public var judged: Int
    /// Of `judged`, those each judge made, by model name; nil when none was judged, and in a pass written before it was
    /// counted (decision 1180).
    public var judgedBy: [String: Int]?
    /// Products given the judgment of another that shows the same photo, with no call; nil when none was, and in a pass
    /// written before they were counted (decision 2143).
    public var shared: Int?
    /// The models that reached their usage limit and were passed over for the next in their chain, in order; nil when
    /// none did (decision 1180).
    public var limitReached: [String]?
    public var proposed: Int
    /// Of `proposed`, those each fallback kind model gave by its name, and those the keyword table gave (decisions
    /// 1120 and 1121); nil when none did, and in a pass written before they were counted.
    public var proposedByFallback: [String: Int]?
    public var proposedByKeywords: Int?
    public var photosFailed: Int
    /// Each product whose last call failed, with the failure's kind.
    public var failures: [String: JudgeErrorKind]
    /// The feed's rows that did not read.
    public var problems: [String]
    /// Whether the pass's calls are counted in the ledger.
    public var summarized: Bool

    public init(source: String, judgeModel: String, kindModel: String?, promptHash: String, startedAt: Date) {
        self.schemaVersion = Self.currentSchemaVersion
        self.source = source
        self.judgeModel = judgeModel
        self.kindModel = kindModel
        self.promptHash = promptHash
        self.startedAt = startedAt
        self.products = 0
        self.judged = 0
        self.proposed = 0
        self.photosFailed = 0
        self.failures = [:]
        self.problems = []
        self.summarized = false
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, source, judgeModel, kindModel, kindFallbackModels, judgeFallbackModels, promptHash
        case startedAt, endedAt, status, products, judged, judgedBy, shared, limitReached, proposed, proposedByFallback,
            proposedByKeywords, photosFailed, failures, problems
        case summarized
        /// The one fallback model a pass wrote before the chain (decision 1120); read, never written.
        case kindFallbackModel
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        source = try container.decode(String.self, forKey: .source)
        judgeModel = try container.decode(String.self, forKey: .judgeModel)
        kindModel = try container.decodeIfPresent(String.self, forKey: .kindModel)
        kindFallbackModels =
            try container.decodeIfPresent([String].self, forKey: .kindFallbackModels)
            ?? container.decodeIfPresent(String.self, forKey: .kindFallbackModel).map { [$0] }
        judgeFallbackModels = try container.decodeIfPresent([String].self, forKey: .judgeFallbackModels)
        promptHash = try container.decode(String.self, forKey: .promptHash)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        status = try container.decodeIfPresent(SuggestionPassStatus.self, forKey: .status)
        products = try container.decode(Int.self, forKey: .products)
        judged = try container.decode(Int.self, forKey: .judged)
        judgedBy = try container.decodeIfPresent([String: Int].self, forKey: .judgedBy)
        shared = try container.decodeIfPresent(Int.self, forKey: .shared)
        limitReached = try container.decodeIfPresent([String].self, forKey: .limitReached)
        proposed = try container.decode(Int.self, forKey: .proposed)
        proposedByFallback = try container.decodeIfPresent([String: Int].self, forKey: .proposedByFallback)
        proposedByKeywords = try container.decodeIfPresent(Int.self, forKey: .proposedByKeywords)
        photosFailed = try container.decode(Int.self, forKey: .photosFailed)
        failures = try container.decode([String: JudgeErrorKind].self, forKey: .failures)
        problems = try container.decode([String].self, forKey: .problems)
        summarized = try container.decode(Bool.self, forKey: .summarized)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(source, forKey: .source)
        try container.encode(judgeModel, forKey: .judgeModel)
        try container.encodeIfPresent(kindModel, forKey: .kindModel)
        try container.encodeIfPresent(kindFallbackModels, forKey: .kindFallbackModels)
        try container.encodeIfPresent(judgeFallbackModels, forKey: .judgeFallbackModels)
        try container.encode(promptHash, forKey: .promptHash)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encodeIfPresent(endedAt, forKey: .endedAt)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encode(products, forKey: .products)
        try container.encode(judged, forKey: .judged)
        try container.encodeIfPresent(judgedBy, forKey: .judgedBy)
        try container.encodeIfPresent(shared, forKey: .shared)
        try container.encodeIfPresent(limitReached, forKey: .limitReached)
        try container.encode(proposed, forKey: .proposed)
        try container.encodeIfPresent(proposedByFallback, forKey: .proposedByFallback)
        try container.encodeIfPresent(proposedByKeywords, forKey: .proposedByKeywords)
        try container.encode(photosFailed, forKey: .photosFailed)
        try container.encode(failures, forKey: .failures)
        try container.encode(problems, forKey: .problems)
        try container.encode(summarized, forKey: .summarized)
    }
}

/// A model's calls in a pass, for the ledger's summary entry: calls started, and those that did not succeed (a call
/// with no `ended` line, cut short by a crash, counts as failed).
public struct SuggestionCallCount: Sendable, Equatable {
    public var model: String
    public var calls: Int
    public var failed: Int

    public init(model: String, calls: Int, failed: Int) {
        self.model = model
        self.calls = calls
        self.failed = failed
    }
}

/// A running pass's lock on its folder, let go by `release()` or when it goes away.
public final class SuggestionPassHold: Sendable {
    private let descriptor: Mutex<Int32?>

    init(descriptor: Int32) { self.descriptor = Mutex(descriptor) }

    deinit { release() }

    public func release() {
        descriptor.withLock { held in
            if let held { close(held) }
            held = nil
        }
    }
}

/// One pass's folder, `passes/<yyyy-MM-dd>-<source>[-<n>]/`: `calls.jsonl` appended a line at a time and `pass.json`.
public struct SuggestionPassLog: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// A new pass's folder for `source` on `date`'s day, numbered when one of that day already exists.
    public static func create(in store: SuggestionStore, source: String, date: Date) throws(SuggestionStoreError)
        -> SuggestionPassLog
    {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let stem = String(format: "%04d-%02d-%02d-%@", day.year ?? 0, day.month ?? 0, day.day ?? 0, source)
        var name = stem
        var number = 2
        while FileManager.default.fileExists(atPath: store.passes.appending(path: name).path) {
            name = "\(stem)-\(number)"
            number += 1
        }
        let folder = store.passes.appending(path: name, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: folder.path, reason: error.localizedDescription)
        }
        return SuggestionPassLog(folder: folder)
    }

    public var callsFile: URL { folder.appending(path: "calls.jsonl") }
    public var infoFile: URL { folder.appending(path: "pass.json") }

    /// The lock a pass holds while it runs, so another process never takes it for one that crashed (decision 1419).
    var lockFile: URL { folder.appending(path: ".lock") }

    /// The pass marked as running until what this returns is released, or its process ends.
    public func hold() throws(SuggestionStoreError) -> SuggestionPassHold {
        // Closed in the CLIs a pass starts: one that outlived it would keep the pass held.
        let descriptor = open(lockFile.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: lockFile.path, reason: "could not open the lock") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw .unwritable(path: lockFile.path, reason: "the pass is already running")
        }
        return SuggestionPassHold(descriptor: descriptor)
    }

    /// Whether a process is running the pass now.
    var isHeld: Bool {
        let descriptor = open(lockFile.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    public func append(_ line: SuggestionCallLine) throws(SuggestionStoreError) {
        try JSONLines.append(line, to: callsFile)
    }

    public func calls() throws(SuggestionStoreError) -> [SuggestionCallLine] {
        try JSONLines.read(SuggestionCallLine.self, from: callsFile)
    }

    public func write(_ info: SuggestionPassInfo) throws(SuggestionStoreError) {
        do {
            try (ContractCoding.encoder.encode(info) + Data("\n".utf8)).write(to: infoFile, options: .atomic)
        } catch {
            throw .unwritable(path: infoFile.path, reason: error.localizedDescription)
        }
    }

    public func info() throws(SuggestionStoreError) -> SuggestionPassInfo? {
        guard FileManager.default.fileExists(atPath: infoFile.path) else { return nil }
        do {
            return try ContractCoding.decoder.decode(SuggestionPassInfo.self, from: Data(contentsOf: infoFile))
        } catch {
            throw .unreadable(path: infoFile.path, reason: error.localizedDescription)
        }
    }

    /// The pass's calls by model, in model order.
    public func callCounts() throws(SuggestionStoreError) -> [SuggestionCallCount] {
        var started: [UUID: String] = [:]
        var succeeded: Set<UUID> = []
        for line in try calls() {
            switch line.phase {
            case .started: started[line.id] = line.model
            case .ended: if line.errorKind == nil { succeeded.insert(line.id) }
            }
        }
        var counts: [String: SuggestionCallCount] = [:]
        for (id, model) in started {
            var count = counts[model] ?? SuggestionCallCount(model: model, calls: 0, failed: 0)
            count.calls += 1
            if !succeeded.contains(id) { count.failed += 1 }
            counts[model] = count
        }
        return counts.values.sorted { $0.model < $1.model }
    }

    /// The failed calls' messages by count over the pass, a call counted once by its last `ended` line (decision 1110).
    public func failureMessages() throws(SuggestionStoreError) -> [String: Int] {
        var counts: [String: Int] = [:]
        for line in try calls() where line.phase == .ended {
            if line.errorKind != nil, let message = line.errorMessage { counts[message, default: 0] += 1 }
        }
        return counts
    }

    /// The `limit` most common messages with their counts, ties by text.
    public static func topMessages(_ counts: [String: Int], limit: Int) -> [(message: String, count: Int)] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map { (message: $0.key, count: $0.value) }
    }

    /// Every pass in `store`, oldest first by name.
    public static func all(in store: SuggestionStore) -> [SuggestionPassLog] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.passes.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map {
            SuggestionPassLog(folder: store.passes.appending(path: $0, directoryHint: .isDirectory))
        }
    }

    /// The passes whose calls are not yet in the ledger: a pass that crashed before its summary, never
    /// one still running (decision 1419).
    public static func unsummarized(in store: SuggestionStore) -> [SuggestionPassLog] {
        all(in: store).filter { log in
            guard let info = try? log.info() else { return false }
            return !info.summarized && !log.isHeld
        }
    }

    /// Marks the pass's calls as counted in the ledger.
    public func markSummarized() throws(SuggestionStoreError) {
        guard var info = try info() else { return }
        info.summarized = true
        try write(info)
    }
}
