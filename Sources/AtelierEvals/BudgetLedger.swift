import AtelierCore
import AtelierDesigner
import Foundation

/// Counts model calls across eval runs and refuses subscription-billed calls past a cap (spec section 9).
///
/// A call is counted when it is reserved, before it starts, and stays counted whether it succeeds, fails, or never
/// finishes because the process died. Subscription calls are capped; Private Cloud Compute and API calls are counted
/// separately and never capped. The file is rewritten atomically after every change, so a crash loses nothing that was
/// reserved.
///
/// A ledger file that exists but cannot be read refuses every reservation rather than starting a new count.
public actor BudgetLedger {
    /// One counted call.
    public struct Entry: Codable, Sendable, Equatable {
        public enum Outcome: String, Codable, Sendable {
            /// Reserved and not yet settled; a crash leaves it here, still counted.
            case inFlight
            case succeeded
            case failed
        }

        public var id: UUID
        public var model: String
        public var billing: Billing
        public var reservedAt: Date
        public var outcome: Outcome
        /// Why a call was entered by hand, for calls made outside the runner.
        public var note: String?
    }

    /// A reserved call, to settle when it finishes.
    public struct Reservation: Sendable, Hashable {
        public var id: UUID
        public var model: String
        public var billing: Billing
    }

    private struct File: Codable {
        var schemaVersion = 1
        var subscriptionCalls = 0
        var privateCloudComputeCalls = 0
        var apiCalls = 0
        var entries: [Entry] = []
    }

    public let url: URL
    /// The most subscription calls ever allowed, or nil for no cap.
    public let cap: Int?
    private var file: File
    private let loadError: String?

    public init(url: URL, cap: Int?) {
        self.url = url
        self.cap = cap
        var file = File()
        var loadError: String?
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                file = try ContractCoding.decoder.decode(File.self, from: Data(contentsOf: url))
            } catch {
                loadError = String(describing: error)
            }
        }
        self.file = file
        self.loadError = loadError
    }

    public var subscriptionCallsUsed: Int { file.subscriptionCalls }
    public var privateCloudComputeCallsUsed: Int { file.privateCloudComputeCalls }
    public var apiCallsUsed: Int { file.apiCalls }
    /// Every counted call, oldest first.
    public var entries: [Entry] { file.entries }

    /// Counts a call before it starts. Throws `BudgetError.capReached` when a subscription call would go past the cap,
    /// and `BudgetError.unusable` when the ledger cannot be read or written.
    public func reserve(model: String, billing: Billing) throws -> Reservation {
        if let loadError { throw BudgetError.unusable(path: url.path, reason: loadError) }
        if billing == .subscription, let cap, file.subscriptionCalls >= cap {
            throw BudgetError.capReached(used: file.subscriptionCalls, cap: cap)
        }
        let entry = Entry(
            id: UUID(), model: model, billing: billing, reservedAt: Date(), outcome: .inFlight, note: nil)
        try add(entry)
        return Reservation(id: entry.id, model: model, billing: billing)
    }

    /// Records how a reserved call ended. The call stays counted either way.
    public func settle(_ reservation: Reservation, succeeded: Bool) {
        guard let index = file.entries.firstIndex(where: { $0.id == reservation.id }) else { return }
        file.entries[index].outcome = succeeded ? .succeeded : .failed
        // The call is already counted; a failed write here loses only its outcome.
        try? save()
    }

    /// Counts a call made outside the runner, such as a manual probe of a CLI. It is counted even past the cap.
    public func recordManual(model: String, billing: Billing, note: String, at date: Date = Date()) throws {
        if let loadError { throw BudgetError.unusable(path: url.path, reason: loadError) }
        try add(Entry(id: UUID(), model: model, billing: billing, reservedAt: date, outcome: .succeeded, note: note))
    }

    private func add(_ entry: Entry) throws {
        var updated = file
        updated.entries.append(entry)
        switch entry.billing {
        case .subscription: updated.subscriptionCalls += 1
        case .privateCloudCompute: updated.privateCloudComputeCalls += 1
        case .api: updated.apiCalls += 1
        case .none: break
        }
        let previous = file
        file = updated
        do {
            try save()
        } catch {
            file = previous
            throw BudgetError.unusable(path: url.path, reason: String(describing: error))
        }
    }

    private func save() throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(file).write(to: url, options: .atomic)
    }
}

public enum BudgetError: Error, Equatable, CustomStringConvertible {
    /// A subscription call would go past the cap.
    case capReached(used: Int, cap: Int)
    /// The ledger file cannot be read or written, so no call may be counted.
    case unusable(path: String, reason: String)

    public var description: String {
        switch self {
        case .capReached(let used, let cap):
            "The eval budget is spent: \(used) of \(cap) subscription calls used. Raise ATELIER_EVAL_CALL_CAP to go on."
        case .unusable(let path, let reason):
            "The budget ledger at \(path) cannot be used: \(reason)"
        }
    }
}
