import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A rating's words and stars (decision 1247).
struct TasteTextTests {
    @Test func starsAndLabels() {
        #expect(TasteText.stars(3) == "★★★☆☆")
        #expect(TasteText.stars(0) == "☆☆☆☆☆" && TasteText.stars(5) == "★★★★★")
        #expect(TasteText.menuTitle(1) == "1 Star" && TasteText.menuTitle(4) == "4 Stars")
        #expect(
            TasteText.accessibilityLabel(.stale(stars: 3, note: "Made-up note"))
                == "Rated 3 of 5 stars, before your edits")
        #expect(TasteText.accessibilityLabel(.current(stars: 3, note: "")) == "Rated 3 of 5 stars")
        #expect(TasteText.accessibilityLabel(.none) == "Not rated")
    }

    @Test func aNoteIsOneShortLine() {
        #expect(TasteRatings.Entry.note(from: "  Made up,\non two lines \n") == "Made up, on two lines")
        #expect(TasteRatings.Entry.note(from: String(repeating: "a", count: 600)).count == 500)
        #expect(TasteRatings.Entry.note(from: " \n ") == "")
    }

    // MARK: What the log shows

    @Test func countsAndSkippedLines() {
        #expect(
            TasteText.countsLine(TasteCounts(rated: 14, kept: 9, discarded: 5)) == "14 rated, 9 kept, 5 discarded")
        #expect(TasteText.skippedLine(0) == nil)
        #expect(TasteText.skippedLine(1) == "1 line of the taste log could not be read and is left out.")
        #expect(TasteText.skippedLine(2) == "2 lines of the taste log could not be read and are left out.")
    }

    @Test func rangesInWords() {
        func range(_ minimum: Double?, _ maximum: Double?, of measure: TendencyMeasure = .floated) -> String {
            TasteText.range(Tendency(measure: measure, minimum: minimum, maximum: maximum))
        }
        #expect(range(0.69, 0.81) == "69% to 81%")
        #expect(range(2 - 1e-9, nil, of: .rugs) == "at least 2")
        #expect(range(nil, 0.3) == "at most 30%")
        #expect(range(10, 20, of: .plants) == "10 to 20")
        // Liked readings that are all 1, and two that round alike.
        #expect(range(1 - 1e-9, 1 + 1e-9, of: .rugs) == "exactly 1")
        #expect(range(1 - 1e-9, 1 + 1e-9, of: .floated) == "exactly 100%")
        #expect(range(0.691, 0.694) == "about 69%")
        #expect(range(0.3048, 0.9144, of: .diningGap) == "1′ 0″ to 3′ 0″")
        #expect(
            TasteText.yourProfileSays(Tendency(measure: .floated, minimum: 0.5, maximum: nil))
                == "Your profile says 50% to any. It stays.")
    }

    @Test func aProposalsLines() {
        #expect(
            TasteText.handEditLine(HandEditEvidence(raised: 6, lowered: 0, total: 9), measure: .floated)
                == "After 6 of 9 designer runs you raised seats floated off the walls.")
        #expect(
            TasteText.handEditLine(HandEditEvidence(raised: 1, lowered: 2, total: 4), measure: .plants)
                == "After 2 of 4 designer runs you lowered plants, and after 1 you raised it.")
        #expect(
            TasteText.strengthLine(.supported, disliked: 6)
                == "Supported: at least half of the 6 disliked layouts miss it.")
        #expect(
            TasteText.strengthLine(.weak, disliked: 6) == "Weak: more than half of the 6 disliked layouts meet it too.")
        #expect(
            TasteText.strengthLine(.likedOnly, disliked: 1)
                == "From liked layouts alone: 1 disliked layout, too few to test it.")
        #expect(TasteText.roomTypesLine([.bedroom]) == "Only from bedrooms")
        #expect(
            TasteText.roomTypesLine([.bedroom, .diningRoom, .livingRoom])
                == "From bedrooms, dining rooms and living rooms")
    }

    // MARK: Settings' Taste tab

    private func proposal(
        liked: [Double], disliked: [Double] = [], current: Tendency? = nil, proposed: Tendency
    ) -> TasteProposal {
        let values = liked + disliked
        return TasteProposal(
            measure: proposed.measure, proposed: proposed, current: current, currentIsHandWritten: false,
            strength: .supported, liked: liked, disliked: disliked, span: (values.min() ?? 0)...(values.max() ?? 0),
            roomTypes: [.bedroom], handEdits: nil)
    }

    @Test func rangesAndLines() {
        let floated = Tendency(measure: .floated, minimum: 0.69, maximum: 0.81)
        #expect(
            TasteText.proposedCaption
                == "Targets for your personal profile, fitted from layouts you liked. Nothing changes until you accept "
                + "one; then the designer's prompts change from its next run. You can remove it below.")
        #expect(TasteText.noStore == "This launch keeps no taste history.")
        // A density as the style fit section writes it.
        let lamps = Tendency(measure: .lampsPerTenSquareMeters, minimum: 1, maximum: nil)
        #expect(TasteText.range(lamps) == "at least 0.93 per 100 sq ft")
        #expect(TasteText.range(lamps) == StyleFitText.target(lamps))
        #expect(TasteText.reading(0.3048, of: .diningGap) == "1′ 0″")
        #expect(
            TasteText.marksLine(proposal(liked: [0.6, 0.9], disliked: [0, 0.7], proposed: floated))
                == "2 liked layouts from 60% to 90% and 2 disliked layouts from 0% to 70%, on a line from 0% to 90%, "
                + "with 69% to 81% proposed.")
        #expect(
            TasteText.marksLine(proposal(liked: [1, 1], proposed: floated))
                == "2 liked layouts at 100%, on a line from 100% to 100%, with 69% to 81% proposed.")
        #expect(
            TasteText.replacesLine(Tendency(measure: .floated, minimum: 0.5, maximum: nil))
                == "You accepted at least 50% before. Accepting replaces it.")
        #expect(
            TasteText.fittedFrom(
                LearnedTargets.Target(
                    tendency: floated, acceptedAt: Date(timeIntervalSince1970: 0), liked: 10, disliked: 1,
                    roomTypes: [.bedroom])) == "From 10 liked and 1 disliked layout.")
        #expect(
            TasteText.skippedTarget(reason: "Made-up reason.", path: "taste/learned.json")
                == "Not used: Made-up reason. Remove it here, or change it by hand in taste/learned.json.")
        #expect(
            TasteText.learnedIgnored("learned.json is not used: it is not valid")
                == "learned.json is not used: it is not valid. None of its targets is used, and none can be accepted, "
                + "declined or removed here. Fix the file by hand, or delete the taste history with the accepted "
                + "targets.")
    }

    /// The log goes first, so a deletion that failed never says nothing was deleted when something was.
    @Test func aFailedDeletionSaysWhatIsGone() {
        func line(_ choices: Bool, _ ratings: Bool) -> String {
            TasteText.deletionFailed("Made up", choicesGone: choices, ratingsGone: ratings)
        }
        #expect(line(true, true) == "Your choices and ratings were deleted, but the rest was not finished: Made up.")
        #expect(line(true, false) == "Your choices were deleted, but your ratings were not: Made up.")
        #expect(line(false, false) == "The taste history was not deleted: Made up.")
    }

    @Test func measuresNotProposedAreListedInOrderWithReasons() throws {
        let proposed = Tendency(measure: .ceilingLightShare, minimum: nil, maximum: 0)
        let conflict = try #require(TasteConstants.standard.conflict(for: proposed))
        let result = TasteFitResult(
            proposals: [],
            dropped: [TasteDropped(measure: .ceilingLightShare, proposed: proposed, conflict: conflict)],
            silent: [.plants: .indifferent, .openFloor: .tooFewLiked(2), .rugs: .sameAsAccepted])
        let rows = TasteText.notProposed(result, accepted: [])
        let order = TendencyMeasure.allCases.filter { [.ceilingLightShare, .plants, .openFloor, .rugs].contains($0) }
        #expect(rows.map(\.measure) == order)
        #expect(
            rows.first { $0.measure == .ceilingLightShare }?.reason
                == "Your layouts point to at most 0%. \(conflict.reason)")
        #expect(rows.first { $0.measure == .plants }?.reason == "Your liked layouts show no preference.")
        // One with an accepted target is under Accepted alone, whatever the fit says of it now.
        let others = TasteText.notProposed(result, accepted: [.plants, .rugs, .ceilingLightShare])
        #expect(others.map(\.measure) == [.openFloor])
    }

    /// The Taste tab's line, in plain words (decision 1250).
    @Test func theAgreementInPlainWords() {
        func line(_ count: Int, _ rho: Double?, _ interval: RankCorrelation.Interval? = nil) -> String {
            TasteText.plainAgreementLine(
                TasteAgreement(
                    count: count, recomputed: 0, rho: rho, interval: interval, rules: [], rulesWithoutCorrelation: 0))
        }
        #expect(
            line(13, 0.56, .init(lower: 0.05, upper: 0.86))
                == "How well the score agrees with your stars: 0.56 on a scale of -1 to 1 (95% range 0.05 to 0.86), "
                + "from 13 layouts.")
        #expect(
            line(2, nil)
                == "How well the score agrees with your stars: not known yet. It takes 3 rated layouts, and you have 2."
        )
        #expect(
            line(4, nil)
                == "How well the score agrees with your stars: not known yet, since your 4 rated layouts all have the "
                + "same stars or the same score.")
    }

    /// A person using the app has no decisions log to look a number up in.
    @Test func noReasonCitesADecision() {
        for conflict in TasteConstants.standard.ruleConflicts {
            #expect(!conflict.reason.localizedCaseInsensitiveContains("decision"), "\(conflict.reason)")
        }
    }

    @Test func whyAMeasureHasNoProposal() {
        #expect(TasteText.silenceLine(.tooFewLiked(1)) == "1 liked layout to read it from; a proposal needs 8.")
        #expect(TasteText.silenceLine(.indifferent) == "Your liked layouts show no preference.")
        #expect(TasteText.silenceLine(.sameAsAccepted) == "You accepted this target already.")
        #expect(
            TasteText.silenceLine(.declined(revisitAt: 21))
                == "You declined it. It may return at 21 liked and disliked layouts.")
    }
}
