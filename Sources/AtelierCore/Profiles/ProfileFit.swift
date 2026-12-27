import Foundation

/// How far a layout sits from a design profile's targets, reading by reading.
///
/// Every one of the nineteen readings is listed, in `TendencyMeasure`'s order, with its value and the profile's target
/// when it sets one. A targeted reading is `inside` when its value meets the target, within `Tendency.tolerance` of a
/// bound, and its `miss` is how far outside the target it lies over its unit's scale (`tendencyRatioScale` for a share,
/// `tendencyCountScale` for a count, `tendencyDensityScale` for a density per 10 m², `tendencyDistanceScale` for a
/// distance), capped at 1, and 0 inside. A
/// targeted reading with nothing to measure has `inside` and `miss` `nil` and is left out of `targeted`. `share` is
/// `inside / targeted`, `nil` when nothing is targeted; `miss` is the mean of the targeted readings' misses, 0 when
/// none. The fit changes no rule's finding: it reports, and the solver ranks by it under a profile.
public struct ProfileFit: Codable, Sendable, Equatable {
    /// The profile's ID; `nil` for a fit measured with no profile.
    public var profileID: String?
    public var readings: [TendencyReading]
    /// How many targeted readings meet their target.
    public var inside: Int
    /// How many readings have a target and a value.
    public var targeted: Int
    public var share: Double?
    public var miss: Double

    public init(
        profileID: String?, readings: [TendencyReading], inside: Int, targeted: Int, share: Double?, miss: Double
    ) {
        self.profileID = profileID
        self.readings = readings
        self.inside = inside
        self.targeted = targeted
        self.share = share
        self.miss = miss
    }

    /// The fit of `layout` in `room` to `profile`; with no profile, the readings with nothing targeted.
    public static func measure(_ layout: Layout, in room: PreparedRoom, profile: DesignProfile?) -> ProfileFit {
        fit(TendencyReadings.measure(layout, in: room), profile: profile, constants: room.constants)
    }

    /// The fit of readings already measured to `profile`.
    public static func fit(
        _ values: TendencyReadings, profile: DesignProfile?, constants: RuleConstants
    ) -> ProfileFit {
        let readings = TendencyMeasure.allCases.map { measure -> TendencyReading in
            let value = values[measure]
            let target = profile?.target(measure)
            guard let target, let value else {
                return TendencyReading(measure: measure, value: value, target: target, inside: nil, miss: nil)
            }
            // Within `Tendency.tolerance` of a bound the target is met, and the miss is 0.
            let inside = target.contains(value)
            let outside =
                if inside {
                    0.0
                } else if let minimum = target.minimum, value < minimum {
                    minimum - value
                } else if let maximum = target.maximum, value > maximum {
                    value - maximum
                } else {
                    0.0
                }
            let scale = Self.scale(of: measure, constants: constants)
            let miss = outside <= 0 ? 0 : (scale > 1e-12 ? min(outside / scale, 1) : 1)
            return TendencyReading(measure: measure, value: value, target: target, inside: inside, miss: miss)
        }
        let misses = readings.compactMap(\.miss)
        let inside = readings.filter { $0.inside == true }.count
        return ProfileFit(
            profileID: profile?.id, readings: readings, inside: inside, targeted: misses.count,
            share: misses.isEmpty ? nil : Double(inside) / Double(misses.count),
            miss: misses.isEmpty ? 0 : misses.reduce(0, +) / Double(misses.count))
    }

    /// The miss the solver's term reads (`SolverSearch.objective`): each targeted reading's distance outside its target
    /// over its unit's scale, `d`, as `min(d, 1) + share × (1 − e^−(d − 1))` past the cap (`share`
    /// `RuleConstants.profileMissTailShare`), averaged as `miss` is. Inside the scale it is exactly the reported miss, so
    /// it orders layouts as the capped miss does there; past the cap it still rises, strictly and saturating below
    /// `1 + share`, so a reading far outside its target keeps pulling the search toward it. `miss` as reported is
    /// unchanged; this is the search's reading only.
    public func searchMiss(constants: RuleConstants) -> Double {
        let graded = gradedMisses(readings, constants: constants)
        return graded.isEmpty ? 0 : graded.reduce(0, +) / Double(graded.count)
    }

    /// `searchMiss` over the two readings of the focal axis alone, `symmetry` and `focalAxisOffset`, of those that have
    /// a target and a value; `nil` when neither does (decision 1881).
    public func axisMiss(constants: RuleConstants) -> Double? {
        let graded = gradedMisses(
            readings.filter { $0.measure == .symmetry || $0.measure == .focalAxisOffset }, constants: constants)
        return graded.isEmpty ? nil : graded.reduce(0, +) / Double(graded.count)
    }

    private func gradedMisses(_ readings: [TendencyReading], constants: RuleConstants) -> [Double] {
        let tail = constants.profileMissTailShare
        return readings.compactMap { reading -> Double? in
            guard reading.miss != nil, let value = reading.value, let target = reading.target else { return nil }
            let outside =
                if let minimum = target.minimum, value < minimum {
                    minimum - value
                } else if let maximum = target.maximum, value > maximum {
                    value - maximum
                } else {
                    0.0
                }
            guard outside > 0 else { return 0 }
            let scale = Self.scale(of: reading.measure, constants: constants)
            guard scale > 1e-12 else { return 1 + tail }
            let distance = outside / scale
            return distance <= 1 ? distance : 1 + tail * (1 - exp(-(distance - 1)))
        }
    }

    /// The distance between two layouts' readings: the mean, over the measures both have, of `|a − b|` over the
    /// measure's scale, uncapped; `nil` when they share none.
    public static func distance(_ a: TendencyReadings, _ b: TendencyReadings, constants: RuleConstants) -> Double? {
        let terms = TendencyMeasure.allCases.compactMap { measure -> Double? in
            guard let x = a[measure], let y = b[measure] else { return nil }
            let scale = Self.scale(of: measure, constants: constants)
            return scale > 1e-12 ? abs(x - y) / scale : (abs(x - y) > 1e-12 ? 1 : 0)
        }
        return terms.isEmpty ? nil : terms.reduce(0, +) / Double(terms.count)
    }

    /// The scale of `measure`'s unit.
    public static func scale(of measure: TendencyMeasure, constants: RuleConstants) -> Double {
        switch measure.unit {
        case .ratio: constants.tendencyRatioScale
        case .count: constants.tendencyCountScale
        case .perTenSquareMeters: constants.tendencyDensityScale
        case .meters: constants.tendencyDistanceScale
        }
    }
}

/// One reading in a `ProfileFit`.
public struct TendencyReading: Codable, Sendable, Equatable {
    public var measure: TendencyMeasure
    /// The layout's reading; `nil` when there is nothing to measure.
    public var value: Double?
    /// The profile's target, when it sets one.
    public var target: Tendency?
    /// Whether `value` meets `target`; `nil` without both.
    public var inside: Bool?
    /// How far outside `target` the value lies, over its unit's scale, capped at 1; 0 inside, `nil` without both.
    public var miss: Double?

    public init(measure: TendencyMeasure, value: Double?, target: Tendency?, inside: Bool?, miss: Double?) {
        self.measure = measure
        self.value = value
        self.target = target
        self.inside = inside
        self.miss = miss
    }
}
