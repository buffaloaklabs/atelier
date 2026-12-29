import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The log's events as samples: which event decides a layout (decision 1245).
struct TasteEvidenceTests {
    private static let start = Date(timeIntervalSince1970: 1_797_000_000)

    /// A snapshot whose readings tell it from another of the same digest.
    private static func snapshot(_ digest: String, plants: Double = 1) -> TasteSnapshot {
        TasteSnapshot(
            digest: digest, profileID: nil, readings: TendencyReadings([.plants: plants]), plainScore: 0.8,
            ruleScores: [:])
    }

    private static func event(
        _ kind: TasteEvent.Kind, hour: Double, house: String = "house", room: String = "living",
        roomType: RoomType = .livingRoom, variant: String? = nil
    ) -> TasteEvent {
        TasteEvent(
            date: start.addingTimeInterval(hour * 3600), house: house, room: room, roomType: roomType,
            variant: variant, kind: kind)
    }

    private static func kept(
        _ digest: String, hour: Double, variant: String = "japandi-1", house: String = "house", run: String = "run-1"
    ) -> TasteEvent {
        event(.kept(snapshot(digest), run: run), hour: hour, house: house, variant: variant)
    }

    private static func discarded(
        _ digest: String, hour: Double, variant: String = "japandi-1", house: String = "house", run: String = "run-1"
    ) -> TasteEvent {
        event(.discarded(snapshot(digest), run: run), hour: hour, house: house, variant: variant)
    }

    private static func rated(_ digest: String, _ stars: Int?, hour: Double) -> TasteEvent {
        event(.rated(TasteEvent.Rating(stars: stars, note: "", snapshot: snapshot(digest))), hour: hour)
    }

    /// Each sample as its digest and verdict.
    private static func verdicts(_ events: [TasteEvent]) -> [String] {
        TasteEvidence.samples(from: events).map { "\($0.digest) \($0.verdict.rawValue)" }
    }

