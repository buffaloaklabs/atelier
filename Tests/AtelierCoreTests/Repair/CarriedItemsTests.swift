import Foundation
import Testing

@testable import AtelierCore

/// What stands on a moved item moves with it; what hangs on a wall over it stays (the chunk B review's finding 4).
struct CarriedItemsTests {
    static func surface(
        _ id: String, _ kind: FurnitureKind, width: Double, depth: Double, height: Double, x: Double, z: Double,
        yaw: Double = 0, elevation: Double
    ) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: height),
            position: Vec2(x: x, z: z), yawDegrees: yaw, elevation: elevation, mount: .surface, locked: false,
            placedBy: .designer)
    }

    @Test func aNightstandsLampMovesWithIt() throws {
        let prepared = try RepairFixtures.prepared("bedroom-rect")
        let layout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "bed-25-cm-from-wall")
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout)
        let stand = try #require(repaired.item("nightstand-2"))
        let lamp = try #require(repaired.item("table-lamp-2"))
        let start = try #require(layout.item("nightstand-2"))
        #expect(stand.position != start.position)
        #expect(lamp.position == stand.position, "the lamp stood at the nightstand's center and still does")
        let entry = try #require(result.log.first { $0.itemID == "table-lamp-2" })
        #expect(entry.action == .shifted && entry.note.hasPrefix("Moved with nightstand-2"), "\(entry.note)")
        // The bed and the nightstand moved; the lamp is counted with its nightstand.
        #expect(result.itemsMoved == 2, "\(result.log)")
        // The art over the bed stays on its wall: the bed moved less than the tolerance along it.
        #expect(repaired.item("art-1") == layout.item("art-1"))
    }

    /// A TV stand against the top wall with its TV on it, the stand 0.05 m through the left wall and turned 3°.
    @Test func aTVOnAStandMovesAndTurnsWithIt() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let stand = RepairFixtures.item(
            "tv-stand-1", .tvStand, width: 1.8, depth: 0.45, height: 0.55, x: 0.85, z: 0.26, yaw: 3)
        let tv = Self.surface(
            "tv-1", .tv, width: 1.65, depth: 0.08, height: 0.95, x: 0.85, z: 0.28, yaw: 3,
            elevation: 0.55)
        let layout = RepairFixtures.layout(prepared.room, [stand, tv])
        #expect(
            RepairSession.restingItems(in: layout, tolerance: RuleConstants.standard.restingTolerance) == [
                "tv-1": "tv-stand-1"
            ])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        let movedStand = try #require(repaired.item("tv-stand-1"))
        let movedTV = try #require(repaired.item("tv-1"))
        #expect(movedStand.position != stand.position)
        // One body: the same turn, and the TV where the stand's turn and move carry it.
        #expect(movedTV.yawDegrees == movedStand.yawDegrees)
        let turn = signedTurn(from: stand.yawDegrees, to: movedStand.yawDegrees)
        let expected = movedStand.position + (tv.position - stand.position).rotated(byDegrees: turn)
        #expect(isClose(movedTV.position, expected, within: 2e-6), "\(movedTV.position) against \(expected)")
        #expect(result.itemsMoved == 1, "\(result.log)")
        #expect(result.log.first { $0.itemID == "tv-1" }?.note.hasPrefix("Moved with tv-stand-1") == true)
    }

    /// An armchair 0.03 m through the left wall, a side table beside it with a lamp on it: the chair moves, the table
    /// and its lamp do not.
    @Test func aLampOnASideTableBesideAMovedArmchairStays() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let chair = RepairFixtures.item(
            "armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85, x: 0.425 - 0.03, z: 3.5, yaw: 90)
        let table = RepairFixtures.item(
            "side-table-1", .sideTable, width: 0.5, depth: 0.5, height: 0.6, x: 0.3, z: 4.2, yaw: 90)
        let lamp = Self.surface(
            "lamp-1", .tableLamp, width: 0.3, depth: 0.3, height: 0.5, x: 0.3, z: 4.2,
            elevation: 0.6)
        let layout = RepairFixtures.layout(prepared.room, [chair, table, lamp])
        #expect(
            RepairSession.restingItems(in: layout, tolerance: RuleConstants.standard.restingTolerance) == [
                "lamp-1": "side-table-1"
            ])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.item("armchair-1") != chair)
        #expect(repaired.item("side-table-1") == table)
        #expect(repaired.item("lamp-1") == lamp)
        #expect(result.itemsMoved == 1)
    }

    /// Art over a sofa against the top wall, the sofa's end in door-1's swing and approach. Sliding the sofa 0.10 m
    /// clears the door and leaves the art over it; sliding it 0.34 m would leave the art over nothing, so it is refused
    /// and the message says so.
    @Test(arguments: [(0.10, true), (0.34, false)])
    func artOverASofaStaysAndLimitsTheSlide(intrusion: Double, repairs: Bool) throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let center = 3.06 + intrusion - 1.1
        let sofa = RepairFixtures.item("sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: center, z: 0.475)
        let art = PlacedItem(
            id: "art-1", kind: .wallArt, name: "art-1", size: ItemSize(width: 1.0, depth: 0.04, height: 0.6),
            position: Vec2(x: center, z: 0.02), yawDegrees: 0, elevation: 1.2, mount: .wall, locked: false,
            placedBy: .designer)
        let layout = RepairFixtures.layout(prepared.room, [sofa, art])
        #expect(
            RepairSession.wallItemsOverPieces(in: layout, tolerance: RuleConstants.standard.restingTolerance).map(
                \.piece) == ["sofa-1"])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        if repairs {
            let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
            #expect(repaired.item("art-1") == art)
            #expect(repaired.item("sofa-1") != sofa)
        } else {
            #expect(result.layout == nil)
            let message = try #require(result.rejection?.message)
            #expect(message.contains("would leave art-1 no longer over sofa-1"), "\(message)")
        }
    }
}

