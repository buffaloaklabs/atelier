import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up taste log the screenshots show (decision 1251).
struct TasteScriptTests {
    private func script() throws -> TasteScript {
        try TasteScript.load(repoRoot.appending(path: "Fixtures/studio/taste-script.json"))
    }

    private func house() throws -> House {
        try FixtureHouse.build(at: try temporaryDirectory().appending(path: "house"), catalog: fixtureCatalog)
    }

    /// Every kind of row the Taste tab has: a supported proposal with hand edits, one of a single room type, a target a
    /// rule marks down, and an accepted one the fit does not propose again.
    @Test func theFixtureScriptLoadsAndInstalls() throws {
        let script = try script()
        #expect(script.events.allSatisfy { $0.house == "made-up" })
        let (log, house) = (StandInTasteLog(), try house())
        try script.install(into: log, house: house)
        let read = try log.events()
        #expect(read.skipped == 0 && read.events.count == script.events.count + script.ratings.count)

        let result = TasteFit.fit(
            samples: TasteEvidence.samples(from: read.events), handEdits: TasteEvidence.handEdits(from: read.events),
            handWritten: nil, learned: try log.learned())
        #expect(result.proposals.map(\.measure) == [.floated, .lowness])
        let floated = try #require(result.proposals.first)
        #expect(floated.strength == .supported && !floated.isSingleRoomType)
        #expect(floated.handEdits == HandEditEvidence(raised: 3, lowered: 0, total: 3))
        #expect(result.proposals.last?.roomTypes == [.livingRoom])
        #expect(result.dropped.map(\.measure) == [.ceilingLightShare])
        #expect(try log.learned().targets.map(\.tendency) == [Tendency(measure: .plants, minimum: 1, maximum: nil)])
        // The liked layouts show no preference for plants, which the tab does not say beside the accepted target.
        #expect(result.silent[.plants] == .indifferent)
        #expect(!TasteText.notProposed(result, accepted: [.plants]).map(\.measure).contains(.plants))
        #expect(TasteAgreement.measure(events: read.events) { _ in nil }.rho != nil)
    }

    /// The stars the window shows: `good` rated as it is, `no-lamps` before its last edit.
    @Test func theRatingsAreOfTheFixtureHousesLayouts() throws {
        let (log, house) = (StandInTasteLog(), try house())
        try script().install(into: log, house: house)
        let key = TasteHouseKey.of(houseName: try house.manifest().name)
        let ratings = try log.ratings().ratings
        let project = try house.store(forRoom: "living-rect")
        let good = try #require(ratings[TasteRatings.key(house: key, room: "living-rect", variant: "good")])
        #expect(good.stars == 4)
        #expect(good.digest == TasteSnapshot.digest(of: try project.layout(variant: "good")))
        let noLamps = try #require(ratings[TasteRatings.key(house: key, room: "living-rect", variant: "no-lamps")])
        #expect(noLamps.stars == 2)
        #expect(noLamps.digest != TasteSnapshot.digest(of: try project.layout(variant: "no-lamps")))
    }
}