    @Test func oneSamplePerDigestAndTheRatingWins() {
        #expect(
            Self.verdicts([Self.kept("a", hour: 0), Self.rated("a", 2, hour: 1), Self.discarded("a", hour: 2)])
                == ["a disliked"])
        // The stars win over a later deletion too.
        #expect(Self.verdicts([Self.rated("a", 5, hour: 0), Self.discarded("a", hour: 1)]) == ["a liked"])
        #expect(Self.verdicts([Self.rated("a", 5, hour: 0), Self.rated("a", 2, hour: 1)]) == ["a disliked"])
        let cleared = [Self.rated("a", 4, hour: 1), Self.rated("a", nil, hour: 2)]
        #expect(Self.verdicts([Self.kept("a", hour: 0)] + cleared) == ["a liked"])
        #expect(Self.verdicts([Self.discarded("a", hour: 0)] + cleared) == ["a disliked"])
        #expect(Self.verdicts(cleared).isEmpty)
        #expect(Self.verdicts([Self.rated("a", 3, hour: 0)]) == ["a neutral"])
    }

    @Test(arguments: zip(1...5, ["disliked", "disliked", "neutral", "liked", "liked"]))
    func eachStarHasItsVerdict(stars: Int, verdict: String) {
        #expect(Self.verdicts([Self.rated("a", stars, hour: 0)]) == ["a \(verdict)"])
    }

    /// Kept as made at its first hand edit, then deleted as edited: one result, disliked, and not one of each.
    @Test func aResultKeptAndThenDeletedIsOneDislikedSample() {
        let events = [Self.kept("made", hour: 0), Self.discarded("edited", hour: 1)]
        #expect(Self.verdicts(events) == ["edited disliked"])
        #expect(TasteEvidence.counts(from: events) == TasteCounts(rated: 0, kept: 0, discarded: 1))
        // Stars on the layout as made still judge that layout.
        #expect(Self.verdicts(events + [Self.rated("made", 4, hour: 0.5)]) == ["edited disliked", "made liked"])
    }

    /// Another variant, run, house or room is another result, whose event stands.
    @Test func anotherResultsDeletionLeavesAKeptOne() {
        for deleted in [
            Self.discarded("b", hour: 1, variant: "japandi-2"), Self.discarded("b", hour: 1, house: "other"),
            Self.discarded("b", hour: 1, run: "run-2"),
            Self.event(
                .discarded(Self.snapshot("b"), run: "run-1"), hour: 1, room: "bedroom", variant: "japandi-1"),
        ] {
            #expect(Self.verdicts([Self.kept("a", hour: 0), deleted]) == ["a liked", "b disliked"])
        }
    }

    /// Two results with one digest: the later event decides.
    @Test func theLatestEventOfADigestDecides() {
        let kept = Self.kept("a", hour: 0, variant: "japandi-1")
        let discarded = Self.discarded("a", hour: 1, variant: "japandi-2")
        #expect(Self.verdicts([kept, discarded]) == ["a disliked"])
        #expect(Self.verdicts([discarded, kept]) == ["a disliked"])
    }

    /// Dates decide, not the lines' order; the later line decides between two with one date.
    @Test func latestIsByDateAndThenByLine() {
        #expect(Self.verdicts([Self.rated("a", 2, hour: 5), Self.rated("a", 5, hour: 1)]) == ["a disliked"])
        #expect(Self.verdicts([Self.rated("a", nil, hour: 5), Self.rated("a", 5, hour: 1)]).isEmpty)
        #expect(Self.verdicts([Self.discarded("b", hour: 5), Self.kept("a", hour: 1)]) == ["b disliked"])
        #expect(Self.verdicts([Self.rated("a", 2, hour: 1), Self.rated("a", 5, hour: 1)]) == ["a liked"])
        #expect(Self.verdicts([Self.kept("a", hour: 1), Self.discarded("b", hour: 1)]) == ["b disliked"])
        #expect(Self.verdicts([Self.discarded("b", hour: 1), Self.kept("a", hour: 1)]) == ["a liked"])
    }

    @Test func aSampleHasTheDecidingEventsReadingsAndRoomType() {
        let kept = Self.event(
            .kept(Self.snapshot("a", plants: 1), run: "run-1"), hour: 0, roomType: .livingRoom, variant: "japandi-1")
        let rated = Self.event(
            .rated(TasteEvent.Rating(stars: 5, note: "", snapshot: Self.snapshot("a", plants: 2))), hour: 1,
            roomType: .bedroom)
        #expect(
            TasteEvidence.samples(from: [kept, rated]) == [
                TasteSample(
                    digest: "a", verdict: .liked, roomType: .bedroom, readings: TendencyReadings([.plants: 2]))
            ])
    }

    @Test func countsAreByDigestAfterPrecedence() {
        let events = [
            Self.kept("a", hour: 0, variant: "v1"), Self.rated("a", 2, hour: 1),
            Self.rated("b", 3, hour: 0),
            Self.kept("c", hour: 0, variant: "v3"), Self.rated("c", 4, hour: 1), Self.rated("c", nil, hour: 2),
            Self.kept("d", hour: 0, variant: "v4"),
            Self.kept("e", hour: 0, variant: "v5"), Self.discarded("f", hour: 1, variant: "v5"),
            Self.rated("g", 5, hour: 0), Self.rated("g", nil, hour: 1),
        ]
        #expect(TasteEvidence.counts(from: events) == TasteCounts(rated: 2, kept: 2, discarded: 1))
        #expect(TasteEvidence.samples(from: events).count == 5)
        #expect(TasteEvidence.counts(from: []) == TasteCounts(rated: 0, kept: 0, discarded: 0))
    }

    /// Sorted by digest, whatever the log's order.
    /// A product shown again takes back the dismissal of its kind and maker, the one judged as it is first (decision
    /// 2101).
    @Test func aProductShownAgainTakesItsDismissalBack() {
        func product(_ maker: String?, _ typicalOf: [String] = []) -> TasteEvent.Product {
            TasteEvent.Product(kind: .sofa, maker: maker, typicalOf: typicalOf)
        }
        let dismissals = [
            Self.event(.suggestionDismissed(product("Made-Up A", ["japandi"])), hour: 1),
            Self.event(.suggestionDismissed(product("Made-Up A")), hour: 2),
            Self.event(.suggestionDismissed(product("Made-Up B")), hour: 3),
        ]
        func left(_ again: TasteEvent) -> [TasteEvent.Product] {
            TasteEvidence.dismissedProducts(from: dismissals + [again])
        }
        #expect(
            left(Self.event(.suggestionShownAgain(product("Made-Up A", ["japandi"])), hour: 4, house: "other"))
                == [product("Made-Up A"), product("Made-Up B")])
        // Judged again in between, or shown again before it was dismissed, or never dismissed.
        #expect(
            left(Self.event(.suggestionShownAgain(product("Made-Up B", ["retro"])), hour: 4))
                == [product("Made-Up A", ["japandi"]), product("Made-Up A")])
        #expect(left(Self.event(.suggestionShownAgain(product("Made-Up B")), hour: 0)).count == 3)
        #expect(left(Self.event(.suggestionShownAgain(product("Made-Up C")), hour: 4)).count == 3)
    }

    @Test func samplesAreSortedByDigest() {
        let events = ["d", "a", "c", "b", "e"].map { Self.rated($0, 4, hour: 0) }
        #expect(TasteEvidence.samples(from: events).map(\.digest) == ["a", "b", "c", "d", "e"])
        #expect(TasteEvidence.samples(from: events) == TasteEvidence.samples(from: events.reversed()))
    }

    /// Oldest first, and no event of another kind.
    @Test func handEditsBecomeSamples() {
        func edited(_ plants: Double, hour: Double) -> TasteEvent {
            Self.event(
                .handEdited(
                    TasteEvent.HandEdit(
                        run: "run-1", before: TendencyReadings([.plants: 0]),
                        after: TendencyReadings([.plants: plants]), operations: ["move"], itemKinds: [.sofa])),
                hour: hour)
        }
        let events = [edited(3, hour: 2), Self.kept("a", hour: 0), edited(1, hour: 1), edited(4, hour: 2)]
        #expect(
            TasteEvidence.handEdits(from: events)
                == [1, 3, 4].map {
                    HandEditSample(
                        before: TendencyReadings([.plants: 0]), after: TendencyReadings([.plants: $0]))
                })
        #expect(TasteEvidence.samples(from: [edited(3, hour: 2)]).isEmpty)
    }
}
