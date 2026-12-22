import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The soft score and the rules against the stars, over made-up ratings (decision 1249).
struct TasteAgreementTests {
    private static let start = Date(timeIntervalSince1970: 1_797_000_000)

    private static func snapshot(_ digest: String, score: Double, rules: [String: Double] = [:]) -> TasteSnapshot {
        TasteSnapshot(
            digest: digest, profileID: nil, readings: TendencyReadings(), plainScore: score, ruleScores: rules)
    }

    private static func rated(
        _ digest: String, _ stars: Int?, score: Double, rules: [String: Double] = [:], hour: Double = 0
    ) -> TasteEvent {
        TasteEvent(
            date: start.addingTimeInterval(hour * 3600), house: "house", room: "living", roomType: .livingRoom,
            kind: .rated(
                TasteEvent.Rating(stars: stars, note: "", snapshot: snapshot(digest, score: score, rules: rules))))
    }

    @Test func latestRatingPerDigestAndRecomputedWins() {
        let events = [
            // Rated 5, and then 1.
            Self.rated("a", 1, score: 0.1, hour: 2), Self.rated("a", 5, score: 0.1),
            Self.rated("b", 2, score: 0.9), Self.rated("c", 3, score: 0.3),
            Self.rated("cleared", 5, score: 0), Self.rated("cleared", nil, score: 0, hour: 1),
            TasteEvent(
                date: Self.start, house: "house", room: "living", roomType: .livingRoom, variant: "japandi-1",
                kind: .kept(Self.snapshot("kept", score: 0), run: "run-1")),
        ]
        let logged = TasteAgreement.measure(events: events) { _ in nil }
        #expect(logged.count == 3 && logged.recomputed == 0)
        // Stars 1, 2, 3 against 0.1, 0.9, 0.3.
        #expect(logged.rho == 0.5)

        var asked: [String] = []
        let fresh = TasteAgreement.measure(events: events) { event in
            guard case .rated(let rating) = event.kind else { return nil }
            asked.append(rating.snapshot.digest)
            return switch rating.snapshot.digest {
            case "b": Self.snapshot("b", score: 0.2)
            // Another layout than the one rated.
            case "c": Self.snapshot("another", score: 0)
            default: nil
            }
        }
        #expect(asked == ["a", "b", "c"])
        #expect(fresh.count == 3 && fresh.recomputed == 1)
        #expect(fresh.rho == 1)
        #expect(fresh.interval == RankCorrelation.bootstrap([0.1, 0.2, 0.3], [1, 2, 3]))
    }

    @Test func rulesSortedLowestFirst() {
        let events = (1...4).map { stars in
            let up = Double(stars) / 10
            var rules = ["with": up, "against": 1 - up, "alsoWith": up, "flat": 0.5]
            // Judged in two layouts, too few, and in three.
            if stars > 2 { rules["rare"] = up }
            if stars > 1 { rules["three"] = 1 - up }
            return Self.rated("\(stars)", stars, score: up, rules: rules)
        }
        let agreement = TasteAgreement.measure(events: events) { _ in nil }
        #expect(
            agreement.rules == [
                TasteAgreement.RuleLine(ruleID: "against", rho: -1, count: 4),
                TasteAgreement.RuleLine(ruleID: "three", rho: -1, count: 3),
                TasteAgreement.RuleLine(ruleID: "alsoWith", rho: 1, count: 4),
                TasteAgreement.RuleLine(ruleID: "with", rho: 1, count: 4),
            ])
        // "flat" scores every layout the same; "rare" judges too few to count.
        #expect(agreement.rulesWithoutCorrelation == 1)
    }

    @Test func theLineSaysWhatThereIs() {
        func line(count: Int, rho: Double?) -> String {
            TasteText.agreementLine(
                TasteAgreement(
                    count: count, recomputed: 12, rho: rho,
                    interval: rho.map { _ in RankCorrelation.Interval(lower: 0.171, upper: 0.619) }, rules: [],
                    rulesWithoutCorrelation: 0))
        }
        #expect(
            line(count: 51, rho: 0.42)
                == "Soft score against stars: ρ 0.42 (95% 0.17 to 0.62), 51 layouts, 12 rescored by this build.")
        #expect(line(count: 2, rho: nil) == "Soft score against stars: 2 rated layouts; a correlation needs 3.")
        #expect(line(count: 12, rho: nil).contains("no correlation"))
        #expect(TasteText.correlation(-0.001) == "0.00" && TasteText.correlation(-0.42) == "-0.42")
    }
}
