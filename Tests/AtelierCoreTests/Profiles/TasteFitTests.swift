import Foundation
import Testing

@testable import AtelierCore

/// `TasteFit` over made-up readings, and what accepting, declining and removing do to the learned targets (decisions
/// 1241 and 1242).
struct TasteFitTests {
    private static let date = Date(timeIntervalSince1970: 1_790_000_000)
    private static let likedFloated = [0.6, 0.65, 0.7, 0.7, 0.75, 0.75, 0.8, 0.8, 0.85, 0.9]
    private static let dislikedFloated = [0, 0.05, 0.1, 0.1, 0.2, 0.7]

    private func sample(
        _ verdict: TasteSample.Verdict, _ value: Double?, measure: TendencyMeasure = .floated,
        room: RoomType = .livingRoom
    ) -> TasteSample {
        TasteSample(
            digest: UUID().uuidString, verdict: verdict, roomType: room,
            readings: value.map { TendencyReadings([measure: $0]) } ?? TendencyReadings())
    }

    private func samples(
        liked: [Double], disliked: [Double] = [], measure: TendencyMeasure = .floated, room: RoomType = .livingRoom
    ) -> [TasteSample] {
        liked.map { sample(.liked, $0, measure: measure, room: room) }
            + disliked.map { sample(.disliked, $0, measure: measure, room: room) }
    }

    private func fit(
        _ samples: [TasteSample], handEdits: [HandEditSample] = [], handWritten: DesignProfile? = nil,
        learned: LearnedTargets? = nil
    ) -> TasteFitResult {
        TasteFit.fit(samples: samples, handEdits: handEdits, handWritten: handWritten, learned: learned)
    }

    /// The clear preference for floated seats most tests start from.
    private var clear: [TasteSample] { samples(liked: Self.likedFloated, disliked: Self.dislikedFloated) }