extension CarriedItemsTests {
    /// A side table 0.03 m through the left wall of `living-rect`, or turned 3° off it and inside, with what stands on
    /// it: `riders`, bottom first, each resting on the one before; the one at `lockedLevel` locked and placed by the user.
    static func tableWithRiders(
        kinds: [FurnitureKind], lockedLevel: Int, turned: Bool
    ) throws -> (PreparedRoom, Layout) {
        let prepared = try RepairFixtures.prepared("living-rect")
        let table = RepairFixtures.item(
            "side-table-1", .sideTable, width: 0.5, depth: 0.5, height: 0.6, x: turned ? 0.4 : 0.25 - 0.03, z: 2.5,
            yaw: turned ? 93 : 90)
        var items = [table]
        var elevation = 0.6
        for (level, kind) in kinds.enumerated() {
            let height = kind == .tv ? 0.7 : 0.1
            var rider = Self.surface(
                "\(kind.rawValue)-\(level + 1)", kind, width: 0.3, depth: 0.3, height: height, x: table.position.x,
                z: table.position.z, yaw: table.yawDegrees, elevation: elevation)
            if level == lockedLevel {
                rider.locked = true
                rider.placedBy = .user
            }
            items.append(rider)
            elevation += height
        }
        return (prepared, RepairFixtures.layout(prepared.room, items))
    }

