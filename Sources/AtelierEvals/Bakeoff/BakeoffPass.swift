import AtelierCore
import AtelierDesigner
import Foundation
import FoundationModels
import Synchronization

#if canImport(ImageIO)
    import CoreGraphics
    import ImageIO
#endif

/// How a pass ended.
public enum BakeoffPassStatus: String, Codable, Sendable {
    /// Every product of the set is judged, or refused as an answer failure.
    case finished
    /// `limit` calls were made.
    case stoppedAtLimit
    /// `maximumDuration` passed.
    case stoppedAtTime
    /// Three throttles in a row at the longest wait.
    case throttled
    /// Canceled, by Ctrl-C.
    case interrupted
    /// Products remain whose calls failed this time (a network drop, say); a later run retries them.
    case incomplete
}

/// What one invocation of a pass did.
public struct BakeoffPassSummary: Sendable, Equatable {
    public var calls: Int
    public var succeeded: Int
    public var failed: [JudgeErrorKind: Int]
    public var status: BakeoffPassStatus
    /// Products of the set still to judge.
    public var remaining: Int
    /// Products of a photo arm skipped without a call because their photo did not read.
    public var missingPhotos: Int = 0
}

public enum BakeoffPassError: Error, Equatable, CustomStringConvertible {
    /// The run exists with another arm, model or set.
    case mismatchedRun(name: String, existing: String)
    /// `repeat` needs a finished `sample` or `labeling` run of the same arm and prompt version.
    case noSampleRun(arm: BakeoffArm)
    /// `repeat` waits twenty hours after the `sample` run ended.
    case repeatTooSoon(until: Date)
    /// Another invocation holds the run.
    case runInUse(name: String)
    /// The run was judged under another prompt: a profile, the override or the personal profile changed.
    case changedPrompt(name: String)
    /// The run was judged under another version of the prompt.
    case changedPromptVersion(name: String, existing: Int, asked: Int)
    case unusable(path: String, reason: String)

    public var description: String {
        switch self {
        case .mismatchedRun(let name, let existing):
            "The run \(name) exists as \(existing); resume it with the same arm, model and set, or name another."
        case .noSampleRun(let arm):
            "The repeat needs a finished sample or labeling run of the \(arm.rawValue) arm first."
        case .repeatTooSoon(let until):
            "The repeat waits 20 hours after the sample run ended: until \(until.formatted(.iso8601))."
        case .runInUse(let name): "Another invocation is judging the run \(name); wait for it to end."
        case .changedPrompt(let name):
            "The run \(name) was judged under another prompt, since a profile changed; name a new run."
        case .changedPromptVersion(let name, let existing, let asked):
            "The run \(name) was judged under prompt version \(existing), not \(asked); resume it with "
                + "--prompt-version \(existing), or name a new run."
        case .unusable(let path, let reason): "\(path) cannot be used: \(reason)"
        }
    }
}

/// One resumable judging pass of the bake-off (decision 786): every product of a set judged once by one arm, at most
/// `concurrency` calls at once. Each call is a `started` and an `ended` line in the run's `calls.jsonl` and each
/// judgment a line in `judgments.jsonl`; the ledger gets one summary per invocation (`BudgetLedger.recordPass`), and a
/// crashed invocation's calls are summarized by the next. On a throttle it waits 60 s, doubling to 960 s, and stops
/// after three throttles in a row at 960 s; a later run with the same name resumes.
public struct BakeoffPass: Sendable {
    /// The longest wait after a throttle.
    public static let maximumBackoff: Duration = .seconds(960)
    /// The first wait after a throttle.
    public static let firstBackoff: Duration = .seconds(60)
    /// How long `repeat` waits after the `sample` run ended.
    public static let repeatDelay: TimeInterval = 20 * 3600

    public let folder: BakeoffFolder
    public let name: String
    public let arm: BakeoffArm
    public let set: BakeoffSet
    public let model: any LanguageModel
    public let modelName: String
    public let billing: Billing
    public let concurrency: Int
    public let profiles: [DesignProfile]
    /// The judge's prompt version (decision 855).
    public let promptVersion: Int
    public let ledger: BudgetLedger
    public let limit: Int?
    public let maximumDuration: Duration?
    public let sleep: @Sendable (Duration) async throws -> Void
    public let now: @Sendable () -> Date