    private func isClose(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-12 } ?? false
    }

    // MARK: - The arithmetic

    @Test func percentileInterpolatesBetweenRanks() {
        let ranks = (1...10).map(Double.init)
        #expect(isClose(TasteFit.percentile(ranks, 0.2), 2.8))
        #expect(isClose(TasteFit.percentile(ranks, 0.8), 8.2))
        #expect(TasteFit.percentile(ranks, 0) == 1)
        #expect(TasteFit.percentile(ranks, 1) == 10)
        #expect(TasteFit.percentile([0.4], 0.2) == 0.4)
        #expect(TasteFit.percentile([0.4], 0.8) == 0.4)
    }

    @Test func tooFewLikedProposesNothing() {
        let result = fit(samples(liked: Array(Self.likedFloated.prefix(7)), disliked: Self.dislikedFloated))
        #expect(result.silent[.floated] == .tooFewLiked(7))
        #expect(result.silent[.lowness] == .tooFewLiked(0))
        #expect(result.proposals.isEmpty)
        #expect(result.dropped.isEmpty)
    }

    @Test func aClearPreferenceIsProposed() throws {
        let result = fit(clear)
        #expect(result.proposals.count == 1)
        let proposal = try #require(result.proposals.first)
        #expect(proposal.measure == .floated)
        #expect(proposal.proposed.measure == .floated)
        #expect(isClose(proposal.proposed.minimum, 0.69 - 1e-9))
        #expect(isClose(proposal.proposed.maximum, 0.81 + 1e-9))
        #expect(proposal.strength == .supported)
        #expect(proposal.current == nil && !proposal.currentIsHandWritten)
        #expect(proposal.liked == Self.likedFloated)
        #expect(proposal.disliked == Self.dislikedFloated)
        #expect(proposal.span == 0...0.9)
        #expect(proposal.sampleCount == 16)
        #expect(proposal.handEdits == nil)
        #expect(result.silent[.floated] == nil)
    }

    @Test func aPreferenceTheDislikesDoNotSupportIsWeak() {
        let result = fit(samples(liked: Self.likedFloated, disliked: [0.7, 0.72, 0.75, 0.78, 0.8, 0.1]))
        #expect(result.proposals.map(\.strength) == [.weak])
    }

    /// Half of the disliked samples outside the range is enough.
    @Test func halfTheDislikesOutsideSupportAPreference() {
        let result = fit(samples(liked: Self.likedFloated, disliked: [0.7, 0.72, 0.75, 0.1, 0.1, 0.2]))
        #expect(result.proposals.map(\.strength) == [.supported])
    }

    @Test func fewDislikesAreLikedOnly() {
        let result = fit(samples(liked: Self.likedFloated, disliked: [0, 0.05, 0.1, 0.1]))
        #expect(result.proposals.map(\.strength) == [.likedOnly])
    }

    @Test func anIndifferentMeasureProposesNothing() {
        let result = fit(samples(liked: (0..<10).map { Double($0 % 2) }))
        #expect(result.silent[.floated] == .indifferent)
        #expect(result.proposals.isEmpty)
    }

    /// The range must be narrower than 0.6 of the span: 0 to 0.65 of a span of 1 is not, and 0 to 0.55 is. A range from
    /// the unit's edge keeps its one other bound.
    @Test func theRangeMustBeNarrowerThanTheIndifferenceShare() throws {
        func liked(_ top: Double) -> [TasteSample] {
            samples(liked: [0, 0, 0, 0.3, 0.3, 0.3, 0.3, 0.3, top, top, top]) + [sample(.neutral, 1)]
        }
        let wide = fit(liked(0.65))
        #expect(wide.silent[.floated] == .indifferent)
        #expect(wide.proposals.isEmpty)
        let narrow = try #require(fit(liked(0.55)).proposals.first?.proposed)
        #expect(narrow.minimum == nil)
        #expect(isClose(narrow.maximum, 0.55 + 1e-9))
    }

    /// Five dislikes are enough to judge by, and two of five outside the range are too few.
    @Test func fiveDislikesJudgeAPreference() {
        let supported = fit(samples(liked: Self.likedFloated, disliked: [0, 0.05, 0.1, 0.1, 0.2]))
        #expect(supported.proposals.map(\.strength) == [.supported])
        let weak = fit(samples(liked: Self.likedFloated, disliked: [0.7, 0.72, 0.75, 0.1, 0.1]))
        #expect(weak.proposals.map(\.strength) == [.weak])
    }

    /// Every layout reading the same says nothing about what the owner prefers.
    @Test func aSpanOfZeroIsIndifferent() {
        let result = fit(samples(liked: Array(repeating: 0.5, count: 9), disliked: [0.5, 0.5]))
        #expect(result.silent[.floated] == .indifferent)
    }

    /// A neutral layout widens the span, which can make a range narrow enough, and is not counted as a sample.
    @Test func neutralSamplesCountTowardTheSpanAlone() throws {
        // The range is 0.1 wide: all of the liked samples' own span, and an eighth of the span with the neutral one.
        let narrow = samples(liked: [0.7, 0.7, 0.7, 0.7, 0.8, 0.8, 0.8, 0.8])
        #expect(fit(narrow).silent[.floated] == .indifferent)
        let widened = fit(narrow + [sample(.neutral, 0, room: .bedroom)])
        let proposal = try #require(widened.proposals.first)
        #expect(proposal.span == 0...0.8)
        #expect(proposal.sampleCount == 8)
        #expect(proposal.roomTypes == [.livingRoom])
    }

    /// A bound at the edge of the unit is left open, so the target is one a profile may hold.
    @Test func aBoundAtTheUnitsEdgeIsOpen() throws {
        let high = fit(samples(liked: Array(repeating: 1, count: 8), disliked: [0, 0.2]))
        let ratio = try #require(high.proposals.first?.proposed)
        #expect(isClose(ratio.minimum, 1 - 1e-9))
        #expect(ratio.maximum == nil)

        let none = fit(samples(liked: Array(repeating: 0, count: 8), disliked: [1, 3], measure: .plants))
        let count = try #require(none.proposals.first?.proposed)
        #expect(count.minimum == nil)
        #expect(count.maximum == 1e-9)

        // A count has no upper edge, so 1 and more keep their maximum.
        let some = fit(samples(liked: Array(repeating: 2, count: 8), disliked: [0, 5], measure: .plants))
        #expect(isClose(some.proposals.first?.proposed.maximum, 2 + 1e-9))

        for proposal in high.proposals + none.proposals + some.proposals {
            let learned = LearnedTargets().accepting(proposal, at: Self.date)
            #expect(throws: Never.self) { try learned.validated() }
        }
    }

    @Test func aNilReadingCountsForNothing() {
        let unread = (0..<3).map { _ in sample(.liked, nil) }
        let eight = samples(liked: Array(Self.likedFloated.prefix(8)), disliked: Self.dislikedFloated)
        #expect(fit(eight + unread).proposals.map(\.liked.count) == [8])
        let seven = samples(liked: Array(Self.likedFloated.prefix(7)), disliked: Self.dislikedFloated)
        #expect(fit(seven + unread).silent[.floated] == .tooFewLiked(7))
    }

    @Test func theSamplesOrderChangesNothing() {
        let mixed =
            clear + samples(liked: Self.likedFloated, disliked: Self.dislikedFloated, room: .bedroom)
            + samples(liked: Self.likedFloated, disliked: Self.dislikedFloated, measure: .lowness, room: .diningRoom)
            + samples(liked: Array(repeating: 0, count: 9), disliked: [0.5, 1], measure: .ceilingLightShare)
        let expected = fit(mixed)
        #expect(expected.proposals.map(\.measure) == [.floated, .lowness])
        #expect(expected.proposals.first?.roomTypes == [.bedroom, .livingRoom])
        #expect(expected.dropped.count == 1)
        #expect(fit(mixed.reversed()) == expected)
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<5 { #expect(fit(mixed.shuffled(using: &generator)) == expected) }
    }

    /// Every measure is proposed, dropped or silent, and only one of them.
    @Test func everyMeasureIsAccountedForOnce() {
        let result = fit(
            clear + samples(liked: Array(repeating: 0, count: 9), disliked: [0.5, 1], measure: .ceilingLightShare))
        let found = result.proposals.map(\.measure) + result.dropped.map(\.measure) + Array(result.silent.keys)
        #expect(found.count == TendencyMeasure.allCases.count)
        #expect(Set(found) == Set(TendencyMeasure.allCases))
    }

    // MARK: - Rules, rooms and what the owner has said

    @Test func aTargetARuleMarksDownIsDropped() throws {
        for measure in [TendencyMeasure.ceilingLightShare, .lampsPerTenSquareMeters] {
            let result = fit(samples(liked: Array(repeating: 0, count: 9), disliked: [0.5, 1], measure: measure))
            let dropped = try #require(result.dropped.first)
            #expect(result.dropped.count == 1)
            #expect(dropped.measure == measure)
            #expect(dropped.conflict.ruleID == "lightingLayers")
            #expect(result.proposals.isEmpty)
        }
    }

    /// The 20th percentile of 0, 0 and seven 1s is 0.6, and only one turned rug or more meets it (decision 1671).
    @Test func aFractionalCountDoesNotPassTheRugRule() throws {
        let result = fit(samples(liked: [0, 0, 1, 1, 1, 1, 1, 1, 1], measure: .rugsOffDirections))
        #expect(result.proposals.isEmpty)
        #expect(result.dropped.map(\.measure) == [.rugsOffDirections])
        #expect(result.dropped.first?.conflict.ruleID == "alignment")
        #expect(isClose(result.dropped.first?.proposed.minimum, 1 - 1e-9))
    }

    /// The 80th percentile of six 1s and two 2s is 1.6: a count's bounds are rounded inward, to what the range already
    /// held (decision 1671).
    @Test func aCountsBoundsAreWholeNumbers() throws {
        let result = fit(
            samples(liked: [1, 1, 1, 1, 1, 1, 2, 2], measure: .rugs) + [sample(.neutral, 0, measure: .rugs)])
        let proposed = try #require(result.proposals.first?.proposed)
        #expect(proposed.measure == .rugs)
        #expect(proposed.contains(1) && !proposed.contains(0) && !proposed.contains(2))
        #expect(isClose(proposed.minimum, 1 - 1e-9))
        #expect(isClose(proposed.maximum, 1 + 1e-9))
        // Rounding does not make a preference of readings that show none: 0.4 to 1 is 0.6 of a span of 1.
        let even = fit(samples(liked: [0, 0, 1, 1, 1, 1, 1, 1], measure: .plants))
        #expect(even.silent[.plants] == .indifferent)
        // A density is no count, and keeps its fraction.
        let lamps = fit(
            samples(liked: [1, 1, 1, 1, 1, 1, 2, 2], measure: .lampsPerTenSquareMeters)
                + [sample(.neutral, 0, measure: .lampsPerTenSquareMeters)])
        #expect(isClose(lamps.proposals.first?.proposed.maximum, 1.6 + 1e-9))
    }

    @Test func aConflictIsReadFromTheBoundItNames() {
        var constants = TasteConstants.standard
        func share(_ minimum: Double?, _ maximum: Double?) -> Tendency {
            Tendency(measure: .ceilingLightShare, minimum: minimum, maximum: maximum)
        }
        #expect(constants.conflict(for: share(nil, 0)) != nil)
        #expect(constants.conflict(for: share(nil, 1e-9)) != nil)
        #expect(constants.conflict(for: share(nil, 0.2)) == nil)
        #expect(constants.conflict(for: share(0.2, nil)) == nil)
        #expect(constants.conflict(for: Tendency(measure: .plants, minimum: nil, maximum: 0)) == nil)

        constants.ruleConflicts = [
            TasteRuleConflict(
                measure: .ceilingLightShare, maximumAtMost: nil, minimumAtLeast: 0.9, ruleID: "madeUp",
                reason: "Made up.")
        ]
        #expect(constants.conflict(for: share(0.9 - 1e-9, nil))?.ruleID == "madeUp")
        #expect(constants.conflict(for: share(0.8, 1)) == nil)
        #expect(constants.conflict(for: share(nil, 0)) == nil)
    }

    /// Each limit of the table's coverage, wall and rug rows, from both sides.
    @Test func theRulesLimitsAreInTheTable() {
        func ruleID(_ measure: TendencyMeasure, _ minimum: Double?, _ maximum: Double?) -> RuleID? {
            TasteConstants.standard.conflict(for: Tendency(measure: measure, minimum: minimum, maximum: maximum))?
                .ruleID
        }
        let coverage = RuleConstants.standard.floorCoverageAcceptable
        #expect(ruleID(.openFloor, 1 - coverage.lowerBound, nil) == "furnitureScale")
        #expect(ruleID(.openFloor, 0.85 - 1e-9, 0.95) == "furnitureScale")
        #expect(ruleID(.openFloor, 0.84, nil) == nil)
        #expect(ruleID(.openFloor, nil, 1 - coverage.upperBound) == "furnitureScale")
        #expect(ruleID(.openFloor, 0.2, 0.4 + 1e-9) == "furnitureScale")
        #expect(ruleID(.openFloor, nil, 0.41) == nil)
        #expect(ruleID(.openFloor, 0.5, 0.8) == nil)

        #expect(ruleID(.tallPiecesAgainstWalls, nil, 0) == "wallAnchoring")
        #expect(ruleID(.tallPiecesAgainstWalls, nil, 1e-9) == "wallAnchoring")
        #expect(ruleID(.tallPiecesAgainstWalls, nil, 0.05) == nil)
        #expect(ruleID(.tallPiecesAgainstWalls, 1, nil) == nil)

        #expect(ruleID(.rugsOffDirections, 1, nil) == "alignment")
        #expect(ruleID(.rugsOffDirections, 1 - 1e-9, 2) == "alignment")
        // A count's minimum asks for the next whole number, so any above 0 asks for a turned rug (decision 1671).
        #expect(ruleID(.rugsOffDirections, 0.6, 1) == "alignment")
        #expect(ruleID(.rugsOffDirections, 0, nil) == nil)
        #expect(ruleID(.rugsOffDirections, 1e-9, nil) == nil)
        #expect(ruleID(.rugsOffDirections, nil, 0) == nil)

        // `alignment` passes a piece on a 45° step.
        #expect(ruleID(.angledPieces, 1, nil) == nil)
    }

    /// The coverage row says the rule's own numbers.
    @Test func theCoverageReasonNamesTheRulesEnds() throws {
        let row = try #require(TasteConstants.standard.ruleConflicts.first { $0.measure == .openFloor })
        #expect(
            row.reason == "Furniture scale scores 0 when furniture covers 15% of the floor or less, or 60% or more.")
    }

    /// A rule's conflict is said whatever the owner said of the measure before.
    @Test func aConflictComesBeforeWhatTheOwnerSaid() throws {
        let dark = samples(liked: Array(repeating: 0, count: 9), disliked: [0.5, 1], measure: .ceilingLightShare)
        let dropped = try #require(fit(dark).dropped.first)
        var accepted = LearnedTargets()
        accepted.targets = [
            LearnedTargets.Target(
                tendency: dropped.proposed, acceptedAt: Self.date, liked: 9, disliked: 2, roomTypes: [.livingRoom])
        ]
        var declined = LearnedTargets()
        declined.declined = [
            LearnedTargets.Declined(proposed: dropped.proposed, sampleCount: 11, declinedAt: Self.date)
        ]
        for learned in [accepted, declined] {
            let result = fit(dark, learned: learned)
            #expect(result.dropped == [dropped])
            #expect(result.silent[.ceilingLightShare] == nil)
        }
    }

    /// The table names rules the catalog holds.
    @Test func everyConflictNamesARule() {
        let rules = Set(RuleCatalog.standard.rules.map(\.id))
        for conflict in TasteConstants.standard.ruleConflicts { #expect(rules.contains(conflict.ruleID)) }
    }

    @Test func oneRoomTypeIsSaid() throws {
        let bedrooms = samples(liked: Self.likedFloated, disliked: Self.dislikedFloated, room: .bedroom)
        let proposal = try #require(fit(bedrooms).proposals.first)
        #expect(proposal.roomTypes == [.bedroom])
        #expect(proposal.isSingleRoomType)
        let mixed = try #require(fit(bedrooms + clear).proposals.first)
        #expect(!mixed.isSingleRoomType)
    }

    @Test func aHandWrittenTargetIsCurrent() throws {
        let file = PlaybookTestSupport.supportRoot.appendingPathComponent("taste/personal-floated.md")
        let personal = try DesignProfile.parse(String(contentsOf: file, encoding: .utf8), path: file.path)
        var learned = LearnedTargets()
        learned.targets = [
            LearnedTargets.Target(
                tendency: Tendency(measure: .floated, minimum: 0.2, maximum: nil), acceptedAt: Self.date, liked: 8,
                disliked: 0, roomTypes: [.livingRoom])
        ]
        let written = try #require(fit(clear, handWritten: personal, learned: learned).proposals.first)
        #expect(written.current?.minimum == 0.5)
        #expect(written.currentIsHandWritten)
        let accepted = try #require(fit(clear, learned: learned).proposals.first)
        #expect(accepted.current?.minimum == 0.2)
        #expect(!accepted.currentIsHandWritten)
    }

    @Test func anAcceptedSameTargetIsSilent() throws {
        let proposal = try #require(fit(clear).proposals.first)
        let learned = LearnedTargets().accepting(proposal, at: Self.date)
        let again = fit(clear, learned: learned)
        #expect(again.silent[.floated] == .sameAsAccepted)
        #expect(again.proposals.isEmpty)
        // Other readings propose another target, which is shown beside the accepted one.
        let moved = fit(clear + samples(liked: [0.9, 0.9, 0.9]), learned: learned)
        #expect(moved.proposals.first?.current == proposal.proposed)
    }

    /// An accepted target the samples fit again is the same one, though a later proposal for the measure was declined.
    @Test func anAcceptedTargetComesBeforeALaterDecline() throws {
        let first = try #require(fit(clear).proposals.first)
        let second = try #require(fit(clear + samples(liked: [0.9, 0.9, 0.9])).proposals.first)
        let learned = LearnedTargets().accepting(first, at: Self.date).declining(second, at: Self.date)
        #expect(learned.declined.count == 1)
        #expect(fit(clear, learned: learned).silent[.floated] == .sameAsAccepted)
    }

    /// Two targets are the same within the tolerance, and never when only one of them has a bound.
    @Test func theSameTargetIsToldWithinTheTolerance() throws {
        let proposed = try #require(fit(clear).proposals.first?.proposed)
        func silence(minimum: Double?, maximum: Double?) -> TasteSilence? {
            var learned = LearnedTargets()
            learned.targets = [
                LearnedTargets.Target(
                    tendency: Tendency(measure: .floated, minimum: minimum, maximum: maximum), acceptedAt: Self.date,
                    liked: 10, disliked: 6, roomTypes: [.livingRoom])
            ]
            return fit(clear, learned: learned).silent[.floated]
        }
        let minimum = try #require(proposed.minimum)
        let maximum = try #require(proposed.maximum)
        #expect(silence(minimum: minimum + 5e-10, maximum: maximum - 5e-10) == .sameAsAccepted)
        #expect(silence(minimum: minimum + 5e-9, maximum: maximum) == nil)
        #expect(silence(minimum: nil, maximum: maximum) == nil)
        #expect(silence(minimum: minimum, maximum: nil) == nil)
    }

    @Test func aDeclinedProposalWaitsForFiveMoreSamples() throws {
        let proposal = try #require(fit(clear).proposals.first)
        let learned = LearnedTargets().declining(proposal, at: Self.date)
        #expect(learned.declined.first?.sampleCount == 16)
        let twenty = clear + samples(liked: [], disliked: [0.1, 0.1, 0.1, 0.1])
        #expect(fit(twenty, learned: learned).silent[.floated] == .declined(revisitAt: 21))
        let neutral = twenty + [sample(.neutral, 0.1)]
        #expect(fit(neutral, learned: learned).silent[.floated] == .declined(revisitAt: 21))
        #expect(fit(twenty + [sample(.disliked, 0.1)], learned: learned).proposals.count == 1)
    }

    @Test func handEditsAreEvidenceOnly() throws {
        func edit(_ before: Double?, _ after: Double?) -> HandEditSample {
            HandEditSample(before: sample(.neutral, before).readings, after: sample(.neutral, after).readings)
        }
        let raising = (0..<9).map { _ in edit(0.2, 0.8) }
        let without = try #require(fit(clear).proposals.first)
        var proposal = try #require(fit(clear, handEdits: raising).proposals.first)
        #expect(proposal.handEdits == HandEditEvidence(raised: 9, lowered: 0, total: 9))
        proposal.handEdits = nil
        #expect(proposal == without)

        // One lowers it, one leaves it, and one cannot read it afterward.
        let mixed = raising + [edit(0.8, 0.2), edit(0.5, 0.5), edit(0.5, nil)]
        #expect(
            fit(clear, handEdits: mixed).proposals.first?.handEdits
                == HandEditEvidence(raised: 9, lowered: 1, total: 11))
        #expect(fit(clear, handEdits: [edit(0.5, 0.5)]).proposals.first?.handEdits == nil)
    }

    // MARK: - Accepting, declining and removing

    @Test func acceptingDecliningAndRemovingKeepHistory() throws {
        let both = clear + samples(liked: Self.likedFloated, disliked: Self.dislikedFloated, measure: .lowness)
        let proposals = fit(both).proposals
        #expect(proposals.map(\.measure) == [.floated, .lowness])
        let accepted = LearnedTargets().accepting(proposals[0], at: Self.date)
        #expect(accepted.targets.first?.liked == 10)
        #expect(accepted.targets.first?.disliked == 6)
        #expect(accepted.targets.first?.roomTypes == [.livingRoom])
        #expect(accepted.targets.first?.acceptedAt == Self.date)
        let learned = accepted.declining(proposals[1], at: Self.date).removing(.floated, at: Self.date)
        #expect(learned.targets.isEmpty)
        #expect(learned.declined.count == 1)
        #expect(learned.history.map(\.action) == [.accepted, .declined, .removed])
        #expect(learned.history.last?.tendency == proposals[0].proposed)
        #expect(learned.removing(.floated, at: Self.date) == learned)
    }

    /// A measure has at most one target and one declined proposal, and accepting ends a decline.
    @Test func acceptingReplacesATargetAndEndsADecline() throws {
        let first = try #require(fit(clear).proposals.first)
        let second = try #require(fit(clear + samples(liked: [0.9, 0.9, 0.9])).proposals.first)
        let declined = LearnedTargets().declining(first, at: Self.date).declining(second, at: Self.date)
        #expect(declined.declined.map(\.proposed) == [second.proposed])
        let accepted = declined.accepting(first, at: Self.date).accepting(second, at: Self.date)
        #expect(accepted.declined.isEmpty)
        #expect(accepted.targets.map(\.tendency) == [second.proposed])
        #expect(accepted.history.count == 4)
        // Declining a later proposal keeps the target accepted before it.
        #expect(accepted.declining(first, at: Self.date).targets == accepted.targets)
    }
}
