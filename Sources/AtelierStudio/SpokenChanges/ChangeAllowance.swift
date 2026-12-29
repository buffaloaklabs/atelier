import AtelierCore
import Foundation

/// What the owner lets one session of changes in the headset spend on models (decision 2108), in United States cents.
/// Each generation takes its price from it before it is sent, so two at once cannot both have the last of it. It is
/// held in memory and ends with the session; the month's cap is the ledger's, and still holds on top of it.
public struct ChangeAllowance: Sendable, Equatable {
    /// The amounts offered, free models only first. The coordinator's, changeable.
    public static let offers = [0, 100, 300, 500]

    /// What the owner has allowed in all; nil until they answer, when nothing may be spent.
    public private(set) var allowed: Int?
    /// What each generation under way holds.
    private var held: [UUID: Int] = [:]
    /// What was charged, or may have been.
    public private(set) var spent = 0

    public init() {}

    /// What may still be spent; nil until the owner answers.
    public var left: Int? {
        allowed.map { max(0, $0 - spent - held.values.reduce(0, +)) }
    }

    /// The owner allows `cents` more. An amount that was not offered changes nothing, and returns false: the headset's
    /// word is checked, not trusted.
    public mutating func allow(_ cents: Int) -> Bool {
        guard Self.offers.contains(cents) else { return false }
        allowed = (allowed ?? 0) + cents
        return true
    }

    /// Takes `cents` for the generation `id`; false, taking nothing, when that much is not left, when it is no price,
    /// or when the generation holds some already.
    public mutating func reserve(_ cents: Int, for id: UUID) -> Bool {
        guard cents > 0, held[id] == nil, let left, cents <= left else { return false }
        held[id] = cents
        return true
    }

    /// The generation ended: `charged` is what it cost, nil when that is not known, which counts as the whole price.
    public mutating func settle(_ id: UUID, charged: Int?) {
        guard let price = held.removeValue(forKey: id) else { return }
        spent += max(0, charged ?? price)
    }

    /// `price` in whole cents, rounded up so that a part of a cent is never overspent; nil in another currency.
    public static func cents(_ price: Money) -> Int? {
        guard price.currency == "USD", price.amount >= 0, price.amount < 1_000_000 else { return nil }
        var amount = price.amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 0, .up)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}
