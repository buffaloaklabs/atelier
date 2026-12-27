import AtelierCore
import AtelierDesigner
import Foundation

/// Which way a pass judges (decision 786).
public enum BakeoffArm: String, Codable, Sendable, CaseIterable {
    /// Arm 1: `pcc` with the photo, name, brand and bullets.
    case photoAndText = "photo-and-text"
    /// Arm 2: `pcc` with the text alone.
    case textOnly = "text-only"
    /// Arm 3: the on-device model with the text alone.
    case onDevice = "on-device"
    /// Arm 6: a Claude model through the subscription, with what arm 1 is given, since it judges when `pcc`'s daily
    /// calls run out (decision 1885).
    case claude = "claude"

    /// Whether the photo is attached.
    public var withPhoto: Bool { self == .photoAndText || self == .claude }

    /// The model the arm runs on, in words for a refusal.
    public var expectedModel: String {
        switch self {
        case .photoAndText, .textOnly: "pcc"
        case .onDevice: "on-device"
        case .claude: "a claude-code: model"
        }
    }

    /// Whether the arm runs on the model of this registry name.
    public func runs(on model: String) -> Bool {
        self == .claude ? model.hasPrefix("claude-code:") : model == expectedModel
    }
}

/// Which products a pass judges.
public enum BakeoffSet: String, Codable, Sendable, CaseIterable {
    /// The labeled 240.
    case sample
    /// Up to 1,000 unlabeled listings, for the sustained run.
    case throughput
    /// The sample's first 40 by `labelOrder`, judged again a day later for consistency.
    case `repeat`
    /// The 120 the labeling page shows, by `labelOrder`, so the page can reveal the judge's best fit (decision 832).
    case labeling
    /// The top-up's products, `topup.json`, by `labelOrder`, so its page can reveal the judge's best fit (decision 856).
    case topup

    /// How many of the sample `repeat` judges.
    public static let repeatCount = 40
    /// How many of the sample `labeling` judges: the labeling page's products.
    public static let labelingCount = 120
}

/// One line of a run's `calls.jsonl`: a call's start, then its end (decision 786).
public struct BakeoffCall: Codable, Sendable, Equatable {
    public enum Phase: String, Codable, Sendable {
        case started, ended
    }

    /// The call's ID; its `started` and `ended` lines share it.
    public var id: UUID
    /// The invocation of `bakeoff judge` that made it.
    public var invocation: UUID
    public var phase: Phase
    public var itemID: String
    public var arm: BakeoffArm
    public var model: String
    public var concurrency: Int
    public var startedAt: Date
    public var endedAt: Date?
    public var latencySeconds: Double?
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// The failure's kind; nil for a judgment, and on a `started` line.
    public var errorKind: JudgeErrorKind?

    public init(
        id: UUID, invocation: UUID, phase: Phase, itemID: String, arm: BakeoffArm, model: String, concurrency: Int,
        startedAt: Date, endedAt: Date? = nil, latencySeconds: Double? = nil, inputTokens: Int? = nil,
        outputTokens: Int? = nil, errorKind: JudgeErrorKind? = nil
    ) {
        self.id = id
        self.invocation = invocation
        self.phase = phase
        self.itemID = itemID
        self.arm = arm
        self.model = model
        self.concurrency = concurrency
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.latencySeconds = latencySeconds
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.errorKind = errorKind
    }
}

/// One line of a run's `judgments.jsonl`: a product's judgment and what it was judged with.
public struct BakeoffJudgmentLine: Codable, Sendable, Equatable {
    public var itemID: String
    public var judgment: StyleJudgment
    public var promptVersion: Int
    public var promptHash: String
    /// Each profile's `version`, by ID.
    public var profileVersions: [String: Int]
    /// The photo's SHA-256, when one was attached.
    public var photoSHA256: String?
    public var model: String
    public var date: Date

    public init(
        itemID: String, judgment: StyleJudgment, promptVersion: Int, promptHash: String, profileVersions: [String: Int],
        photoSHA256: String?, model: String, date: Date
    ) {
        self.itemID = itemID
        self.judgment = judgment
        self.promptVersion = promptVersion
        self.promptHash = promptHash
        self.profileVersions = profileVersions
        self.photoSHA256 = photoSHA256
        self.model = model
        self.date = date
    }
}

