import Foundation
import Testing

@testable import AtelierCore

/// Repair works inside each closet, as a small room, and never moves an item out of its closet (decision 1316).
struct ClosetRepairTests {
    /// A dresser 0.9 × 0.45 against the closet's far wall (x = 8.12), facing −x, at `z`.
    static func closetDresser(_ id: String, z: Double) -> PlacedItem {
        var dresser = ClosetSamples.dresser(at: Vec2(x: 7.88, z: z))
        dresser.id = id
        dresser.name = id
        return dresser
    }

    @Test func repairNeverMovesAnItemOutOfItsCloset() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)

        // Two closet dressers overlapping along the closet's far wall.
        let first = Self.closetDresser("dresser-9", z: 1.0)
        let second = Self.closetDresser("dresser-10", z: 1.6)
        let overlapping = ClosetSolving.layout(room, [first, second])
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: overlapping).isValid)
        let result = LayoutRepairer.repair(overlapping, in: prepared)
        let repaired = try #require(result.layout, "\(String(describing: result.rejection))")
        #expect(result.report.isValid)
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: repaired).isValid)
        for item in repaired.items {
            #expect(ClosetRegions.closetID(of: item, in: room) == "closet-1", "\(item.id) left the closet")
        }
        #expect(result.itemsMoved >= 1)
        #expect(result.log.map(\.itemID) == ["dresser-9", "dresser-10"])

        // Two benches overlapping in the hall: their repair leaves the closet dresser where it stood.
        let benchA = RepairFixtures.item("bench-1", .bench, width: 1.2, depth: 0.4, x: 3.0, z: 2.7, yaw: 180)
        let benchB = RepairFixtures.item("bench-2", .bench, width: 1.2, depth: 0.4, x: 3.6, z: 2.7, yaw: 180)
        let mixed = ClosetSolving.layout(room, [benchA, first, benchB])
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: mixed).isValid)
        let roomResult = LayoutRepairer.repair(mixed, in: prepared)
        let roomRepaired = try #require(roomResult.layout, "\(String(describing: roomResult.rejection))")
        #expect(roomResult.report.isValid)
        #expect(roomRepaired.item("dresser-9") == first)
        #expect(roomRepaired.items.map(\.id) == ["bench-1", "dresser-9", "bench-2"])
        #expect(roomResult.log.first { $0.itemID == "dresser-9" }?.action == .kept)
        for item in roomRepaired.items {
            #expect(
                ClosetRegions.closetID(of: item, in: room) == ClosetRegions.closetID(of: mixed.item(item.id)!, in: room)
            )
        }
    }

    @Test func repairRejectsWithTheClosetNamed() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        // 2.5 m wide across a closet 2 m across, its center in the closet.
        let huge = PlacedItem(
            id: "dresser-9", kind: .dresser, name: "dresser-9", size: ItemSize(width: 2.5, depth: 0.45, height: 0.8),
            position: Vec2(x: 7.12, z: 1.0), yawDegrees: 0, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer, zoneID: nil, rationale: nil)
        #expect(ClosetRegions.closetID(of: huge, in: room) == "closet-1")
        let result = LayoutRepairer.repair(ClosetSolving.layout(room, [huge]), in: prepared)
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.message.hasPrefix("In closet-1: "), "\(rejection.message)")
        #expect(rejection.itemIDs == ["dresser-9"])
        #expect(result.softScoreAfter == nil)
    }

    /// Two dressers overlap in the closet: a repair that only holds them says so, and calls the ones the owner locked
    /// locked, one of them or both (decision 1476).
    @Test(arguments: [[], ["dresser-9"], ["dresser-9", "dresser-10"]])
    func repairCallsOnlyTheOwnersItemsLocked(owners: [String]) throws {
        let room = ClosetSamples.hallWithCloset()
        let dressers = [Self.closetDresser("dresser-9", z: 1.0), Self.closetDresser("dresser-10", z: 1.6)].map {
            var dresser = $0
            dresser.locked = true
            return dresser
        }
        var options = RepairOptions.standard
        options.heldItemIDs = Set(dressers.map(\.id)).subtracting(owners)
        let result = LayoutRepairer.repair(
            ClosetSolving.layout(room, dressers), in: try PreparedRoom(room), options: options)
        let rejection = try #require(result.rejection)
        #expect(rejection.reason == .lockedItem && result.layout == nil)
        if owners.isEmpty {
            #expect(rejection.message.contains("this repair leaves a closet's items where they stand"))
            #expect(!rejection.message.contains("locked"), "\(rejection.message)")
        } else {
            #expect(
                rejection.message.contains("in the way, \(owners.joined(separator: ", ")), is locked;"),
                "\(rejection.message)")
        }
    }

    /// A plant inside a locked bookshelf against the hall's east wall, beside the closet's one door: the only clearing
    /// move within repair's reach is through the wall into the empty closet, and repair refuses it.
    @Test func repairPutsNoRoomItemInAnEmptyCloset() throws {
        var room = ClosetSamples.hallWithCloset()
        room.openings.removeAll { $0.id == "door-7" }
        room.closets = [ClosetSamples.hallCloset(openingIDs: ["door-6"])]
        room = try room.validated()
        let prepared = try PreparedRoom(room)
        let shelf = RepairFixtures.item(
            "bookshelf-1", .bookshelf, width: 1.44, depth: 1.6, x: 5.19, z: 0.73, yaw: 270, locked: true)
        let plant = RepairFixtures.item("plant-1", .plant, width: 0.3, depth: 0.3, x: 5.82, z: 0.73)
        let layout = ClosetSolving.layout(room, [shelf, plant])
        #expect(ClosetRegions.closetID(of: plant, in: room) == nil)
        var unguarded = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil)
        let through = unguarded.run()
        let moved = try #require(through.layout?.item("plant-1"), "\(String(describing: through.rejection))")
        #expect(ClosetRegions.closetID(of: moved, in: room) == "closet-1")

        let result = LayoutRepairer.repair(layout, in: prepared)
        #expect(result.layout == nil)
        #expect(result.rejection?.itemIDs.contains("plant-1") == true)
        // The person did not refuse it, so the words say what did.
        let message = try #require(result.rejection?.message)
        #expect(message.contains(" not made, because "), "\(message)")
        #expect(message.contains("would take an item into or out of a closet."), "\(message)")
        #expect(!message.contains("refused by the caller"), "\(message)")
    }

    /// A caller's own refusals keep their words, in a room with closets too.
    @Test func aCallersRefusalsKeepTheirWords() throws {
        let benches = [3.0, 3.6].enumerated().map { index, x in
            RepairFixtures.item("bench-\(index + 1)", .bench, width: 1.2, depth: 0.4, x: x, z: 2.7, yaw: 180)
        }
        let room = ClosetSamples.hallWithCloset()
        let (result, _) = LayoutRepairer.repairCounting(
            ClosetSolving.layout(room, benches), in: try PreparedRoom(room), accepting: { _ in false })
        let message = try #require(result.rejection?.message)
        #expect(message.contains("refused by the caller."), "\(message)")
        #expect(!message.contains(ClosetRegions.regionChange), "\(message)")
    }

    /// The parts share the caller's evaluation cap.
    @Test func closetRepairStaysWithinTheEvaluationCap() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        let layout = ClosetSolving.layout(
            room, [Self.closetDresser("dresser-9", z: 1.0), Self.closetDresser("dresser-10", z: 1.6)])
        for cap in [4, 8, 12] {
            let (result, evaluations) = LayoutRepairer.repairCounting(layout, in: prepared, evaluationCap: cap)
            #expect(evaluations <= cap, "cap \(cap)")
            #expect(result.layout != nil || result.rejection?.reason == .evaluationBudget, "cap \(cap)")
        }
        #expect(LayoutRepairer.repairCounting(layout, in: prepared, evaluationCap: 4).result.layout == nil)
    }

    /// A sofa turned 5° off square, its table's center in the wall strip before the closet: turned square together, the
    /// table's center would pass the closet's near wall, so the pair stays as it stands.
    @Test func aSnapTakesNoItemAcrossIntoACloset() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        let turned = Vec2(x: 0, z: 1).rotated(byDegrees: 85)
        let sofa = RepairFixtures.item("sofa-1", .sofa, width: 1.8, depth: 0.9, x: 4.6, z: 1.37, yaw: 85)
        let center = sofa.position + turned * 1.5208
        let table = RepairFixtures.item(
            "coffee-table-1", .coffeeTable, width: 0.4, depth: 0.3, height: 0.4, x: center.x, z: center.z, yaw: 85)
        let layout = ClosetSolving.layout(room, [sofa, table])
        #expect(ClosetRegions.closetID(of: table, in: room) == nil)

        var unguarded = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil)
        unguarded.snap()
        let crossed = try #require(unguarded.current.item("coffee-table-1"))
        #expect(ClosetRegions.closetID(of: crossed, in: room) == "closet-1")

        var guarded = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil,
            keepsRegions: ClosetRepair.keepingRegions(of: layout, in: room, accepting: nil))
        guarded.snap()
        #expect(guarded.current == layout)

        let result = LayoutRepairer.repair(layout, in: prepared)
        if let repaired = result.layout {
            #expect(repaired.items.allSatisfy { ClosetRegions.closetID(of: $0, in: room) == nil })
            #expect(result.report.isValid)
        }
        // A room without closets has no region to keep.
        #expect(ClosetRepair.keepingRegions(of: layout, in: ClosetSamples.hall(), accepting: nil) == nil)
    }

    /// The joined layout is judged once more, and one that breaks a hard rule is never handed back as repaired.
    @Test func anInvalidJoinedLayoutIsNoRepair() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        let good = ClosetSolving.layout(room, [Self.closetDresser("dresser-9", z: 1.0)])
        let bad = ClosetSolving.layout(
            room, [Self.closetDresser("dresser-9", z: 1.0), Self.closetDresser("dresser-10", z: 1.6)])
        let valid = RuleCatalog.standard.evaluate(prepared: prepared, layout: good)
        let invalid = RuleCatalog.standard.evaluate(prepared: prepared, layout: bad)
        #expect(valid.isValid && !invalid.isValid)
        #expect(ClosetRepair.jointRejection(of: valid, from: valid.softScore, floor: 0) == nil)
        let rejection = try #require(ClosetRepair.jointRejection(of: invalid, from: 1, floor: 0))
        #expect(rejection.reason == .noMoveWithinLimit && rejection.ruleID == "noOverlap")
        #expect(Set(rejection.itemIDs) == ["dresser-9", "dresser-10"])
        #expect(rejection.message.hasPrefix("\(ClosetRegions.jointRepairOpening) still break a hard rule: "))
        let under = ClosetRepair.jointRejection(of: valid, from: 1, floor: valid.softScore + 0.1)
        #expect(under?.reason == .softScoreFloor)
    }
}
