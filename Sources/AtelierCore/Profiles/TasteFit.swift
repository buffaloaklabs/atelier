import Foundation

/// One layout the owner judged: its readings, and whether they liked it. The caller gives one sample for each layout,
/// by its digest.
public struct TasteSample: Codable, Sendable, Equatable {
    public enum Verdict: String, Codable, Sendable {
        case liked
        case disliked
        /// Neither: it counts toward the span of a measure's readings alone.
        case neutral
    }

    /// The layout's digest.
    public var digest: String
    public var verdict: Verdict
    public var roomType: RoomType
    public var readings: TendencyReadings

    public init(digest: String, verdict: Verdict, roomType: RoomType, readings: TendencyReadings) {
        self.digest = digest
        self.verdict = verdict
        self.roomType = roomType
        self.readings = readings
    }
}

/// One session of hand edits: the layout's readings before and after it.
public struct HandEditSample: Sendable, Equatable {
    public var before: TendencyReadings
    public var after: TendencyReadings

    public init(before: TendencyReadings, after: TendencyReadings) {
        self.before = before
        self.after = after
    }
}

/// How the owner's hand edits moved one measure. It is shown beside a proposal and never changes one.
public struct HandEditEvidence: Sendable, Equatable {
    public var raised: Int
    public var lowered: Int
    /// The hand edits whose layout read the measure both before and after, moved or not.
    public var total: Int

    public init(raised: Int, lowered: Int, total: Int) {
        self.raised = raised
        self.lowered = lowered
        self.total = total
    }
}

/// A target `TasteFit` proposes for the owner's personal profile, with the samples behind it. Nothing takes effect
/// until the owner accepts it (`LearnedTargets.accepting(_:at:)`).
public struct TasteProposal: Sendable, Equatable {
    public enum Strength: String, Sendable {
        /// Enough of the disliked layouts miss the target.
        case supported
        /// Too many of the disliked layouts meet the target too.
        case weak
        /// Too few disliked layouts read the measure to tell.
        case likedOnly
    }

    public var measure: TendencyMeasure
    public var proposed: Tendency
    /// The target the measure has now: the hand-written one, else the learned one, else `nil`.
    public var current: Tendency?
    /// Whether `current` is the hand-written profile's, which wins over an accepted target (decision 1240).
    public var currentIsHandWritten: Bool
    public var strength: Strength
    /// The liked samples' readings of the measure, sorted; a sample that does not read it is left out.
    public var liked: [Double]
    /// The disliked samples' readings of the measure, sorted.
    public var disliked: [Double]
    /// The least and greatest reading of the measure among all samples, neutral ones included.
    public var span: ClosedRange<Double>
    /// The types of the rooms the liked and disliked samples that read the measure are in, sorted by raw value.
    public var roomTypes: [RoomType]
    /// `nil` when no hand edit moved the measure.
    public var handEdits: HandEditEvidence?

    public var isSingleRoomType: Bool { roomTypes.count == 1 }
    public var sampleCount: Int { liked.count + disliked.count }

    public init(
        measure: TendencyMeasure, proposed: Tendency, current: Tendency?, currentIsHandWritten: Bool,
        strength: Strength, liked: [Double], disliked: [Double], span: ClosedRange<Double>, roomTypes: [RoomType],
        handEdits: HandEditEvidence?
    ) {
        self.measure = measure
        self.proposed = proposed
        self.current = current
        self.currentIsHandWritten = currentIsHandWritten
        self.strength = strength
        self.liked = liked
        self.disliked = disliked
        self.span = span
        self.roomTypes = roomTypes
        self.handEdits = handEdits
    }
}

/// Why a measure has no proposal, other than a rule's conflict (`TasteDropped`).
public enum TasteSilence: Sendable, Equatable {
    /// Only this many liked samples read the measure.
    case tooFewLiked(Int)
    /// The liked readings spread over too much of the samples' span to say anything, or every sample reads the same.
    case indifferent
    /// The owner has accepted this target already.
    case sameAsAccepted
    /// The owner declined a proposal for the measure; it may show again at this many liked and disliked samples.
    case declined(revisitAt: Int)
}

