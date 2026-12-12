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
        /// A paid generation's estimate when it was reserved, in US dollars (decision 441).
        public var estimateUSD: Decimal?
        /// A paid generation's cost when it settled, in US dollars.
        public var costUSD: Decimal?
        /// How many calls the entry stands for: a pass's summary counts many (decision 781); nil, as in every entry
        /// written before passes existed, is one.
        public var calls: Int?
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
        var onDeviceCalls = 0
        var entries: [Entry] = []

        init() {}

        /// Reads a file written before `onDeviceCalls` existed, whose counter is then derived on the next write.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
            subscriptionCalls = try container.decodeIfPresent(Int.self, forKey: .subscriptionCalls) ?? 0
            privateCloudComputeCalls = try container.decodeIfPresent(Int.self, forKey: .privateCloudComputeCalls) ?? 0
            apiCalls = try container.decodeIfPresent(Int.self, forKey: .apiCalls) ?? 0
            onDeviceCalls = try container.decodeIfPresent(Int.self, forKey: .onDeviceCalls) ?? 0
            entries = try container.decode([Entry].self, forKey: .entries)
        }

        func count(_ billing: Billing) -> Int {
            entries.filter { $0.billing == billing }.reduce(0) { $0 + ($1.calls ?? 1) }
        }

        mutating func recount() {
            subscriptionCalls = count(.subscription)
            privateCloudComputeCalls = count(.privateCloudCompute)
            apiCalls = count(.api)
            onDeviceCalls = count(.onDevice)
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
    public var onDeviceCallsUsed: Int { get throws { try read().count(.onDevice) } }
    /// Every counted call, oldest first.
    public var entries: [Entry] { get throws { try read().entries } }

    /// Counts a call before it starts. Throws `BudgetError.capReached` when a subscription call would go past the cap,
    /// and `BudgetError.unusable` when the ledger cannot be read or written.
    public func reserve(model: String, billing: Billing) throws -> Reservation {
        let entry = Entry(
            id: UUID(), model: model, billing: billing, reservedAt: Date(), outcome: .inFlight, note: nil,
            estimateUSD: nil, costUSD: nil)
        try update { file in
            if billing == .subscription, let cap, file.count(.subscription) >= cap {
                throw BudgetError.capReached(used: file.count(.subscription), cap: cap)
            }
            file.entries.append(entry)
        }
        return Reservation(id: entry.id, model: model, billing: billing)
    }

    /// Reserves a paid generation of `estimate` US dollars (billing `.api`, so never against the subscription cap),
    /// refusing with `BudgetError.monthlyCapReached` when this month's spend and `estimate` together would pass
    /// `monthlyCap` (decision 441). The month's spend counts each entry reserved in `now`'s month by `calendar`: its
    /// cost when settled, else its estimate, so generations in flight count.
    public func reserveSpending(
        model: String, estimate: Decimal, monthlyCap: Decimal, calendar: Calendar, now: Date = Date()
    ) throws -> Reservation {
        let entry = Entry(
            id: UUID(), model: model, billing: .api, reservedAt: now, outcome: .inFlight, note: nil,
            estimateUSD: estimate, costUSD: nil)
        try update { file in
            let spent = Self.spending(in: file, calendar: calendar, now: now)
            if spent + estimate > monthlyCap {
                throw BudgetError.monthlyCapReached(spent: spent, estimate: estimate, cap: monthlyCap)
            }
            file.entries.append(entry)
        }
        return Reservation(id: entry.id, model: model, billing: .api)
    }

    /// Records how a paid generation ended and what it cost, in US dollars.
    public func settle(_ reservation: Reservation, succeeded: Bool, cost: Decimal) {
        settleSpending(id: reservation.id, succeeded: succeeded, cost: cost)
    }

    /// Records how the paid generation reserved as `id` ended, as `settle(_:succeeded:cost:)` does: for a generation
    /// reserved by an earlier launch, whose reservation is known only by its ID.
    public func settleSpending(id: UUID, succeeded: Bool, cost: Decimal) {
        try? update { file in
            guard let index = file.entries.firstIndex(where: { $0.id == id }) else { return }
            file.entries[index].outcome = succeeded ? .succeeded : .failed
            file.entries[index].costUSD = cost
        }
    }

    /// Removes the paid generation reserved as `id`, which was never charged.
    public func releaseSpending(id: UUID) {
        try? update { file in
            file.entries.removeAll { $0.id == id }
        }
    }

    /// The paid generations' spend in `now`'s month by `calendar`, in US dollars.
    public func monthSpending(calendar: Calendar, now: Date = Date()) throws -> Decimal {
        Self.spending(in: try read(), calendar: calendar, now: now)
    }

    private static func spending(in file: File, calendar: Calendar, now: Date) -> Decimal {
        file.entries.reduce(Decimal(0)) { total, entry in
            guard entry.estimateUSD != nil || entry.costUSD != nil,
                calendar.isDate(entry.reservedAt, equalTo: now, toGranularity: .month)
            else { return total }
            return total + (entry.costUSD ?? entry.estimateUSD ?? 0)
        }
    }

    /// Records how a reserved call ended. The call stays counted either way.
    public func settle(_ reservation: Reservation, succeeded: Bool) {
        // The call is already counted; a failed write here loses only its outcome.
        try? update { file in
            guard let index = file.entries.firstIndex(where: { $0.id == reservation.id }) else { return }
            file.entries[index].outcome = succeeded ? .succeeded : .failed
        }
    }

    /// Removes a reservation whose call never started, such as one made just as the run was canceled, so it is not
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
                Entry(
                    id: UUID(), model: model, billing: billing, reservedAt: date, outcome: .succeeded, note: note,
                    estimateUSD: nil, costUSD: nil))
        }
    }

    /// Counts a pass of `calls` calls made outside the runner, `failed` of them failed, as one succeeded entry and one
    /// failed entry (left out when none failed), each carrying its count (decision 781). Like `recordManual`, it is
    /// counted even past the cap: the calls were made.
    public func recordPass(
        model: String, billing: Billing, calls: Int, failed: Int, note: String, at date: Date = Date()
    ) throws {
        let failed = min(max(failed, 0), max(calls, 0))
        let succeeded = max(calls, 0) - failed
        try update { file in
            file.entries.append(
                Entry(
                    id: UUID(), model: model, billing: billing, reservedAt: date, outcome: .succeeded, note: note,
                    estimateUSD: nil, costUSD: nil, calls: succeeded))
            if failed > 0 {
                file.entries.append(
                    Entry(
                        id: UUID(), model: model, billing: billing, reservedAt: date, outcome: .failed, note: note,
                        estimateUSD: nil, costUSD: nil, calls: failed))
            }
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
    /// A paid generation would pass the month's cap in US dollars.
    case monthlyCapReached(spent: Decimal, estimate: Decimal, cap: Decimal)

    public var description: String {
        switch self {
        case .capReached(let used, let cap):
            "The eval budget is spent: \(used) of \(cap) subscription calls used. Raise ATELIER_EVAL_CALL_CAP to go on."
        case .unusable(let path, let reason):
            "The budget ledger at \(path) cannot be used: \(reason)"
        case .monthlyCapReached(let spent, let estimate, let cap):
            "This month's generations come to \(Self.dollars(spent)) of the \(Self.dollars(cap)) cap; this one would cost "
                + "\(Self.dollars(estimate))."
        }
    }
}

extension BudgetError {
    /// `amount` as "$9.70".
    static func dollars(_ amount: Decimal) -> String {
        Money(amount: amount, currency: "USD").words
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
