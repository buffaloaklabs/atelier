import AtelierCore
import Foundation
import Synchronization

/// The products whose paid models are being made, or downloaded after being paid for, by any job of this app (decision
/// 1900). The catalog's pending record says so too, but it is written only after the price is reserved, so two jobs that
/// look for it together both find none and both pay. A job claims its product here before it looks.
///
/// Products match as pending generations do: the same product, or one from the same page without conflicting
/// identifiers. A product with no identifier matches nothing.
public final class GenerationsUnderWay: Sendable {
    private let claims = Mutex<[UUID: [ProductIdentifier]]>([:])
    private let interval: Duration

    public init(checkingEvery interval: Duration = .milliseconds(100)) {
        self.interval = interval
    }

    /// Claims the product for one job, until `release(_:)`; `nil` when another job has it.
    func claim(_ identifiers: [ProductIdentifier]) -> UUID? {
        claims.withLock { claims in
            guard !Self.holds(claims, identifiers) else { return nil }
            let id = UUID()
            claims[id] = identifiers
            return id
        }
    }

    func release(_ claim: UUID) {
        claims.withLock { $0[claim] = nil }
    }

    /// Whether a job has claimed the product.
    public func isUnderWay(_ identifiers: [ProductIdentifier]) -> Bool {
        claims.withLock { Self.holds($0, identifiers) }
    }

    /// Returns once no job has the product, or when the task is canceled.
    public func waitUntilFree(_ identifiers: [ProductIdentifier]) async {
        while isUnderWay(identifiers), !Task.isCancelled {
            try? await Task.sleep(for: interval)
        }
    }

    private static func holds(_ claims: [UUID: [ProductIdentifier]], _ identifiers: [ProductIdentifier]) -> Bool {
        claims.values.contains {
            ProductIdentifier.sameProduct($0, identifiers) || ProductIdentifier.samePage($0, identifiers)
        }
    }
}
