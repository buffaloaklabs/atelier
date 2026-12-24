import Foundation
import Testing

@testable import AtelierCore

/// Task 9: repair sets a surface item that fails `surfaceSupported` on the piece under it before it clears.
struct SettleTests {
    /// `living-rect/good` with `table-lamp-1` (on `side-table-1`, whose top is 0.60 m) at `elevation`, and locked when
    /// asked.
    static func floatingLamp(at elevation: Double, locked: Bool = false) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })
        layout.items[lamp].elevation = elevation
        layout.items[lamp].locked = locked
        return layout
    }

    @Test func settleLowersALampOntoItsTable() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try Self.floatingLamp(at: 0.70)
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        let lamp = try #require(repaired.item("table-lamp-1"))
        #expect(isClose(lamp.elevation, 0.60, within: 1e-9))
        #expect(lamp.position == layout.item("table-lamp-1")?.position)
        #expect(result.report.isValid)
        let entry = try #require(result.log.first { $0.itemID == "table-lamp-1" })
        #expect(entry.action == .shifted && entry.ruleID == "surfaceSupported" && entry.displacement == 0)
        #expect(entry.note == "Lowered 0′ 4″ onto side-table-1 to rest on it.", "\(entry.note)")
        #expect(result.itemsMoved == 1)
        // Nothing else moved.
        for (before, after) in zip(layout.items, repaired.items) where before.id != "table-lamp-1" {
            #expect(before == after, "\(before.id)")
        }
    }

    @Test func settleRaisesALampSunkIntoItsTable() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let result = LayoutRepairer.repair(try Self.floatingLamp(at: 0.50), in: prepared, options: .standard)
        let lamp = try #require(result.layout?.item("table-lamp-1"))
        #expect(isClose(lamp.elevation, 0.60, within: 1e-9))
        #expect(result.log.first { $0.itemID == "table-lamp-1" }?.note.hasPrefix("Raised") == true)
    }

    @Test func settleReachesNoFurtherThanSettleReach() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        // 0.16 m above the table's top: beyond `settleReach`, so nothing settles and clearing has no move.
        let result = LayoutRepairer.repair(try Self.floatingLamp(at: 0.76), in: prepared, options: .standard)
        #expect(result.layout == nil)
        #expect(result.rejection?.ruleID == "surfaceSupported", "\(result.rejection?.message ?? "")")
        #expect(result.rejection?.reason == .noMoveWithinLimit)
        #expect(result.rejection?.message.hasPrefix("No floor or surface item under the center of Table lamp") == true)
    }

    @Test func settleNeverMovesALockedItem() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try Self.floatingLamp(at: 0.70, locked: true)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        #expect(result.rejection?.ruleID == "surfaceSupported", "\(result.rejection?.message ?? "")")
        #expect(result.rejection?.reason == .lockedItem)
        #expect(result.log.first { $0.itemID == "table-lamp-1" }?.action != .shifted)
        #expect(result.rejection?.message.contains("is locked; repair never moves a locked item") == true)

        // Held by the caller, not locked by the owner (decision 1476).
        var options = RepairOptions.standard
        options.heldItemIDs = ["table-lamp-1"]
        let held = LayoutRepairer.repair(layout, in: prepared, options: options)
        #expect(held.rejection?.reason == .lockedItem && held.log.map(\.action) == result.log.map(\.action))
        #expect(held.rejection?.message.contains("rests on nothing, and this repair leaves a closet's items") == true)
    }

    @Test func aLayoutWithNothingFloatingCostsNoEvaluationForTheSettle() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        // With snapping off: the input's full report, one hard-only pass that finds nothing to clear, and the result's
        // full report; the settle adds none.
        let (result, evaluations) = LayoutRepairer.repairCounting(
            layout, in: prepared, options: RepairOptions(snap: false))
        #expect(result.layout != nil)
        #expect(evaluations == 3)
    }

    @Test func aSettleTheCallersPredicateRefusesIsNotMade() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let (result, _) = LayoutRepairer.repairCounting(
            try Self.floatingLamp(at: 0.70), in: prepared, accepting: { _ in false })
        #expect(result.layout == nil)
        #expect(result.rejection?.ruleID == "surfaceSupported")
        #expect(result.rejection?.reason == .noMoveWithinLimit)
        #expect(result.rejection?.message.contains("the caller refused the layout it makes") == true)
    }

    // MARK: Fix round 1

    /// A surface piece in `living-rect`, standing on or floating over others.
    static func surface(
        _ id: String, _ kind: FurnitureKind, _ width: Double, _ height: Double, x: Double, z: Double,
        elevation: Double, locked: Bool = false
    ) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: width, depth: width, height: height),
            position: Vec2(x: x, z: z), yawDegrees: 0, elevation: elevation, mount: .surface, locked: locked,
            placedBy: .designer)
    }

    /// `living-rect/good` without its table lamp, with `extra` added.
    static func goodWithout(lamp: Bool = true, adding extra: [PlacedItem]) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        if lamp { layout.items.removeAll { $0.id == "table-lamp-1" } }
        layout.items += extra
        return layout
    }

    /// The review's Important 1: a tall lamp floating over a table before `window-1` (sill 0.76 m), whose
    /// `windowBlocking` passes while the lamp floats; set down, the table and lamp rise 0.74 m past the sill, so the
    /// settle zeros that finding and is refused, and the rejection says so. With the standard floor the same settle is
    /// refused for the floor first (`softScoreFloor`), so the floor is lowered to 0 to reach the screen.
    @Test func aSettleThatZerosAPassingFindingIsRejectedForIt() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let table = PlacedItem(
            id: "window-table", kind: .sideTable, name: "window-table",
            size: ItemSize(width: 0.5, depth: 0.5, height: 0.6), position: Vec2(x: 0.3, z: 2.1), yawDegrees: 90,
            placedBy: .designer)
        let lamp = Self.surface("window-lamp", .tableLamp, 0.3, 0.9, x: 0.3, z: 2.1, elevation: 0.7)
        let layout = try Self.goodWithout(adding: [table, lamp])
        let input = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let window = try #require(
            input.findings.first { $0.ruleID == "windowBlocking" && $0.openingIDs == ["window-1"] })
        #expect(window.score ?? 0 > 0, "\(window.message)")
        let standard = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(standard.rejection?.reason == .softScoreFloor, "\(standard.rejection?.message ?? "")")
        #expect(standard.rejection?.message.hasPrefix("Clearing surfaceSupported would lower the soft score") == true)
        let result = LayoutRepairer.repair(layout, in: prepared, options: RepairOptions(softScoreFloor: 0))
        #expect(result.layout == nil)
        #expect(result.rejection?.reason == .zeroedSoftFinding, "\(result.rejection?.message ?? "")")
        #expect(result.rejection?.ruleID == "surfaceSupported")
        #expect(result.rejection?.message.contains("windowBlocking") == true, "\(result.rejection?.message ?? "")")
        #expect(result.rejection?.message.contains("without breaking another hard rule") == false)
    }

    /// The review's Minor 1: a vase floating over a tray that floats over `side-table-1` (top 0.60 m), the vase first
    /// in item order. The vase settles onto the tray, and the tray, settling next, carries it down.
    @Test func aVaseSetOnAFloatingTrayGoesDownWithIt() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let vase = Self.surface("vase", .plant, 0.15, 0.3, x: 3.2, z: 4.58, elevation: 0.80)
        let tray = Self.surface("tray", .other, 0.4, 0.05, x: 3.2, z: 4.58, elevation: 0.68)
        let layout = try Self.goodWithout(adding: [vase, tray])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(isClose(try #require(repaired.item("tray")).elevation, 0.60, within: 1e-9))
        #expect(isClose(try #require(repaired.item("vase")).elevation, 0.65, within: 1e-9))
        let vaseEntry = try #require(result.log.first { $0.itemID == "vase" })
        #expect(vaseEntry.action == .shifted && vaseEntry.ruleID == "surfaceSupported", "\(vaseEntry)")
        #expect(vaseEntry.note == "Lowered 0′ 6″ onto tray to rest on it.", "\(vaseEntry.note)")
        #expect(result.itemsMoved == 2)
    }

    /// The same, with a locked bowl that rests on the vase only once the vase has settled: the bowl then holds the
    /// tray, which is not settled, and the rejection names the bowl.
    @Test func aLockedRiderThatComesToRestHoldsThePieceBelow() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let vase = Self.surface("vase", .plant, 0.15, 0.3, x: 3.2, z: 4.58, elevation: 0.80)
        let tray = Self.surface("tray", .other, 0.4, 0.05, x: 3.2, z: 4.58, elevation: 0.68)
        // The vase settles to 0.73 m, its top at 1.03 m, where the bowl stands.
        let bowl = Self.surface("bowl", .other, 0.1, 0.05, x: 3.2, z: 4.58, elevation: 1.03, locked: true)
        let layout = try Self.goodWithout(adding: [vase, tray, bowl])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout == nil)
        #expect(result.rejection?.reason == .lockedItem, "\(result.rejection?.message ?? "")")
        #expect(result.rejection?.itemIDs == ["tray"])
        #expect(result.rejection?.message.contains("carries the locked bowl") == true)
    }

    /// A vase resting on a floating tray moves down with it, and its entry says so.
    @Test func aRiderMovesDownWithASettledItem() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        let tray = Self.surface("tray", .other, 0.4, 0.05, x: 3.2, z: 4.58, elevation: 0.68)
        let vase = Self.surface("vase", .plant, 0.15, 0.3, x: 3.2, z: 4.58, elevation: 0.73)
        let result = LayoutRepairer.repair(
            try Self.goodWithout(adding: [tray, vase]), in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(isClose(try #require(repaired.item("vase")).elevation, 0.65, within: 1e-9))
        let entry = try #require(result.log.first { $0.itemID == "vase" })
        #expect(entry.action == .shifted && entry.ruleID == "surfaceSupported", "\(entry)")
        #expect(entry.note == "Lowered 0′ 3″ with tray, which it rests on.", "\(entry.note)")
        // The tray is the item moved; its rider is counted with it.
        #expect(result.itemsMoved == 1)
    }

    /// The review's Minor 2: a plant floating off-center over the coffee table, which stands turned 3°. The plant
    /// settles, the table snaps square and carries it; its entry stays the settle's.
    @Test func aSettledItemKeepsItsEntryWhenItsSupportSnaps() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        var layout = try Self.goodWithout(
            lamp: false, adding: [Self.surface("vase", .plant, 0.2, 0.3, x: 2.1, z: 3.2, elevation: 0.5)])
        let table = try #require(layout.items.firstIndex { $0.id == "coffee-table-1" })  // 1.2 × 0.6 m, 0.43 m high
        layout.items[table].yawDegrees = 183
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.item("coffee-table-1")?.yawDegrees == 180)
        let vase = try #require(repaired.item("vase"))
        #expect(isClose(vase.elevation, 0.43, within: 1e-9))
        let entry = try #require(result.log.first { $0.itemID == "vase" })
        #expect(entry.displacement > 1e-3, "\(entry)")
        #expect(entry.action == .shifted && entry.ruleID == "surfaceSupported", "\(entry)")
        #expect(entry.note.hasPrefix("Lowered 0′ 3″ onto coffee-table-1 to rest on it. Then moved and turned with"))
    }

    /// The review's Minor 2: a lamp floating over `side-table-1`, the table pushed into the sofa's end. The lamp
    /// settles, the table is pushed clear and carries it; its entry stays the settle's. The table moved 15 cm toward the
    /// sofa overlaps its end by 10 cm.
    @Test func aSettledItemKeepsItsEntryWhenItsSupportMoves() throws {
        let prepared = try RepairFixtures.prepared("living-rect")
        var layout = try Self.floatingLamp(at: 0.70)
        for id in ["side-table-1", "table-lamp-1"] {
            let index = try #require(layout.items.firstIndex { $0.id == id })
            layout.items[index].position.x -= 0.15
        }
        // With the sofa locked, the table is what moves.
        layout.items[try #require(layout.items.firstIndex { $0.id == "sofa-1" })].locked = true
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.item("side-table-1")?.position != layout.item("side-table-1")?.position)
        let lamp = try #require(repaired.item("table-lamp-1"))
        #expect(isClose(lamp.elevation, 0.60, within: 1e-9))
        #expect(lamp.position == repaired.item("side-table-1")?.position)
        let entry = try #require(result.log.first { $0.itemID == "table-lamp-1" })
        #expect(entry.action == .shifted && entry.ruleID == "surfaceSupported" && entry.displacement > 1e-3)
        #expect(entry.note.hasPrefix("Lowered 0′ 4″ onto side-table-1 to rest on it. Then moved with side-table-1"))
        // The table and the lamp: the lamp counts as moved for its settle.
        #expect(result.itemsMoved == 2, "\(result.log)")
    }
}
