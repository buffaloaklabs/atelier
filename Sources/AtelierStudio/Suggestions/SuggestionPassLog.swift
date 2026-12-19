import AtelierCore
import Foundation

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
    /// The kind model asked about a product `kindModel` refused; nil when none was, and in a pass written before it
    /// existed (decision 1120).
    public var kindFallbackModel: String?
    public var promptHash: String
    public var startedAt: Date
    public var endedAt: Date?
    public var status: SuggestionPassStatus?
    public var products: Int
    public var judged: Int
    public var proposed: Int
    /// Of `proposed`, those the fallback kind model gave, and those the keyword table gave (decisions 1120 and 1121);
    /// nil in a pass written before they were counted.
    public var proposedByFallback: Int?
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

    /// The passes whose calls are not yet in the ledger: a pass that crashed before its summary.
    public static func unsummarized(in store: SuggestionStore) -> [SuggestionPassLog] {
        all(in: store).filter { log in
            guard let info = try? log.info() else { return false }
            return !info.summarized
        }
    }

    /// Marks the pass's calls as counted in the ledger.
    public func markSummarized() throws(SuggestionStoreError) {
        guard var info = try info() else { return }
        info.summarized = true
        try write(info)
    }
}
