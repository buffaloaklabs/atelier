import AtelierCore
import Foundation
import Synchronization

/// A paid generation reserved against the month's cap.
public struct SpendingReservation: Sendable, Hashable {
    public var id: UUID
    public var service: String
    public var estimate: Money

    public init(id: UUID, service: String, estimate: Money) {
        self.id = id
        self.service = service
        self.estimate = estimate
    }
}

/// Why spending could not be reserved or read.
public enum SpendingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The month's spend and this estimate would pass the cap: the sentence says by how much.
    case capReached(String)
    /// The ledger cannot be read, so nothing may be spent.
    case unusable(String)

    public var description: String {
        switch self {
        case .capReached(let sentence): sentence
        case .unusable(let reason): reason
        }
    }
}

/// The month's paid generations, capped in US dollars (decision 441): `LedgerGenerationSpending` over the budget ledger
/// in the app and the CLI, `StandInSpending` in tests and screenshots.
public protocol GenerationSpending: Sendable {
    func monthToDate() async throws(SpendingError) -> Money
    /// The month's cap.
    func cap() async throws(SpendingError) -> Money
    func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation
    /// Records what a generation that ran cost.
    func settle(_ reservation: SpendingReservation, cost: Money) async
    /// Gives back a reservation whose generation was never charged.
    func release(_ reservation: SpendingReservation) async
}

/// Made-up spending for tests and screenshots: a cap, a spend so far, and every reservation, settlement and release.
public final class StandInSpending: GenerationSpending {
    private struct State {
        var spent: Decimal
        var inFlight: [UUID: Decimal] = [:]
        var settled: [Money] = []
        var released = 0
        var reservations = 0
    }

    public let capUSD: Decimal
    private let state: Mutex<State>

    public init(capUSD: Decimal = 10, spentUSD: Decimal = 0) {
        self.capUSD = capUSD
        state = Mutex(State(spent: spentUSD))
    }

    public var settled: [Money] { state.withLock { $0.settled } }
    public var released: Int { state.withLock { $0.released } }
    public var reservations: Int { state.withLock { $0.reservations } }

    public func monthToDate() async throws(SpendingError) -> Money {
        state.withLock { Money(amount: $0.spent + $0.inFlight.values.reduce(0, +), currency: "USD") }
    }

    public func cap() async throws(SpendingError) -> Money {
        Money(amount: capUSD, currency: "USD")
    }

    public func reserve(estimate: Money, service: String) async throws(SpendingError) -> SpendingReservation {
        let cap = capUSD
        let result: Result<SpendingReservation, SpendingError> = state.withLock { state in
            let spent = state.spent + state.inFlight.values.reduce(0, +)
            if spent + estimate.amount > cap {
                return .failure(.capReached(SpendingText.capReached(spent: spent, estimate: estimate.amount, cap: cap)))
            }
            let reservation = SpendingReservation(id: UUID(), service: service, estimate: estimate)
            state.inFlight[reservation.id] = estimate.amount
            state.reservations += 1
            return .success(reservation)
        }
        return try result.get()
    }

    public func settle(_ reservation: SpendingReservation, cost: Money) async {
        state.withLock { state in
            state.inFlight[reservation.id] = nil
            state.spent += cost.amount
            state.settled.append(cost)
        }
    }

    public func release(_ reservation: SpendingReservation) async {
        state.withLock { state in
            state.inFlight[reservation.id] = nil
            state.released += 1
        }
    }
}

/// The cap's sentence, shared by the ledger's spending and the stand-in.
public enum SpendingText {
    public static func capReached(spent: Decimal, estimate: Decimal, cap: Decimal) -> String {
        func dollars(_ amount: Decimal) -> String { Money(amount: amount, currency: "USD").words }
        return "This month's generations come to \(dollars(spent)) of the \(dollars(cap)) cap; this one would cost "
            + "\(dollars(estimate))."
    }
}
