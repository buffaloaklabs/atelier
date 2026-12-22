import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `CabinetPlanCounts`, the counting behind the owner's check of a plan's cabinets (decision 1373), over made-up plans.
struct CabinetPlanCountsTests {
    private typealias Furniture = SyntheticMagicPlanExport.FurnitureSpec
    private typealias RoomSpec = SyntheticMagicPlanExport.RoomSpec

    /// `center` and `yaw`, in the floor's axes from the room's origin, as a file would write them if `sign` were how
    /// MagicPlan turns them: 1 clockwise on the page, -1 counterclockwise, 0 with the room's rotation left out.
    private func written(
        _ symbol: String, _ center: Vec2, yaw: Double, width: Double = 0.6, depth: Double = 0.6, rotation: Double,
        sign: Double
    ) -> Furniture {
        let (c, s) = (cos(sign * rotation), sin(sign * rotation))
        let position = Vec2(x: center.x * c + center.z * s, z: -center.x * s + center.z * c)
        let turn = yaw * .pi / 180
        let angle = sign == 0 ? -turn : -sign * turn - rotation
        return .plain(symbol, width: width, depth: depth, height: 0.9, at: position, angle: angle)
    }

    /// A 5 × 4 m room with a cabinet on each wall and an island: five cabinets, four to back onto a wall.
    private func kitchen(rotation: Double, sign: Double, x: Double = 0) -> RoomSpec {
        RoomSpec(
            type: "Kitchen", label: "Made-up Kitchen", origin: Vec2(x: 2 + x, z: 3), rotation: rotation,
            points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)],
            furniture: [
                written("basecabinet15.us", Vec2(x: 1.5, z: 0.32), yaw: 0, rotation: rotation, sign: sign),
                written("basecabinet18.us", Vec2(x: 0.32, z: 2), yaw: 90, rotation: rotation, sign: sign),
                written("basecabinetdrawers.us", Vec2(x: 3.5, z: 3.68), yaw: 180, rotation: rotation, sign: sign),
                written("basecabinetfiller.us", Vec2(x: 4.68, z: 2.5), yaw: 270, rotation: rotation, sign: sign),
                written(
                    "islandkitchen", Vec2(x: 2.5, z: 2), yaw: 0, width: 1.5, depth: 0.9, rotation: rotation,
                    sign: sign),
            ])
    }

    private func counts(_ rooms: [RoomSpec]) throws -> CabinetPlanCounts {
        let export = SyntheticMagicPlanExport(floors: [.init(floorType: 0, floorName: "Made-up Floor", rooms: rooms)])
        return try CabinetPlanCounts(planXML: Data(export.planXML().utf8))
    }

    @Test(arguments: [0, 1, -1], [0.5, 2.8492, -1.2])
    func theReadingAPlanWasWrittenWithWins(sign: Double, rotation: Double) throws {
        let counts = try counts([
            kitchen(rotation: rotation, sign: sign), kitchen(rotation: 0, sign: sign, x: 10),
        ])
        #expect(counts.rooms == 2 && counts.turnedRooms == 1 && counts.turnedRoomsWithCabinets == 1)
        let turned = try #require(counts.turned[sign])
        #expect(turned == CabinetPlanCounts.Tally(positioned: 5, inside: 5, toBack: 4, backed: 4))
        for (other, tally) in counts.turned where other != sign {
            #expect(tally.inside < 5 && tally.backed < 4)
        }
        #expect(counts.all[sign]?.inside == 10)
        #expect(counts.verdict == .best([sign]))
        #expect(counts.lines.last?.contains("fits best") == true)
    }

    @Test func anUnturnedPlanCannotTell() throws {
        let counts = try counts([kitchen(rotation: 0, sign: 1), kitchen(rotation: 2 * .pi, sign: 1, x: 10)])
        #expect(counts.turnedRooms == 0)
        #expect(counts.verdict == .noCabinetInATurnedRoom)
        // The room's rotation plays no part, but the direction of an angle does.
        #expect(counts.all[0] == counts.all[1])
        #expect(counts.all[1]?.backed == 8 && counts.all[-1]?.backed == 4)
    }

    /// Turned by half a turn, a position lands in the same place under either sign.
    @Test func aHalfTurnTiesOnPositionAndTheAngleDecides() throws {
        let counts = try counts([kitchen(rotation: .pi, sign: 1)])
        #expect(counts.turned[1]?.inside == 5 && counts.turned[-1]?.inside == 5)
        #expect(counts.verdict == .best([1]))
        var island = kitchen(rotation: .pi, sign: 1)
        island.furniture.removeFirst(4)
        #expect(try self.counts([island]).verdict == .best([1, -1]))
    }

    @Test func positionAndAngleTurnedOppositeWaysIsSaid() throws {
        var room = kitchen(rotation: 0.5, sign: 1)
        let other = kitchen(rotation: 0.5, sign: -1)
        // Positions as one sign writes them at an angle no wall has, and one cabinet wholly in the other.
        room.furniture = room.furniture.map { spec in
            var spec = spec
            spec.angle = "0.3000"
            return spec
        }
        room.furniture.append(other.furniture[0])
        let counts = try counts([room])
        #expect(counts.turned[1]?.inside == 6 && counts.turned[1]?.backed == 0)
        #expect(counts.turned[-1]?.inside == 2 && counts.turned[-1]?.backed == 1)
        #expect(counts.verdict == .disagree(inside: [1], backed: [-1]))
    }

    @Test func whatTheReadingChangesIsCounted() throws {
        let sign = FurnitureFrame.sign
        func cabinet(_ center: Vec2, yaw: Double) -> Furniture {
            written("basecabinet15.us", center, yaw: yaw, rotation: 0.5, sign: sign)
        }
        var room = kitchen(rotation: 0.5, sign: sign)
        var repeated = cabinet(Vec2(x: 2.5, z: 0.3), yaw: 0)
        repeated.uid = "mu-twice"
        var unplaced = cabinet(Vec2(x: 2.5, z: 0.3), yaw: 0)
        unplaced.x = "nan"
        room.furniture = [
            cabinet(Vec2(x: 1, z: 0.3), yaw: 0), cabinet(Vec2(x: 2, z: 0.3), yaw: 90),
            cabinet(Vec2(x: 3, z: 0.3), yaw: 180), cabinet(Vec2(x: 4, z: 0.27), yaw: 0),
            cabinet(Vec2(x: 2.5, z: -0.5), yaw: 0), repeated, repeated, unplaced,
        ]
        let counts = try counts([room])
        #expect(counts.cabinets == 8 && counts.withoutPosition == 1)
        #expect(counts.turnedByBacking == 2 && counts.turnedAboutByBacking == 1)
        #expect(counts.slidIn == 1 && counts.outside == 1 && counts.repeatedUIDs == 1)
    }

    @Test func onlyNamesMagicPlanGaveArePrinted() throws {
        let uuid = "00000000-0000-4000-8000-00000000000c"
        var room = kitchen(rotation: 0.5, sign: 1)
        room.furniture += [
            .plain("basecabinet15.us@edit:\(uuid)", width: 0.6, depth: 0.6),
            .plain("furniture-\(uuid)", width: 0.6, depth: 0.6),
            .plain("furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", width: 0.6, depth: 0.3),
            .plain("tallcabinet24.us", width: 0.6, depth: 0.6), .plain("Someone's cabinet", width: 0.6, depth: 0.6),
            .plain("tvcabinet", width: 1.2, depth: 0.4), .plain("armchair", width: 0.8, depth: 0.8),
        ]
        room.items = [
            .init(element: .door, symbolID: "wallcabinet24.us", wallIndex: 0, u: 0.5, width: 0.6, height: 0.7),
            .init(element: .door, symbolID: "outlet", wallIndex: 0, u: 0.8, width: 0.1),
        ]
        let counts = try counts([room])
        #expect(
            counts.symbols == [
                "basecabinet15.us": 2, "basecabinet18.us": 1, "basecabinetdrawers.us": 1, "basecabinetfiller.us": 1,
                "islandkitchen": 1, "tallcabinet24.us": 1, "library object": 1, "custom type": 1,
            ])
        #expect(counts.unnamedLibraryObjects == 1)
        #expect(counts.wallItems == ["wallcabinet24.us": 1])
        #expect(counts.wallItemValueKeys == ["distanceUnit": 1, "wallItemHeight": 1])
        #expect(counts.attributeNames["angle"] == 12 && counts.attributeNames["symbolInstance"] == 12)
        let text = counts.lines.joined(separator: "\n")
        for hidden in ["Made-up", "Kitchen", "Someone", "@edit", uuid, "5bbc6918", "F-1-", "0.9000", "2.5"] {
            #expect(!text.contains(hidden), "\(hidden) is printed")
        }
    }
}