    public init(
        folder: BakeoffFolder, name: String, arm: BakeoffArm, set: BakeoffSet, model: any LanguageModel,
        modelName: String, billing: Billing, concurrency: Int, profiles: [DesignProfile],
        promptVersion: Int = StyleJudgePrompt.version, ledger: BudgetLedger, limit: Int? = nil,
        maximumDuration: Duration? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.folder = folder
        self.name = name
        self.arm = arm
        self.set = set
        self.model = model
        self.modelName = modelName
        self.billing = billing
        self.concurrency = max(1, concurrency)
        self.profiles = profiles
        self.promptVersion = promptVersion
        self.ledger = ledger
        self.limit = limit
        self.maximumDuration = maximumDuration
        self.sleep = sleep
        self.now = now
    }

    public var log: BakeoffCallLog { BakeoffCallLog(folder: folder.run(named: name)) }

    /// The set's products, in the order judged.
    public func products() throws -> [BakeoffListing] {
        switch set {
        case .sample:
            return try BakeoffSample.load(folder).products.sorted { $0.labelOrder < $1.labelOrder }.map(\.listing)
        case .repeat:
            return try BakeoffSample.load(folder).products.sorted { $0.labelOrder < $1.labelOrder }
                .prefix(BakeoffSet.repeatCount).map(\.listing)
        case .labeling:
            return try BakeoffSample.load(folder).products.sorted { $0.labelOrder < $1.labelOrder }
                .prefix(BakeoffSet.labelingCount).map(\.listing)
        case .throughput:
            return try BakeoffSample.loadThroughput(folder)
        case .topup:
            return try BakeoffTopUp.load(folder).products.sorted { $0.labelOrder < $1.labelOrder }.map(\.listing)
        }
    }

    /// Runs the pass to its end, a limit, a throttle or a cancellation.
    public func run() async throws -> BakeoffPassSummary {
        let log = self.log
        let promptHash = StyleJudgePrompt.hash(profiles: profiles, version: promptVersion)
        let lock: Int32?
        do {
            lock = try log.lock()
        } catch {
            throw BakeoffPassError.unusable(path: log.folder.path, reason: String(describing: error))
        }
        guard let lock else { throw BakeoffPassError.runInUse(name: name) }
        defer { close(lock) }
        var info: BakeoffRunInfo
        do {
            if let existing = try log.info() {
                guard existing.arm == arm, existing.model == modelName, existing.set == set else {
                    throw BakeoffPassError.mismatchedRun(
                        name: name,
                        existing: "\(existing.arm.rawValue) on \(existing.model) over \(existing.set.rawValue)")
                }
                guard existing.judgedPromptVersion == promptVersion else {
                    throw BakeoffPassError.changedPromptVersion(
                        name: name, existing: existing.judgedPromptVersion, asked: promptVersion)
                }
                guard existing.promptHash == promptHash else { throw BakeoffPassError.changedPrompt(name: name) }
                info = existing
            } else {
                info = BakeoffRunInfo(
                    arm: arm, model: modelName, set: set, concurrency: concurrency, promptHash: promptHash,
                    promptVersion: promptVersion)
            }
        } catch let error as BakeoffPassError {
            throw error
        } catch {
            throw BakeoffPassError.unusable(path: log.infoURL.path, reason: String(describing: error))
        }
        if set == .repeat { try checkRepeatDelay() }

        // A crashed invocation's calls go into the ledger first, once.
        let earlierCalls = try log.calls()
        let summarized = Set(info.summarizedInvocations)
        let crashed = Dictionary(
            grouping: earlierCalls.filter { !summarized.contains($0.invocation) }, by: \.invocation)
        for (invocation, calls) in crashed.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let started = calls.filter { $0.phase == .started }
            let succeeded = Set(calls.filter { $0.phase == .ended && $0.errorKind == nil }.map(\.id))
            let failed = started.filter { !succeeded.contains($0.id) }.count
            try await ledger.recordPass(
                model: modelName, billing: billing, calls: started.count, failed: failed,
                note: "bakeoff \(name), an interrupted invocation", at: now())
            info.summarizedInvocations.append(invocation)
            try await log.write(info)
        }
        try await log.write(info)

