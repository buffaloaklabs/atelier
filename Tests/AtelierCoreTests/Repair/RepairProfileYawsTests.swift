import Foundation
import Testing

@testable import AtelierCore

/// Repair's snap under a profile (Amendments, A2): with `RepairOptions.extraYaws`, furniture snaps onto the nearest of
/// the profile's yaws and an item already on one stays; with `snapsRugs` off, a rug stays as it stands.
struct RepairProfileYawsTests {
    /// A made-up 5 × 4 m room with its corner at (5, 0) cut by a short wall at 70° to the x axis, so the room's allowed
    /// yaws include 20°, 5° from the 15° step: a chair at 15° is snapped to 20° unless the profile's steps are allowed.
    static func room() throws -> PreparedRoom {
        try PreparedRoom(
            makeRoom(
                outline: [
                    Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 1.5), Vec2(x: 4.454, z: 0),
                ],
                openings: [
                    Opening(
                        id: "door-1", kind: .door, wallID: "wall-1", offset: 1.5, width: 0.9, sillHeight: 0,
                        height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
                ]
            ).validated())
    }

    static func chair(yaw: Double) -> PlacedItem {
        RelationFixtures.item("armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.9, x: 2.5, z: 2, yaw: yaw)
    }

    static func layout(_ room: PreparedRoom, _ items: [PlacedItem]) -> Layout {
        RelationFixtures.layout(room.room, items)
    }

    @Test func theRoomAllowsTwentyDegreesButNotFifteen() throws {
        let yaws = try Self.room().directions.yaws
        #expect(yaws.contains { abs($0 - 20) < 0.01 }, "\(yaws)")
        #expect(!yaws.contains { abs($0 - 15) < 1 }, "\(yaws)")
    }

    /// Under a profile that allows angled furniture, repair judges with the profile (so `alignment` defers for a piece
    /// on one of its yaws) and snaps onto the profile's yaws.
    @Test func repairUnderAnAngledProfileKeepsAFifteenDegreeChair() throws {
        let room = try Self.room()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let result = LayoutRepairer.repair(
            Self.layout(room, [Self.chair(yaw: 15)]), in: room, options: RepairOptions(extraYaws: true),
            profile: angled)
        let chair = try #require(result.layout?.item("armchair-1"))
        #expect(abs(chair.yawDegrees - 15) < 1e-9, "\(chair.yawDegrees)")
        // A chair 2° off the step snaps onto it, the nearest of the profile's yaws, not onto the room's 20°.
        let near = LayoutRepairer.repair(
            Self.layout(room, [Self.chair(yaw: 17)]), in: room, options: RepairOptions(extraYaws: true),
            profile: angled)
        let snapped = try #require(near.layout?.item("armchair-1"))
        #expect(abs(snapped.yawDegrees - 15) < 1e-9, "\(snapped.yawDegrees)")
    }

    @Test func repairWithoutOneSnapsIt() throws {
        let room = try Self.room()
        let result = LayoutRepairer.repair(Self.layout(room, [Self.chair(yaw: 15)]), in: room, options: .standard)
        let chair = try #require(result.layout?.item("armchair-1"))
        #expect(abs(chair.yawDegrees - 20) < 0.01, "\(chair.yawDegrees)")
        #expect(result.log.contains { $0.itemID == "armchair-1" && $0.action == .snapped })
    }

    /// A rug turned 5° off the room's yaws is snapped back by default and left as it stands with `snapsRugs` off.
    @Test func aRugStaysTurnedWhenRugsAreNotSnapped() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let rug = RelationFixtures.item("rug-1", .rug, width: 2.4, depth: 1.7, height: 0.01, x: 2.1, z: 2.4, yaw: 5)
        let layout = RelationFixtures.layout(room.room, [rug])
        let snapped = try #require(LayoutRepairer.repair(layout, in: room).layout?.item("rug-1"))
        #expect(abs(snapped.yawDegrees) < 1e-9 || abs(snapped.yawDegrees - 360) < 1e-9, "\(snapped.yawDegrees)")
        let kept = try #require(
            LayoutRepairer.repair(layout, in: room, options: RepairOptions(snapsRugs: false)).layout?.item("rug-1"))
        #expect(abs(kept.yawDegrees - 5) < 1e-9)
    }

    /// Options written before these two fields decode with their defaults.
    @Test func optionsWithoutTheProfileFieldsDecodeWithTheirDefaults() throws {
        let data = Data(
            #"{"allowResize":false,"batchSize":1,"maximumDisplacementPerItem":0.75,"maximumPasses":8,"snap":true,"softScoreFloor":0.95}"#
                .utf8)
        let options = try ContractCoding.decoder.decode(RepairOptions.self, from: data)
        #expect(options == .standard)
        #expect(options.snapsRugs && !options.extraYaws)
        let round = try ContractCoding.decoder.decode(
            RepairOptions.self,
            from: ContractCoding.encoder.encode(RepairOptions(snapsRugs: false, extraYaws: true)))
        #expect(!round.snapsRugs && round.extraYaws)
    }
}
