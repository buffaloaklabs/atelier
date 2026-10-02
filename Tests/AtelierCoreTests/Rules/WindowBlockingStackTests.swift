import Foundation
import Testing

@testable import AtelierCore

/// Fix round 2, A4: `windowBlocking` reads a floor item together with what stands on it.
struct WindowBlockingStackTests {
    /// `living-rect`'s `window-1` spans z 1.5 to 2.7 on `wall-1`, its sill 0.76 m high.
    static func report(_ items: [PlacedItem]) throws -> RuleFinding {
        let room = try fixtureCatalog.room("living-rect")
        let report = RuleCatalog.standard.evaluate(
            room: room, layout: try makeLayout(items: items, roomID: room.id).validated(in: room))
        return try #require(report.findings("windowBlocking").first { $0.openingIDs == ["window-1"] })
    }

    static let stand = makeItem(
        id: "tv-stand-1", kind: .tvStand, size: ItemSize(width: 1.2, depth: 0.4, height: 0.55),
        position: Vec2(x: 0.2, z: 2.1), yawDegrees: 90)

    @Test func aTVOnItsStandAcrossAWindowIsOneTallPiece() throws {
        let tv = makeItem(
            id: "tv-1", kind: .tv, size: ItemSize(width: 1.2, depth: 0.08, height: 0.7), position: Vec2(x: 0.2, z: 2.1),
            yawDegrees: 90, elevation: 0.55, mount: .surface)
        let finding = try Self.report([Self.stand, tv])
        // Fix round 3, A2: the finding names the stack and holds the rider.
        #expect(finding.status == .fail && finding.itemIDs == ["tv-stand-1", "tv-1"], "\(finding.message)")
        #expect(finding.message.hasPrefix("tv-1 on tv-stand-1 rises"), "\(finding.message)")
        #expect(finding.overlays.filter { $0.kind == .violation }.count == 2)
        #expect(isClose(try #require(finding.measurements.first).value, 1.25 - 0.76, within: 1e-4))
    }

    @Test func aLowStandWithNothingOnItReadsAsBefore() throws {
        let finding = try Self.report([Self.stand])
        #expect(finding.status == .pass, "\(finding.message)")
    }

    @Test func aLampOnASideTableCounts() throws {
        let table = makeItem(
            id: "side-table-1", kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
            position: Vec2(x: 0.25, z: 2.1), yawDegrees: 90)
        let lamp = makeItem(
            id: "table-lamp-1", kind: .tableLamp, size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
            position: Vec2(x: 0.25, z: 2.1), elevation: 0.6, mount: .surface)
        #expect(try Self.report([table]).status == .pass)
        let finding = try Self.report([table, lamp])
        #expect(finding.status == .fail, "\(finding.message)")
        #expect(isClose(try #require(finding.measurements.first).value, 1.1 - 0.76, within: 1e-4))
    }

    /// Fix round 3, A2 (the round-2 re-review's P4): two side tables 0.60 m high overlapping by 5 mm, `near` in front
    /// of `window-1` and `far` outside its zone, with a lamp at the seam. The lamp rests on the table it overlaps more,
    /// whatever the tables are called and whichever comes first, and repair carries it with the same table. At x 0.4965
    /// and 0.498 its center is over both tables.
    @Test(arguments: [(0.45, true), (0.4965, true), (0.498, false), (0.56, false)])
    func aLampAtTheSeamOfTwoTablesGoesWithTheOneItOverlapsMore(lampX: Double, overNear: Bool) throws {
        func table(_ id: String, x: Double) -> PlacedItem {
            makeItem(
                id: id, kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
                position: Vec2(x: x, z: 2.2), yawDegrees: 90)
        }
        let lamp = makeItem(
            id: "table-lamp-1", kind: .tableLamp, size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
            position: Vec2(x: lampX, z: 2.2), elevation: 0.6, mount: .surface)
        for (nearID, farID) in [("side-table-1", "side-table-2"), ("side-table-2", "side-table-1")] {
            let near = table(nearID, x: 0.25)
            let far = table(farID, x: 0.745)
            for items in [[near, far, lamp], [far, near, lamp], [lamp, far, near]] {
                let finding = try Self.report(items)
                #expect(finding.status == (overNear ? .fail : .pass), "\(lampX) \(nearID) \(items.map(\.id))")
                if overNear { #expect(finding.itemIDs.contains("table-lamp-1")) }
                let support = Resting.supports(of: items, tolerance: RuleConstants.standard.restingTolerance)
                #expect(support["table-lamp-1"] == (overNear ? nearID : farID))
                let layout = makeLayout(items: items, roomID: "living-rect")
                #expect(
                    RepairSession.restingItems(in: layout, tolerance: RuleConstants.standard.restingTolerance)
                        == support)
            }
        }
    }

    /// Two riders side by side on one table are named as two, not as a chain.
    @Test func twoRidersOnOneTableAreNamedSideBySide() throws {
        let table = makeItem(
            id: "side-table-1", kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
            position: Vec2(x: 0.25, z: 2.1), yawDegrees: 90)
        let lamp = makeItem(
            id: "table-lamp-1", kind: .tableLamp, size: ItemSize(width: 0.2, depth: 0.2, height: 0.5),
            position: Vec2(x: 0.25, z: 1.95), elevation: 0.6, mount: .surface)
        let plant = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.2, depth: 0.2, height: 0.4),
            position: Vec2(x: 0.25, z: 2.25), elevation: 0.6, mount: .surface)
        let finding = try Self.report([table, lamp, plant])
        #expect(finding.message.hasPrefix("plant-1 and table-lamp-1 on side-table-1 rises"), "\(finding.message)")
        #expect(finding.itemIDs == ["side-table-1", "plant-1", "table-lamp-1"])
    }
}