        let done = Set(try log.judgments().map(\.itemID))
        let refused = Set(earlierCalls.filter { $0.phase == .ended && $0.errorKind == .answer }.map(\.itemID))
        let todo = try products().filter { !done.contains($0.itemID) && !refused.contains($0.itemID) }

        let invocation = UUID()
        let state = Mutex(PassState())
        let started = now()
        var status: BakeoffPassStatus = .finished
        var queue = todo[...]
        var throttles = 0
        var throttlesAtCap = 0
        do {
            outer: while !queue.isEmpty {
                // One wave: up to `concurrency` calls at once, refilled as each ends, until a throttle or a stop.
                var throttled = false
                try await withThrowingTaskGroup(of: (BakeoffListing, StyleJudgeOutcome?).self) { group in
                    var inFlight = 0
                    func launchMore() -> Bool {
                        while inFlight < concurrency, !queue.isEmpty, !throttled {
                            if let limit, state.withLock({ $0.calls }) >= limit {
                                status = .stoppedAtLimit
                                return false
                            }
                            if let maximumDuration, now().timeIntervalSince(started) >= maximumDuration.timeInterval {
                                status = .stoppedAtTime
                                return false
                            }
                            let listing = queue.removeFirst()
                            state.withLock { $0.calls += 1 }
                            inFlight += 1
                            group.addTask { (listing, try await judge(listing, invocation: invocation, log: log)) }
                        }
                        return true
                    }
                    var keepGoing = launchMore()
                    while inFlight > 0 {
                        guard let (listing, outcome) = try await group.next() else { break }
                        inFlight -= 1
                        guard let outcome else {
                            state.withLock {
                                $0.missingPhotos += 1
                                $0.calls -= 1
                            }
                            continue
                        }
                        if let kind = outcome.errorKind {
                            state.withLock { $0.failed[kind, default: 0] += 1 }
                            if kind.isThrottle {
                                throttled = true
                                queue.insert(listing, at: queue.startIndex)
                            }
                        } else {
                            state.withLock { $0.succeeded += 1 }
                            throttles = 0
                            throttlesAtCap = 0
                        }
                        if keepGoing { keepGoing = launchMore() }
                    }
                    if !keepGoing { queue.removeAll() }
                }
                if status != .finished { break outer }
                if throttled {
                    throttles += 1
                    let wait = min(Self.firstBackoff * (1 << min(throttles - 1, 10)), Self.maximumBackoff)
                    if wait == Self.maximumBackoff {
                        throttlesAtCap += 1
                        if throttlesAtCap >= 3 {
                            status = .throttled
                            break outer
                        }
                    }
                    try await sleep(wait)
                }
                try Task.checkCancellation()
            }
        } catch is CancellationError {
            status = .interrupted
        }

