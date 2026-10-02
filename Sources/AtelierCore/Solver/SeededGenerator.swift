import Foundation

/// A reproducible random number generator (SplitMix64): the same seed gives the same numbers on every machine.
///
/// `split(_:)` derives an independent stream for each index without advancing this one, so work done in parallel draws
/// the same numbers whichever order it runs in. Synthetic captures draw from it too.
public struct SeededGenerator: RandomNumberGenerator, Sendable, Equatable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        return Self.mix(state)
    }

    /// An independent generator for the `index`-th piece of parallel work, derived from this generator's state and the
    /// index. It does not advance this generator.
    public func split(_ index: Int) -> SeededGenerator {
        SeededGenerator(seed: Self.mix(state ^ Self.mix(UInt64(bitPattern: Int64(index)) &+ 0xD1B5_4A32_D192_ED03)))
    }

    /// SplitMix64's finalizer.
    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number in [0, 1), from the top 53 bits of the next value, so it is the same on every platform.
    public mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    /// A uniform draw from `range`, which may be a single value.
    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    /// A normal draw with mean zero and standard deviation `sigma` (Box–Muller); exactly zero when `sigma` is zero.
    mutating func gaussian(_ sigma: Double) -> Double {
        let u1 = 1 - uniform(0...1)
        let u2 = uniform(0...1)
        guard sigma > 0 else { return 0 }
        return sigma * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}
