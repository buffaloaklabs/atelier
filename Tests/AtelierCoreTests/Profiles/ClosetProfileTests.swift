import Foundation
import Testing

@testable import AtelierCore

/// Profile fit reads the room's items only: a closet item changes no tendency reading (decision 1316).
struct ClosetProfileTests {
    @Test func aClosetItemChangesNoTendencyReading() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        let bench = RepairFixtures.item("bench-1", .bench, width: 1.2, depth: 0.4, x: 3.0, z: 2.7, yaw: 180)
        let armchair = RepairFixtures.item("armchair-1", .armchair, width: 0.8, depth: 0.8, x: 2.0, z: 1.2, yaw: 30)
        let dresser = RepairFixtures.item("dresser-1", .dresser, width: 0.9, depth: 0.45, x: 4.5, z: 0.25)
        let closetDresser = ClosetRepairTests.closetDresser("dresser-9", z: 1.0)
        let without = ClosetSolving.layout(room, [bench, armchair, dresser])
        let with = ClosetSolving.layout(room, [bench, closetDresser, armchair, dresser])
        let before = TendencyReadings.measure(without, in: prepared)
        let after = TendencyReadings.measure(with, in: prepared)
        for measure in TendencyMeasure.allCases {
            #expect(before[measure] == after[measure], "\(measure)")
        }
        #expect(before == after)
        #expect(
            ProfileFit.measure(without, in: prepared, profile: nil)
                == ProfileFit.measure(with, in: prepared, profile: nil))
    }
}