        // This invocation's calls go into the ledger, and the invocation is marked as counted.
        let mine = try log.calls().filter { $0.invocation == invocation }
        let startedCalls = mine.filter { $0.phase == .started }
        let succeededIDs = Set(mine.filter { $0.phase == .ended && $0.errorKind == nil }.map(\.id))
        if !startedCalls.isEmpty {
            try await ledger.recordPass(
                model: modelName, billing: billing, calls: startedCalls.count,
                failed: startedCalls.filter { !succeededIDs.contains($0.id) }.count, note: "bakeoff \(name)", at: now())
        }
        info.summarizedInvocations.append(invocation)
        let judged = Set(try log.judgments().map(\.itemID))
        let answerRefused = Set(
            try log.calls().filter { $0.phase == .ended && $0.errorKind == .answer }.map(\.itemID))
        let remaining = try products().filter { !judged.contains($0.itemID) && !answerRefused.contains($0.itemID) }
            .count
        if status == .finished && remaining > 0 { status = .incomplete }
        // A run already finished keeps its date when this invocation made no call: `repeat` waits from the judgments,
        // not from the last time the command was run (decision 1674).
        if status == .finished, info.finishedAt == nil || !startedCalls.isEmpty { info.finishedAt = now() }
        try await log.write(info)
        let final = state.withLock { $0 }
        return BakeoffPassSummary(
            calls: startedCalls.count, succeeded: final.succeeded, failed: final.failed, status: status,
            remaining: remaining, missingPhotos: final.missingPhotos)
    }

    /// One product's call: its `started` line, the judgment, its `ended` line and any judgment line. Nil, with no call
    /// and no line, when a photo arm's photo does not read: a photo arm never judges without its photo.
    private func judge(_ listing: BakeoffListing, invocation: UUID, log: BakeoffCallLog) async throws
        -> StyleJudgeOutcome?
    {
        try Task.checkCancellation()
        let photo = arm.withPhoto ? Self.photo(at: folder.photo(of: listing)) : nil
        if arm.withPhoto && photo == nil { return nil }
        let product = JudgeProduct(
            itemID: listing.itemID, name: listing.name ?? "", brand: listing.brand ?? "",
            bulletText: listing.bulletPoints.joined(separator: " "), photo: photo?.image)
        var call = BakeoffCall(
            id: UUID(), invocation: invocation, phase: .started, itemID: listing.itemID, arm: arm, model: modelName,
            concurrency: concurrency, startedAt: now())
        try await log.append(call)
        let outcome = await StyleJudge.judge(
            product, profiles: profiles, withPhoto: arm.withPhoto, model: model, modelName: modelName, billing: billing,
            promptVersion: promptVersion)
        call.phase = .ended
        call.endedAt = now()
        call.latencySeconds = outcome.record.latencySeconds
        call.inputTokens = outcome.record.inputTokens
        call.outputTokens = outcome.record.outputTokens
        // A call cut short by Ctrl-C is retried on resume, never refused as an answer failure.
        call.errorKind = Task.isCancelled && outcome.judgment == nil ? .other : outcome.errorKind
        try await log.append(call)
        if let judgment = outcome.judgment {
            try await log.append(
                BakeoffJudgmentLine(
                    itemID: listing.itemID, judgment: judgment, promptVersion: promptVersion,
                    promptHash: StyleJudgePrompt.hash(profiles: profiles, version: promptVersion),
                    profileVersions: Dictionary(
                        profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first }),
                    photoSHA256: photo?.digest, model: modelName, date: call.endedAt ?? now()))
        }
        if Task.isCancelled { throw CancellationError() }
        return outcome
    }

    /// `repeat` waits for a finished `sample` or `labeling` run of the same arm, the run the report takes as the arm's
    /// (decision 832), and twenty hours after it.
    private func checkRepeatDelay() throws {
        let runs =
            (try? FileManager.default.contentsOfDirectory(at: folder.runs, includingPropertiesForKeys: nil)) ?? []
        let finished = runs.compactMap { try? BakeoffCallLog(folder: $0).info() }
            .filter {
                $0.arm == arm && [.sample, .labeling].contains($0.set) && $0.judgedPromptVersion == promptVersion
            }
            .compactMap(\.finishedAt)
        guard let ended = finished.max() else { throw BakeoffPassError.noSampleRun(arm: arm) }
        let until = ended.addingTimeInterval(Self.repeatDelay)
        if now() < until { throw BakeoffPassError.repeatTooSoon(until: until) }
    }

    /// The photo at `url` and its SHA-256, or nil when it does not read.
    static func photo(at url: URL) -> (image: CGImage, digest: String)? {
        #if canImport(ImageIO)
            guard let data = try? Data(contentsOf: url),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return (image, SHA256Digest.hex(of: data))
        #else
            return nil
        #endif
    }
}

/// The counts a pass keeps while its calls run.
private struct PassState {
    var calls = 0
    var succeeded = 0
    var failed: [JudgeErrorKind: Int] = [:]
    var missingPhotos = 0
}

extension Duration {
    /// The duration in seconds.
    var timeInterval: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
