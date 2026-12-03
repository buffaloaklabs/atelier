import Foundation
import Testing

@testable import AtelierCore

/// How far a layout sits from a profile's targets (`ProfileFit`).
struct ProfileFitTests {
    static func livingRectGood() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    static func profile(_ tendencies: [Tendency]) -> DesignProfile {
        ProfileTestSupport.profile(tendencies: tendencies)
    }

    @Test func insideAndMissFollowTheTarget() throws {
        let (room, layout) = try Self.livingRectGood()
        let profile = Self.profile([
            Tendency(measure: .openFloor, minimum: 0.75, maximum: nil),
            Tendency(measure: .plants, minimum: nil, maximum: 2),
        ])
        let fit = ProfileFit.measure(layout, in: room, profile: profile)
        #expect(fit.profileID == profile.id)
        #expect(fit.readings.map(\.measure) == TendencyMeasure.allCases)

        let openFloor = try #require(fit.readings.first { $0.measure == .openFloor })
        let value = try #require(openFloor.value)
        #expect(abs(value - 0.7231) < 0.0005)
        #expect(openFloor.inside == false)
        let miss = try #require(openFloor.miss)
        #expect(abs(miss - (0.75 - value) / 0.25) < 1e-12, "\(miss)")

        let plants = try #require(fit.readings.first { $0.measure == .plants })
        #expect(plants.inside == true)
        #expect(plants.miss == 0)

        let untargeted = try #require(fit.readings.first { $0.measure == .rugs })
        #expect(untargeted.target == nil && untargeted.inside == nil && untargeted.miss == nil)
        #expect(untargeted.value == 1)

        #expect(fit.inside == 1)
        #expect(fit.targeted == 2)
        #expect(fit.share == 0.5)
        #expect(abs(fit.miss - miss / 2) < 1e-12)
    }

    @Test func aReadingOnABoundWithinRoundingMeetsTheTarget() throws {
        let constants = RuleConstants.standard
        let profile = Self.profile([
            Tendency(measure: .symmetry, minimum: 0.75, maximum: nil),
            Tendency(measure: .plants, minimum: nil, maximum: 2),
        ])
        // A share of 0.75 as a recorded layout stored it, and a count a rounding error over its maximum.
        let readings = TendencyReadings([.symmetry: 0.7499999999999998, .plants: 2.000000000000001])
        let fit = ProfileFit.fit(readings, profile: profile, constants: constants)
        for measure in [TendencyMeasure.symmetry, .plants] {
            let reading = try #require(fit.readings.first { $0.measure == measure })
            #expect(reading.inside == true, "\(measure)")
            #expect(reading.miss == 0, "\(measure)")
        }
        #expect(fit.share == 1)
        #expect(fit.miss == 0)
        // Beyond the tolerance it is a miss.
        let short = ProfileFit.fit(TendencyReadings([.symmetry: 0.7499]), profile: profile, constants: constants)
        let symmetry = try #require(short.readings.first { $0.measure == .symmetry })
        #expect(symmetry.inside == false)
        #expect((symmetry.miss ?? 0) > 0)
    }

    /// A distance's miss is over `tendencyDistanceScale` (1.0 m): `diningGap` 1.0 m against a minimum of 2.0 m misses by
    /// the whole scale, 1, and `searchMiss` reads it the same; at 1.5 m both read 0.5; at 0.5 m the reported miss is
    /// capped at 1 while `searchMiss` rises past it on its tail, `1 + 0.2 × (1 − e^−0.5)`.
    @Test func aDistanceTargetMissesOverItsScale() {
        let constants = RuleConstants.standard
        let profile = Self.profile([Tendency(measure: .diningGap, minimum: 2.0, maximum: nil)])
        func fit(_ gap: Double) -> ProfileFit {
            ProfileFit.fit(TendencyReadings([.diningGap: gap]), profile: profile, constants: constants)
        }
        #expect(ProfileFit.scale(of: .diningGap, constants: constants) == 1.0)
        #expect(abs(fit(1.0).miss - 1) < 1e-12)
        #expect(abs(fit(1.0).searchMiss(constants: constants) - 1) < 1e-12)
        #expect(abs(fit(1.5).miss - 0.5) < 1e-12)
        #expect(abs(fit(1.5).searchMiss(constants: constants) - 0.5) < 1e-12)
        #expect(fit(1.5).inside == 0 && fit(1.5).targeted == 1)
        #expect(abs(fit(0.5).miss - 1) < 1e-12)
        #expect(abs(fit(0.5).searchMiss(constants: constants) - (1 + 0.2 * (1 - exp(-0.5)))) < 1e-12)
        #expect(fit(2.0).miss == 0 && fit(2.0).inside == 1)
    }

