import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The style fit panel's text: the CLI's words for targets and statuses, lengths in feet and inches (decision 286) and
/// shares as percentages (decision 1250).
struct StyleFitTextTests {
    @Test func targetsReadInTheCLIsWords() {
        #expect(StyleFitText.target(Tendency(measure: .symmetry, minimum: 0.85, maximum: nil)) == "at least 85%")
        #expect(StyleFitText.target(Tendency(measure: .openFloor, minimum: 0.45, maximum: 0.75)) == "45% to 75%")
        #expect(StyleFitText.target(Tendency(measure: .rugs, minimum: 1, maximum: 1)) == "exactly 1")
        #expect(StyleFitText.target(Tendency(measure: .plants, minimum: nil, maximum: 1)) == "at most 1")
        #expect(StyleFitText.target(Tendency(measure: .plants, minimum: nil, maximum: nil)) == "any")
    }

    @Test func aDistanceTargetIsInFeetAndInches() {
        #expect(
            StyleFitText.target(Tendency(measure: .focalAxisOffset, minimum: nil, maximum: 0.15)) == "at most 0′ 6″")
        #expect(StyleFitText.target(Tendency(measure: .diningGap, minimum: 2.0, maximum: nil)) == "at least 6′ 6½″")
    }

    /// 1 lamp per 10 m² is 0.93 per 100 sq ft.
    @Test func aDensityIsPerHundredSquareFeet() {
        #expect(
            StyleFitText.target(Tendency(measure: .lampsPerTenSquareMeters, minimum: nil, maximum: 1.0))
                == "at most 0.93 per 100 sq ft")
        #expect(StyleFitText.value(2.0, of: .lampsPerTenSquareMeters) == "1.86 per 100 sq ft")
    }

    @Test func readingsAreWrittenInTheirUnits() {
        #expect(StyleFitText.value(3, of: .plants) == "3")
        #expect(StyleFitText.value(1.5, of: .plants) == "1.50")
        #expect(StyleFitText.value(0.6231, of: .symmetry) == "62%")
        #expect(StyleFitText.value(1, of: .symmetry) == "100%")
        #expect(StyleFitText.value(0.41, of: .focalAxisOffset) == "1′ 4″")
        #expect(StyleFitText.value(nil, of: .symmetry) == "n/a")
    }

    private static func fit() -> ProfileFit {
        ProfileFit(
            profileID: "classical-symmetry",
            readings: [
                TendencyReading(
                    measure: .openFloor, value: 0.8, target: nil, inside: nil, miss: nil),
                TendencyReading(
                    measure: .symmetry, value: 0.6, target: Tendency(measure: .symmetry, minimum: 0.85, maximum: nil),
                    inside: false, miss: 1),
                TendencyReading(
                    measure: .focalAxisOffset, value: 0.1,
                    target: Tendency(measure: .focalAxisOffset, minimum: nil, maximum: 0.15), inside: true, miss: 0),
                TendencyReading(
                    measure: .diningGap, value: nil, target: Tendency(measure: .diningGap, minimum: 2, maximum: nil),
                    inside: nil, miss: nil),
            ],
            inside: 1, targeted: 2, share: 0.5, miss: 0.5)
    }

    @Test func rowsAreTheTargetedReadingsInOrder() {
        let rows = StyleFitText.rows(Self.fit())
        #expect(rows.map(\.id) == ["symmetry", "focalAxisOffset", "diningGap"])
        #expect(
            rows.map(\.name) == [
                "Symmetry about the focal point", "Group off the focal axis", "Dining apart from lounge seats",
            ])
        #expect(rows[0].target == "at least 85%" && rows[0].reading == "60%")
        #expect(rows[0].status == .outside(miss: 1) && rows[0].statusText == "outside")
        #expect(rows[0].missText == "miss 1.00")
        #expect(rows[1].reading == "0′ 4″" && rows[1].statusText == "inside" && rows[1].missText == nil)
        #expect(rows[2].reading == "n/a" && rows[2].statusText == "nothing to measure" && rows[2].missText == nil)
    }

    /// A reading that misses its target by less than the words show says which side it is on (decision 1486).
    @Test func aMissThatRoundsAwayIsStillSaid() {
        func row(_ measure: TendencyMeasure, _ value: Double, minimum: Double?, maximum: Double?, miss: Double)
            -> StyleFitText.Row
        {
            let target = Tendency(measure: measure, minimum: minimum, maximum: maximum)
            return StyleFitText.rows(
                ProfileFit(
                    profileID: "made-up",
                    readings: [
                        TendencyReading(measure: measure, value: value, target: target, inside: false, miss: miss)
                    ],
                    inside: 0, targeted: 1, share: 0, miss: miss))[0]
        }
        let under = row(.symmetry, 0.848, minimum: 0.85, maximum: nil, miss: 0.002)
        #expect(under.target == "at least 85%" && under.reading == "just under 85%")
        #expect(under.missText == "miss under 0.01")
        let over = row(.symmetry, 0.752, minimum: 0.45, maximum: 0.75, miss: 0.002)
        #expect(over.target == "45% to 75%" && over.reading == "just over 75%")
        let count = row(.plants, 1.499, minimum: 1.5, maximum: nil, miss: 0.001)
        #expect(count.target == "at least 1.5" && count.reading == "just under 1.50")
        // One the words tell apart is written as it was.
        let plain = row(.symmetry, 0.84, minimum: 0.85, maximum: nil, miss: 0.01)
        #expect(plain.reading == "84%" && plain.missText == "miss 0.01")
    }

    /// Every reading has a name in words, not its ID, and no two share one.
    @Test func everyReadingHasANameInWords() {
        let names = TendencyMeasure.allCases.map(StyleFitText.name(of:))
        #expect(names.allSatisfy { $0.first?.isUppercase == true })
        #expect(Set(names).count == TendencyMeasure.allCases.count)
        for measure in TendencyMeasure.allCases {
            #expect(StyleFitText.name(of: measure) != measure.rawValue, "\(measure)")
        }
    }

    @Test func theSummaryCountsTargetsMet() {
        #expect(StyleFitText.summary(Self.fit()) == "1 of 2 targets met, mean miss 0.50")
        let none = ProfileFit(profileID: nil, readings: [], inside: 0, targeted: 0, share: nil, miss: 0)
        #expect(StyleFitText.summary(none) == "nothing to measure")
        #expect(StyleFitText.rows(none).isEmpty)
    }

    @Test func aDeferralReadsAsCheckListsIt() {
        #expect(
            StyleFitText.deferralLine(
                RuleDeferral(ruleID: "wallAnchoring", dimension: .floated, itemIDs: ["sofa-1"], score: 1))
                == "DEFERRED wallAnchoring → floated (sofa-1), scored 1.00")
        #expect(
            StyleFitText.deferralLine(
                RuleDeferral(ruleID: "balance", dimension: .symmetry, itemIDs: [], score: 0.62, share: 0.4))
                == "DEFERRED balance → symmetry, scored 0.62, balance deferred 40%")
    }

    /// A style sample's fit, measured by Core, gives one row per target its profile sets.
    @Test func aStyleSampleHasARowPerTarget() throws {
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let classical = try #require(playbook.profile(id: "classical-symmetry"))
        let room = try PreparedRoom(fixtureCatalog.room("living-l-shaped"))
        let layout = try fixtureCatalog.layout(room: "living-l-shaped", variant: "style-classical-symmetry")
        let fit = ProfileFit.measure(layout, in: room, profile: classical)
        let rows = StyleFitText.rows(fit)
        #expect(rows.count == classical.tendencies.count)
        #expect(rows.filter { $0.status == .inside }.count == fit.inside)
    }
}