/// A target the samples point to that a design rule marks down (decision 1242).
public struct TasteDropped: Sendable, Equatable {
    public var measure: TendencyMeasure
    public var proposed: Tendency
    public var conflict: TasteRuleConflict

    public init(measure: TendencyMeasure, proposed: Tendency, conflict: TasteRuleConflict) {
        self.measure = measure
        self.proposed = proposed
        self.conflict = conflict
    }
}

/// What a fit found. Every measure is in exactly one of the three parts.
public struct TasteFitResult: Sendable, Equatable {
    /// In `TendencyMeasure.allCases` order.
    public var proposals: [TasteProposal]
    /// In `TendencyMeasure.allCases` order.
    public var dropped: [TasteDropped]
    public var silent: [TendencyMeasure: TasteSilence]

    public init(proposals: [TasteProposal], dropped: [TasteDropped], silent: [TendencyMeasure: TasteSilence]) {
        self.proposals = proposals
        self.dropped = dropped
        self.silent = silent
    }
}

/// Proposes targets for the owner's personal profile from the layouts they liked and disliked (decision 1241).
///
/// A proposed range runs from the 20th to the 80th percentile of the liked readings, widened by `Tendency.tolerance`,
/// with a bound at the edge of the measure's unit left open. A count's bounds are first rounded inward to whole numbers
/// (decision 1671). The arithmetic reads the samples' values and never their order, so the same samples always give the
/// same result.
public enum TasteFit {
    public static func fit(
        samples: [TasteSample], handEdits: [HandEditSample], handWritten: DesignProfile?, learned: LearnedTargets?,
        constants: TasteConstants = .standard
    ) -> TasteFitResult {
        var result = TasteFitResult(proposals: [], dropped: [], silent: [:])
        for measure in TendencyMeasure.allCases {
            let readings = Readings(of: measure, in: samples)
            guard readings.liked.count >= constants.minimumLiked else {
                result.silent[measure] = .tooFewLiked(readings.liked.count)
                continue
            }
            guard let span = readings.span,
                let proposed = target(for: measure, liked: readings.liked, span: span, constants: constants)
            else {
                result.silent[measure] = .indifferent
                continue
            }
            if let conflict = constants.conflict(for: proposed) {
                result.dropped.append(TasteDropped(measure: measure, proposed: proposed, conflict: conflict))
                continue
            }
            let accepted = learned?.target(measure)?.tendency
            if let accepted, isSame(accepted, proposed) {
                result.silent[measure] = .sameAsAccepted
                continue
            }
            let sampleCount = readings.liked.count + readings.disliked.count
            if let declined = learned?.declined.last(where: { $0.proposed.measure == measure }) {
                let revisitAt = declined.sampleCount + constants.declinedRevisitSamples
                if sampleCount < revisitAt {
                    result.silent[measure] = .declined(revisitAt: revisitAt)
                    continue
                }
            }
            let written = handWritten?.target(measure)
            result.proposals.append(
                TasteProposal(
                    measure: measure, proposed: proposed, current: written ?? accepted,
                    currentIsHandWritten: written != nil,
                    strength: strength(of: proposed, disliked: readings.disliked, constants: constants),
                    liked: readings.liked, disliked: readings.disliked, span: span, roomTypes: readings.roomTypes,
                    handEdits: evidence(for: measure, in: handEdits)))
        }
        return result
    }