    @Test func anUnmeasuredTargetIsNotCounted() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let empty = makeLayout(roomID: "living-rect")
        let fit = ProfileFit.measure(
            empty, in: room,
            profile: Self.profile([
                Tendency(measure: .symmetry, minimum: 0.75, maximum: nil),
                Tendency(measure: .plants, minimum: 1, maximum: nil),
            ]))
        let symmetry = try #require(fit.readings.first { $0.measure == .symmetry })
        #expect(symmetry.value == nil && symmetry.target != nil && symmetry.inside == nil && symmetry.miss == nil)
        #expect(fit.targeted == 1)
        #expect(fit.inside == 0)
        #expect(fit.share == 0)
        // Zero plants against at least one: a miss of 1 / 2.0.
        #expect(abs(fit.miss - 0.5) < 1e-12, "\(fit.miss)")
    }

    @Test func withoutAProfileNothingIsTargeted() throws {
        let (room, layout) = try Self.livingRectGood()
        let fit = ProfileFit.measure(layout, in: room, profile: nil)
        #expect(fit.profileID == nil)
        #expect(fit.targeted == 0 && fit.inside == 0)
        #expect(fit.share == nil)
        #expect(fit.miss == 0)
        #expect(fit.readings.allSatisfy { $0.target == nil && $0.inside == nil && $0.miss == nil })
        let readings = TendencyReadings.measure(layout, in: room)
        #expect(fit.readings.allSatisfy { $0.value == readings[$0.measure] })
    }

    @Test func missIsBoundedByOne() throws {
        let (room, layout) = try Self.livingRectGood()
        let fit = ProfileFit.measure(
            layout, in: room,
            profile: Self.profile([
                Tendency(measure: .plants, minimum: 12, maximum: nil),
                Tendency(measure: .openFloor, minimum: nil, maximum: 0.1),
            ]))
        #expect(fit.readings.compactMap(\.miss) == [1, 1])
        #expect(fit.miss == 1)
        #expect(fit.share == 0)
    }

    @Test func distanceUsesTheScales() throws {
        let constants = RuleConstants.standard
        var a = TendencyReadings()
        var b = TendencyReadings()
        a[.openFloor] = 0.7
        b[.openFloor] = 0.6  // 0.1 / 0.25 = 0.4
        a[.plants] = 1
        b[.plants] = 4  // 3 / 2.0 = 1.5
        a[.lampsPerTenSquareMeters] = 1.0
        b[.lampsPerTenSquareMeters] = 1.25  // 0.25 / 0.5 = 0.5
        a[.symmetry] = 0.5  // b has none, so it is left out
        let distance = try #require(ProfileFit.distance(a, b, constants: constants))
        #expect(abs(distance - (0.4 + 1.5 + 0.5) / 3) < 1e-12, "\(distance)")
        #expect(ProfileFit.distance(a, TendencyReadings(), constants: constants) == nil)
        #expect(ProfileFit.distance(a, a, constants: constants) == 0)
    }

    @Test func fitRoundTripsThroughJSON() throws {
        let (room, layout) = try Self.livingRectGood()
        let fit = ProfileFit.measure(
            layout, in: room, profile: Self.profile([Tendency(measure: .openFloor, minimum: 0.75, maximum: nil)]))
        let data = try ContractCoding.encoder.encode(fit)
        #expect(try ContractCoding.decoder.decode(ProfileFit.self, from: data) == fit)
    }
}
