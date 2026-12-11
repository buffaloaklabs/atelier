import Foundation

/// The six digits the headset shows and the person types on the Mac (decision 524). Valid while shown; the owner
/// accepted that someone posing as the headset on the home network could search six digits offline (decision 519).
public struct PairingCode: Sendable, Equatable, CustomStringConvertible {
    /// Exactly six ASCII digits.
    public let digits: String

    /// The code typed, spaces and dashes dropped; nil unless six ASCII digits are left.
    public init?(typed: String) {
        let kept = typed.filter { $0 != " " && $0 != "-" }
        guard kept.utf8.count == 6, kept.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        digits = kept
    }

    /// A code from `generator`'s next number, leading zeros kept.
    public static func random(using generator: inout some RandomNumberGenerator) -> PairingCode {
        let number = generator.next() % 1_000_000
        let text = String(number)
        return PairingCode(typed: String(repeating: "0", count: 6 - text.count) + text)!
    }

    /// The key a pairing handshake uses: identity `pair`, the digits' UTF-8 as the key.
    public var preSharedKey: PreSharedKey {
        PreSharedKey(identity: PreSharedKey.pairingIdentity, key: Data(digits.utf8))
    }

    /// The digits in two groups of three, "042 917", as the headset shows them.
    public var description: String {
        "\(digits.prefix(3)) \(digits.suffix(3))"
    }
}

/// How many wrong codes the headset takes before it stops offering pairing until a new code (decision 524).
public struct PairingGate: Sendable, Equatable {
    public static let maximumFailures = 5

    public private(set) var code: PairingCode?
    public private(set) var failures = 0

    public init() {}

    public var isLocked: Bool { failures >= Self.maximumFailures }
    public var isOffered: Bool { code != nil && !isLocked }

    /// Offers `code`, counting tries from zero again.
    public mutating func offer(_ code: PairingCode) {
        self.code = code
        failures = 0
    }

    /// One wrong code or key on the pairing listener.
    public mutating func handshakeFailed() {
        failures += 1
    }

    /// Stops offering any code.
    public mutating func end() {
        code = nil
        failures = 0
    }
}
