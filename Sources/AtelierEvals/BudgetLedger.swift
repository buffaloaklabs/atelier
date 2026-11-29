import AtelierCore
import AtelierDesigner
import Foundation

/// Counts model calls across eval runs and refuses subscription-billed calls past a cap (spec section 9).
///
/// A call is counted when it is reserved, before it starts, and stays counted whether it succeeds, fails, or never
/// finishes because the process died. Subscription calls are capped; Private Cloud Compute and API calls are counted
/// separately and never capped.
///
/// The file is the only shared state, so several processes can use one ledger. Every change takes an exclusive `flock`
/// on `<ledger>.lock`, re-reads the file, applies itself (to entries by ID), writes the file atomically and releases
/// the lock. A ledger file that exists but cannot be read refuses every change rather than starting a new count.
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

    /// The file's contents. The counters are derived from the entries on every write, for a person reading the file.
    private struct File: Codable {
        var schemaVersion = 1
        var subscriptionCalls = 0
        var privateCloudComputeCalls = 0
        var apiCalls = 0
        var entries: [Entry] = []

        func count(_ billing: Billing) -> Int {
            entries.filter { $0.billing == billing }.count
        }

        mutating func recount() {
            subscriptionCalls = count(.subscription)
            privateCloudComputeCalls = count(.privateCloudCompute)
            apiCalls = count(.api)
        }
    }

    nonisolated public let url: URL
    /// The most subscription calls ever allowed, or nil for no cap.
    nonisolated public let cap: Int?

    public init(url: URL, cap: Int?) {
        self.url = url
        self.cap = cap
    }

    /// The counts and entries as the file holds them now. Each throws `BudgetError.unusable` when the file cannot be
    /// read: an unknown count is never reported as zero.
    public var subscriptionCallsUsed: Int { get throws { try read().count(.subscription) } }
    public var privateCloudComputeCallsUsed: Int { get throws { try read().count(.privateCloudCompute) } }
    public var apiCallsUsed: Int { get throws { try read().count(.api) } }
    /// Every counted call, oldest first.
    public var entries: [Entry] { get throws { try read().entries } }

    /// Counts a call before it starts. Throws `BudgetError.capReached` when a subscription call would go past the cap,
    /// and `BudgetError.unusable` when the ledger cannot be read or written.
    public func reserve(model: String, billing: Billing) throws -> Reservation {
        let entry = Entry(id: UUID(), model: model, billing: billing, reservedAt: Date(), outcome: .inFlight, note: nil)
        try update { file in
            if billing == .subscription, let cap, file.count(.subscription) >= cap {
                throw BudgetError.capReached(used: file.count(.subscription), cap: cap)
            }
            file.entries.append(entry)
        }
        return Reservation(id: entry.id, model: model, billing: billing)
    }

    /// Records how a reserved call ended. The call stays counted either way.
    public func settle(_ reservation: Reservation, succeeded: Bool) {
        // The call is already counted; a failed write here loses only its outcome.
        try? update { file in
            guard let index = file.entries.firstIndex(where: { $0.id == reservation.id }) else { return }
            file.entries[index].outcome = succeeded ? .succeeded : .failed
        }
    }

    /// Removes a reservation whose call never started, such as one made just as the run was cancelled, so it is not
    /// counted. A call that started must be settled instead.
    public func release(_ reservation: Reservation) {
        try? update { file in
            file.entries.removeAll { $0.id == reservation.id }
        }
    }

    /// Counts a call made outside the runner, such as a manual probe of a CLI. It is counted even past the cap.
    public func recordManual(model: String, billing: Billing, note: String, at date: Date = Date()) throws {
        try update { file in
            file.entries.append(
                Entry(id: UUID(), model: model, billing: billing, reservedAt: date, outcome: .succeeded, note: note))
        }
    }

    /// Applies `change` to the file under the lock and writes the result, unless `change` throws.
    private func update(_ change: (inout File) throws -> Void) throws {
        let lockPath = url.path + ".lock"
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw BudgetError.unusable(path: url.path, reason: String(describing: error))
        }
        let descriptor = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw BudgetError.unusable(path: lockPath, reason: String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        // A signal can interrupt the wait for the lock; wait again.
        var locked = flock(descriptor, LOCK_EX)
        while locked != 0 && errno == EINTR {
            locked = flock(descriptor, LOCK_EX)
        }
        guard locked == 0 else {
            throw BudgetError.unusable(path: lockPath, reason: String(cString: strerror(errno)))
        }
        defer { flock(descriptor, LOCK_UN) }
        var file = try read()
        try change(&file)
        file.recount()
        do {
            try ContractCoding.encoder.encode(file).write(to: url, options: .atomic)
        } catch {
            throw BudgetError.unusable(path: url.path, reason: String(describing: error))
        }
    }

    /// The file as it is now: empty when it does not exist yet.
    private func read() throws -> File {
        guard FileManager.default.fileExists(atPath: url.path) else { return File() }
        do {
            return try ContractCoding.decoder.decode(File.self, from: Data(contentsOf: url))
        } catch {
            throw BudgetError.unusable(path: url.path, reason: String(describing: error))
        }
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

extension CallAccounting {
    /// Counts each call in `ledger`: a reservation before it (refused when the budget is spent), settled as it
    /// ended, and released when it failed before reaching the model.
    public static func counted(in ledger: BudgetLedger) -> CallAccounting {
        CallAccounting { model, billing in
            let reservation = try await ledger.reserve(model: model, billing: billing)
            return { succeeded in
                if let succeeded {
                    await ledger.settle(reservation, succeeded: succeeded)
                } else {
                    await ledger.release(reservation)
                }
            }
        }
    }
}
