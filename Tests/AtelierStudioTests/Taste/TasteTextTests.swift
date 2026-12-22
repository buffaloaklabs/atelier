import AtelierCore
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
        #expect(range(0.69, 0.81) == "0.69 to 0.81")
        #expect(range(2 - 1e-9, nil, of: .rugs) == "at least 2")
        #expect(range(nil, 0.3) == "at most 0.3")
        #expect(range(10, 20, of: .plants) == "10 to 20")
        // Liked readings that are all 1, and two that round alike.
        #expect(range(1 - 1e-9, 1 + 1e-9, of: .rugs) == "exactly 1")
        #expect(range(0.691, 0.694) == "about 0.69")
        #expect(range(0.3048, 0.9144, of: .diningGap) == "1′ 0″ to 3′ 0″")
        #expect(
            TasteText.yourProfileSays(Tendency(measure: .floated, minimum: 0.5, maximum: nil))
                == "Your profile says 0.5 to any. It stays.")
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

    @Test func whyAMeasureHasNoProposal() {
        #expect(TasteText.silenceLine(.tooFewLiked(1)) == "1 liked layout to read it from; a proposal needs 8.")
        #expect(TasteText.silenceLine(.indifferent) == "Your liked layouts show no preference.")
        #expect(TasteText.silenceLine(.sameAsAccepted) == "You accepted this target already.")
        #expect(
            TasteText.silenceLine(.declined(revisitAt: 21))
                == "You declined it. It may return at 21 liked and disliked layouts.")
    }
}