    /// The value at percentile `p` (0 to 1) of `sorted`, which holds at least one value in ascending order.
    ///
    /// Linear interpolation between closest ranks: h = (n − 1)p, sorted[⌊h⌋] + (h − ⌊h⌋)(sorted[⌊h⌋+1] − sorted[⌊h⌋]).
    public static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        let rank = Double(sorted.count - 1) * p
        let below = Int(rank.rounded(.down))
        guard below + 1 < sorted.count else { return sorted[sorted.count - 1] }
        return sorted[below] + (rank - Double(below)) * (sorted[below + 1] - sorted[below])
    }

    /// What the samples say of one measure, each list sorted so that nothing depends on the samples' order.
    private struct Readings {
        var liked: [Double]
        var disliked: [Double]
        /// `nil` when no sample reads the measure.
        var span: ClosedRange<Double>?
        var roomTypes: [RoomType]

        init(of measure: TendencyMeasure, in samples: [TasteSample]) {
            let read = samples.compactMap { sample in sample.readings[measure].map { (sample: sample, value: $0) } }
            liked = read.filter { $0.sample.verdict == .liked }.map(\.value).sorted()
            disliked = read.filter { $0.sample.verdict == .disliked }.map(\.value).sorted()
            let values = read.map(\.value)
            if let least = values.min(), let greatest = values.max() { span = least...greatest }
            let judged = read.filter { $0.sample.verdict != .neutral }
            roomTypes = Set(judged.map(\.sample.roomType)).sorted { $0.rawValue < $1.rawValue }
        }
    }

    /// The target the liked readings point to; `nil` when they show no preference.
    private static func target(
        for measure: TendencyMeasure, liked: [Double], span: ClosedRange<Double>, constants: TasteConstants
    ) -> Tendency? {
        var lower = percentile(liked, constants.lowerPercentile) - Tendency.tolerance
        var upper = percentile(liked, constants.upperPercentile) + Tendency.tolerance
        let width = span.upperBound - span.lowerBound
        guard width > 0, upper - lower < constants.indifferenceShare * width else { return nil }
        // The readings' own spread decides whether they show a preference; a count's target then asks for whole numbers.
        if measure.unit == .count {
            let least = Tendency.wholeMinimum(lower)
            let most = Tendency.wholeMaximum(upper)
            guard least <= most else { return nil }
            lower = least - Tendency.tolerance
            upper = most + Tendency.tolerance
        }
        // A bound at the edge of what the unit can read asks for nothing, and past it no profile may set one.
        let proposed = Tendency(
            measure: measure,
            minimum: lower <= 0 ? nil : lower,
            maximum: measure.unit == .ratio && upper >= 1 ? nil : upper)
        return proposed.minimum == nil && proposed.maximum == nil ? nil : proposed
    }

    private static func strength(
        of proposed: Tendency, disliked: [Double], constants: TasteConstants
    ) -> TasteProposal.Strength {
        guard disliked.count >= constants.minimumDislikedToJudge, !disliked.isEmpty else { return .likedOnly }
        let outside = disliked.filter { !proposed.contains($0) }.count
        return Double(outside) >= constants.dislikedOutsideShare * Double(disliked.count) ? .supported : .weak
    }

    /// Whether two targets for one measure have the same bounds, within `Tendency.tolerance`.
    private static func isSame(_ first: Tendency, _ second: Tendency) -> Bool {
        func boundsMatch(_ first: Double?, _ second: Double?) -> Bool {
            switch (first, second) {
            case (nil, nil): true
            case (let first?, let second?): abs(first - second) <= Tendency.tolerance
            default: false
            }
        }
        return boundsMatch(first.minimum, second.minimum) && boundsMatch(first.maximum, second.maximum)
    }

    /// How `handEdits` moved `measure`; `nil` when none of them did.
    private static func evidence(for measure: TendencyMeasure, in handEdits: [HandEditSample]) -> HandEditEvidence? {
        var evidence = HandEditEvidence(raised: 0, lowered: 0, total: 0)
        for edit in handEdits {
            guard let before = edit.before[measure], let after = edit.after[measure] else { continue }
            evidence.total += 1
            if after > before + Tendency.tolerance { evidence.raised += 1 }
            if after < before - Tendency.tolerance { evidence.lowered += 1 }
        }
        return evidence.raised + evidence.lowered == 0 ? nil : evidence
    }
}