    /// Re-review N1: a locked item never moves, whatever it stands on. The item carrying it, directly or through other
    /// riders, is treated as locked, and the rejection names the locked rider.
    @Test(arguments: [
        ([FurnitureKind.tableLamp], 0), ([FurnitureKind.tv], 0), ([FurnitureKind.other, .other, .tableLamp], 2),
    ])
    func anItemCarryingALockedRiderIsNotMoved(kinds: [FurnitureKind], lockedLevel: Int) throws {
        let (prepared, layout) = try Self.tableWithRiders(kinds: kinds, lockedLevel: lockedLevel, turned: false)
        let lockedID = "\(kinds[lockedLevel].rawValue)-\(lockedLevel + 1)"
        #expect(
            RepairSession.restingItems(in: layout, tolerance: RuleConstants.standard.restingTolerance).count
                == kinds.count)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .lockedItem, "\(rejection.message)")
        #expect(rejection.message.contains(lockedID), "\(rejection.message)")
    }

    @Test(arguments: [
        ([FurnitureKind.tableLamp], 0), ([FurnitureKind.tv], 0), ([FurnitureKind.other, .other, .tableLamp], 2),
    ])
    func anItemCarryingALockedRiderIsNotSnapped(kinds: [FurnitureKind], lockedLevel: Int) throws {
        let (prepared, layout) = try Self.tableWithRiders(kinds: kinds, lockedLevel: lockedLevel, turned: true)
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout?.items == layout.items, "\(result.log)")
    }
}

extension CarriedItemsTests {
    /// Re-review N3: snapping a nightstand turned 5° squares it; the lamp on it, already square, moves with it and
    /// stays square. N4: it is logged as snapped with its support, rule `alignment`.
    @Test func aSquareRiderStaysSquareWhenItsSupportSnaps() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let stand = RepairFixtures.item(
            "nightstand-1", .nightstand, width: 0.5, depth: 0.4, height: 0.6, x: 2.0, z: 2.5, yaw: 5)
        let lamp = Self.surface(
            "lamp-1", .tableLamp, width: 0.3, depth: 0.3, height: 0.5, x: 2.05, z: 2.5,
            yaw: 0, elevation: 0.6)
        let layout = RepairFixtures.layout(prepared.room, [stand, lamp])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout)
        #expect(repaired.item("nightstand-1")?.yawDegrees == 0)
        #expect(repaired.item("lamp-1")?.yawDegrees == 0)
        #expect(repaired.item("lamp-1")?.position != lamp.position, "it moved with its turned support")
        let entry = try #require(result.log.first { $0.itemID == "lamp-1" })
        #expect(entry.ruleID == "alignment", "\(entry)")
    }

    /// Re-review N4: a lamp two levels above a moved side table is logged with the table's rule.
    @Test func aRiderTwoLevelsUpIsLoggedWithTheMovesRule() throws {
        let (prepared, layout) = try Self.tableWithRiders(
            kinds: [.other, .other, .tableLamp], lockedLevel: -1, turned: false)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout != nil, "\(result.rejection?.message ?? "")")
        for id in ["other-1", "other-2", "tableLamp-3"] {
            let entry = try #require(result.log.first { $0.itemID == id })
            #expect(entry.action == .shifted && entry.ruleID == "containment", "\(entry)")
        }
    }

    /// Re-review N7: a sofa floated 0.12 m off its wall under art, a locked plant between it and the wall, 0.2 m into
    /// the sofa's back. The only move pushes the sofa straight out, away from under the art, by more than the tolerance:
    /// refused, and the message says so.
    @Test func aPieceMovedStraightOutFromUnderItsArtIsRefused() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let sofa = RepairFixtures.item(
            "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 2.0, z: 4.88 - 0.12 - 0.475, yaw: 180)
        var plant = RepairFixtures.item(
            "plant-1", .plant, width: 0.3, depth: 0.3, height: 0.6, x: 2.6, z: 4.88 - 0.15, yaw: 0)
        plant.locked = true
        plant.placedBy = .user
        let art = PlacedItem(
            id: "art-1", kind: .wallArt, name: "art-1", size: ItemSize(width: 1.0, depth: 0.04, height: 0.6),
            position: Vec2(x: 2.0, z: 4.86), yawDegrees: 180, elevation: 1.2, mount: .wall, locked: false,
            placedBy: .designer)
        let layout = RepairFixtures.layout(prepared.room, [sofa, plant, art])
        #expect(
            RepairSession.wallItemsOverPieces(in: layout, tolerance: RuleConstants.standard.restingTolerance).map(
                \.piece) == ["sofa-1"])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        let message = try #require(result.rejection?.message)
        #expect(message.contains("would leave art-1 no longer over sofa-1"), "\(message)")
    }
}
