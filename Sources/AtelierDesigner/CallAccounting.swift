import Foundation

/// How a caller counts the model calls a loop makes, such as the critique loop's: `begin` is called before each call,
/// and may throw to refuse it (a spent budget); it returns the settle closure, which is called once when the call ends,
/// with `true` when it succeeded, `false` when it failed after reaching the model, and `nil` when it failed before
/// reaching the model, which releases the reservation rather than counting it (decisions-log entry 70).
public struct CallAccounting: Sendable {
    /// Ends one call's accounting: `true` succeeded, `false` failed after reaching the model, `nil` released.
    public typealias Settle = @Sendable (_ succeeded: Bool?) async -> Void

    public var begin: @Sendable (_ model: String, _ billing: Billing) async throws -> Settle

    public init(begin: @escaping @Sendable (_ model: String, _ billing: Billing) async throws -> Settle) {
        self.begin = begin
    }

    /// Counts nothing and refuses nothing: for tests and for a caller that keeps no ledger.
    public static let uncounted = CallAccounting { _, _ in { _ in } }
}