/// A run's `run.json`: what it judges with, and which invocations' calls the ledger already counts.
public struct BakeoffRunInfo: Codable, Sendable, Equatable {
    public var arm: BakeoffArm
    public var model: String
    public var set: BakeoffSet
    public var concurrency: Int
    public var promptHash: String
    /// The judge's prompt version (decision 855); nil in a run written before versions were chosen, which judged
    /// under version 1.
    public var promptVersion: Int?
    /// The invocations whose calls are in the ledger.
    public var summarizedInvocations: [UUID]
    /// When an invocation ended with every product of its set judged or refused as an answer failure.
    public var finishedAt: Date?

    public init(
        arm: BakeoffArm, model: String, set: BakeoffSet, concurrency: Int, promptHash: String,
        promptVersion: Int? = nil, summarizedInvocations: [UUID] = [], finishedAt: Date? = nil
    ) {
        self.arm = arm
        self.model = model
        self.set = set
        self.concurrency = concurrency
        self.promptHash = promptHash
        self.promptVersion = promptVersion
        self.summarizedInvocations = summarizedInvocations
        self.finishedAt = finishedAt
    }
}

extension BakeoffRunInfo {
    /// The prompt version the run judged under: version 1 when the run predates the choice.
    public var judgedPromptVersion: Int { promptVersion ?? 1 }
}

/// A run's files, `runs/<name>/`: `calls.jsonl` and `judgments.jsonl` appended a line at a time, and `run.json`.
public actor BakeoffCallLog {
    public nonisolated let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public nonisolated var callsURL: URL { folder.appending(path: "calls.jsonl") }
    public nonisolated var judgmentsURL: URL { folder.appending(path: "judgments.jsonl") }
    public nonisolated var infoURL: URL { folder.appending(path: "run.json") }

    private static let lineEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = ContractCoding.encoder.dateEncodingStrategy
        return encoder
    }()

    public func append(_ call: BakeoffCall) throws { try append(line: Self.lineEncoder.encode(call), to: callsURL) }

    public func append(_ judgment: BakeoffJudgmentLine) throws {
        try append(line: Self.lineEncoder.encode(judgment), to: judgmentsURL)
    }

    /// Appends `line` and a newline in one write. A last line cut short by a crash is truncated away first, so the
    /// new line never joins it.
    private func append(line: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data("\n".utf8) {
                try handle.seek(toOffset: 0)
                let data = try handle.readToEnd() ?? Data()
                let keep = data.lastIndex(of: UInt8(ascii: "\n")).map { UInt64($0 - data.startIndex) + 1 } ?? 0
                try handle.truncate(atOffset: keep)
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line + Data("\n".utf8))
    }

    /// Holds an exclusive lock on the run's `.lock` file until the returned descriptor is closed; nil when another
    /// invocation holds it.
    public nonisolated func lock() throws -> Int32? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.appending(path: ".lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    public nonisolated func calls() throws -> [BakeoffCall] { try Self.lines(callsURL) }
    public nonisolated func judgments() throws -> [BakeoffJudgmentLine] { try Self.lines(judgmentsURL) }

    public nonisolated func info() throws -> BakeoffRunInfo? {
        guard FileManager.default.fileExists(atPath: infoURL.path) else { return nil }
        return try ContractCoding.decoder.decode(BakeoffRunInfo.self, from: Data(contentsOf: infoURL))
    }

    public func write(_ info: BakeoffRunInfo) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(info).write(to: infoURL, options: .atomic)
    }

    /// Every complete line of a JSONL file, decoded; a last line cut short by a crash is skipped.
    static func lines<Line: Decodable>(_ url: URL) throws -> [Line] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if data.last != UInt8(ascii: "\n"), !lines.isEmpty { lines.removeLast() }
        return try lines.map { try ContractCoding.decoder.decode(Line.self, from: Data($0)) }
    }
}
