import Foundation
import Testing

@testable import AtelierCore

/// Standing things on a seat or a bed (decisions 1871 to 1874), in `living-rect/good`, whose sofa is 0.85 m high at
/// (1.8, 4.405), and `bedroom-rect/good`, whose bed is 1 m high at (1.015, 2.13).
struct SeatTests {
    typealias Stack = StackSamples

    private static let cushion = Stack.box(
        "cushion-1", at: Vec2(x: 2.6, z: 2.2), width: 0.45, depth: 0.2, height: 0.4)

    private func living(_ change: (inout Layout) -> Void = { _ in }) throws -> (PreparedRoom, Layout) {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.append(Self.cushion)
        change(&layout)
        return (try Stack.room("living-rect"), layout)
    }

    private func seated() throws -> (PreparedRoom, Layout) {
        let (room, layout) = try living()
        return (room, try Stack.edit([.stand(itemID: "cushion-1", on: "sofa-1")], layout, in: room))
    }

    private func hardFailures(_ layout: Layout, in room: PreparedRoom) -> [RuleFinding] {
        RuleCatalog.standard.evaluate(prepared: room, layout: layout).findings.filter {
            $0.severity == .hard && $0.status == .fail
        }
    }

    // MARK: The contract

    @Test func aLayoutHoldsASeatHeightAtVersion10AndOthersEncodeAsBefore() throws {
        let (room, seated) = try seated()
        #expect(seated.schemaVersion == 10 && Layout.seatHeightSchemaVersion == 10)
        let data = try ContractCoding.encoder.encode(seated)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == seated)
        let plain = try living().1.validated(in: room.room)
        #expect(plain.schemaVersion < 9)
        #expect(!String(decoding: try ContractCoding.encoder.encode(plain), as: UTF8.self).contains("seatHeight"))
        #expect(seated.withoutSeatHeights().schemaVersion == plain.schemaVersion)
    }

    @Test(arguments: [0, -0.1, 0.86, .infinity])
    func aSeatHeightOutOfRangeIsReported(height: Double) throws {
        let (room, layout) = try living { $0.items[2].seatHeight = height }
        let error = #expect(throws: ValidationError.self) { try layout.validated(in: room.room) }
        #expect(error?.issues.map(\.path) == ["/items/2/seatHeight"])
    }

    @Test func aLineThatHoldsOneIsAtVersion23() {
        var item = Self.cushion
        #expect(HistoryEntry.schemaVersion(for: .place(item: item)) == 1)
        item.seatHeight = 0.2
        #expect(HistoryEntry.schemaVersion(for: .place(item: item)) == 23)
        #expect(HistoryEntry.schemaVersion(for: .setSeatHeight(itemID: "sofa-1", height: nil)) == 23)
        #expect(HistoryEntry.schemaVersion(for: .stand(itemID: "cushion-1", on: "sofa-1")) == 22)
    }

    @Test func defaultsNeverPassTheItem() {
        func height(_ kind: FurnitureKind, _ height: Double) -> Double? {
            var item = Self.cushion
            item.kind = kind
            item.size.height = height
            return Stacking.defaultSeatHeight(of: item)
        }
        #expect(height(.sofa, 0.85) == 0.4572 && height(.diningChair, 0.9) == 0.4572)
        #expect(height(.bed, 1.1) == 0.635 && height(.bed, 0.5) == 0.5 && height(.crib, 1) == 0.4572)
        #expect(height(.ottoman, 0.45) == nil && height(.bench, 0.45) == nil)
    }

    // MARK: Standing

    @Test func anItemStandsAtTheSeatNotTheTop() throws {
        let (room, layout) = try seated()
        let cushion = try #require(layout.item("cushion-1"))
        #expect(cushion.elevation == Stacking.seatHeight && cushion.mount == .surface && cushion.placedBy == .user)
        #expect(layout.item("sofa-1")?.seatHeight == Stacking.seatHeight)
        #expect(cushion.position == layout.item("sofa-1")?.position)
        #expect(Stack.supports(layout)["cushion-1"] == "sofa-1")
        #expect(hardFailures(layout, in: room).isEmpty)
        // It stays where it was dropped over the seat.
        let over = Vec2(x: 1.2, z: 4.5)
        let dropped = try Stack.edit(
            [.stand(itemID: "cushion-1", on: "sofa-1", position: over)], try living().1, in: room)
        #expect(dropped.item("cushion-1")?.position == over)
    }

    @Test func aTrayOnACushionOnABedIsOneStack() throws {
        let room = try Stack.room()
        var layout = try Stack.loose()
        layout.items.append(
            Stack.box("tray-1", at: Vec2(x: 2.8, z: 1.2), width: 0.3, depth: 0.3, height: 0.05))
        let edited = try Stack.edit(
            [
                .stand(itemID: "basket-1", on: "bed-1"), .stand(itemID: "tray-1", on: "basket-1"),
                .remove(itemID: "crate-1"),
            ], layout, in: room)
        #expect(edited.item("bed-1")?.seatHeight == Stacking.mattressHeight)
        #expect(isClose(try #require(edited.item("tray-1")).elevation, 0.635 + 0.3))
        #expect(hardFailures(edited, in: room).isEmpty)
        let raised = try Stack.edit([.setSeatHeight(itemID: "bed-1", height: 0.7)], edited, in: room)
        #expect(isClose(try #require(raised.item("tray-1")).elevation, 1.0))
        // Two things on the bed still collide with each other.
        let both = try Stack.edit([.stand(itemID: "basket-1", on: "bed-1")], Stack.loose(), in: room)
        let crowded = try Stack.edit([.stand(itemID: "crate-1", on: "bed-1")], both, in: room)
        #expect(
            hardFailures(crowded, in: room).contains {
                $0.ruleID == "noOverlap" && Set($0.itemIDs) == ["basket-1", "crate-1"]
            })
    }

    @Test func aLockedSeatOrOneTooNearTheCeilingIsRefused() throws {
        let (room, layout) = try living()
        let locked = try Stack.edit([.lock(itemID: "sofa-1")], layout, in: room)
        let refused = Stack.apply([.stand(itemID: "cushion-1", on: "sofa-1")], to: locked, in: room)
        #expect(refused.refused.map(\.reason) == [.lockedItem] && refused.layout == locked)
        let tall = try Stack.edit(
            [.resize(itemID: "cushion-1", size: ItemSize(width: 0.45, depth: 0.2, height: 2.2))], layout, in: room)
        let high = Stack.apply([.stand(itemID: "cushion-1", on: "sofa-1")], to: tall, in: room)
        #expect(high.refused.map(\.reason) == [.aboveCeiling] && high.layout?.item("sofa-1")?.seatHeight == nil)
    }

    // MARK: What was there before

    @Test func aLampAtAnOldSofasTopReadsAsBefore() throws {
        let (room, layout) = try living { layout in
            var lamp = layout.items.first { $0.id == "table-lamp-1" }!
            lamp.id = "old-lamp"
            lamp.position = Vec2(x: 1.3, z: 4.405)
            lamp.elevation = 0.85
            layout.items.append(lamp)
        }
        #expect(Stack.supports(layout)["old-lamp"] == "sofa-1")
        #expect(hardFailures(layout, in: room).allSatisfy { !$0.itemIDs.contains("old-lamp") })
        // The designer's stays at the top when a cushion joins it; one a person placed comes down with the seat.
        let joined = try Stack.edit([.stand(itemID: "cushion-1", on: "sofa-1")], layout, in: room)
        #expect(joined.item("old-lamp")?.elevation == 0.85 && Stack.supports(joined)["old-lamp"] == "sofa-1")
        var owned = layout
        owned.items[owned.items.count - 1].placedBy = .user
        let down = try Stack.edit([.stand(itemID: "cushion-1", on: "sofa-1")], owned, in: room)
        #expect(isClose(try #require(down.item("old-lamp")).elevation, Stacking.seatHeight))
        owned.items[owned.items.count - 1].locked = true
        let held = Stack.apply([.stand(itemID: "cushion-1", on: "sofa-1")], to: owned, in: room)
        #expect(held.refused.map(\.reason) == [.lockedItem] && held.layout == owned)
    }

    // MARK: Changing the seat

    @Test func aResizeKeepsTheSeatUntilItPassesTheItem() throws {
        let (room, layout) = try seated()
        func resized(_ height: Double) throws -> Layout {
            try Stack.edit(
                [.resize(itemID: "sofa-1", size: ItemSize(width: 2.2, depth: 0.95, height: height))], layout, in: room)
        }
        let taller = try resized(1.0)
        #expect(taller.item("sofa-1")?.seatHeight == Stacking.seatHeight)
        #expect(taller.item("cushion-1")?.elevation == Stacking.seatHeight)
        let low = try resized(0.4)
        #expect(low.item("sofa-1")?.seatHeight == 0.4)
        #expect(isClose(try #require(low.item("cushion-1")).elevation, 0.4))
        #expect(Stack.supports(low)["cushion-1"] == "sofa-1")
        let piece = PieceAssignment(
            pieceID: "low-sofa", kind: .sofa, size: ItemSize(width: 2, depth: 0.9, height: 0.4))
        let used = try Stack.edit([.setPiece(itemID: "sofa-1", piece: piece)], layout, in: room)
        #expect(used.item("sofa-1")?.seatHeight == 0.4)
        #expect(isClose(try #require(used.item("cushion-1")).elevation, 0.4))
    }

    @Test func aTypedSeatHeightMovesWhatStandsThereAndIsChecked() throws {
        let (room, layout) = try seated()
        let edited = try Stack.edit([.setSeatHeight(itemID: "sofa-1", height: 0.5)], layout, in: room)
        #expect(isClose(try #require(edited.item("cushion-1")).elevation, 0.5))
        for height in [0, -1, 0.9, .nan] {
            let result = Stack.apply([.setSeatHeight(itemID: "sofa-1", height: height)], to: layout, in: room)
            #expect(result.refused.count == 1 && result.layout == layout, "\(height)")
        }
        let table = Stack.apply([.setSeatHeight(itemID: "coffee-table-1", height: 0.2)], to: layout, in: room)
        #expect(table.refused.map(\.reason) == [.cannotStand])
        let locked = try Stack.edit([.lock(itemID: "cushion-1")], layout, in: room)
        #expect(
            Stack.apply([.setSeatHeight(itemID: "sofa-1", height: 0.5)], to: locked, in: room).refused.map(\.reason)
                == [.lockedItem])
    }

    // MARK: Only a person (decision 1874)

    @Test func nothingTheSolverPlacesRestsOnASeat() throws {
        let (room, layout) = try seated()
        var solved = layout
        let index = try #require(solved.items.firstIndex { $0.id == "cushion-1" })
        solved.items[index].placedBy = .solver
        #expect(Stack.supports(solved)["cushion-1"] == nil)
        #expect(hardFailures(solved, in: room).contains { $0.ruleID == "surfaceSupported" })
        #expect(
            QuickChecks.rejects(solved.items[index], among: solved.items.filter { $0.id != "cushion-1" }, in: room)
                != nil)
        #expect(
            QuickChecks.rejects(layout.items[index], among: layout.items.filter { $0.id != "cushion-1" }, in: room)
                == nil)
    }

    @Test func anotherArrangementCarriesWhatStandsOnASeat() throws {
        let (room, layout) = try seated()
        let all = try #require(LayoutIntent.derive(from: layout, scope: .room, in: room, profile: nil))
        #expect(all.carriedItemIDs == ["cushion-1"] && all.scopedItemIDs.contains("sofa-1"))
        #expect(!all.intent.items.contains { $0.id == "cushion-1" } && !all.keptItems.contains { $0.id == "cushion-1" })
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "cushion-1"), in: room, profile: nil) == nil)
        let chair = try #require(
            LayoutIntent.derive(from: layout, scope: .item(id: "armchair-1"), in: room, profile: nil))
        #expect(chair.carriedItemIDs.isEmpty && chair.keptItems.contains { $0.id == "cushion-1" })
    }

    @Test func repairAndImproveKeepWhatAPersonPutThere() throws {
        let (room, layout) = try seated()
        var broken = layout
        let index = try #require(broken.items.firstIndex { $0.id == "sofa-1" })
        broken.items[index].position.z += 0.05
        broken.items[broken.items.count - 1].position.z += 0.05
        let repaired = try #require(LayoutRepairer.repair(broken, in: room).layout)
        #expect(Stack.supports(repaired)["cushion-1"] == "sofa-1")
        #expect(repaired.item("sofa-1")?.seatHeight == Stacking.seatHeight)
        let improved = LayoutImprover.improve(
            prepared: room, layout: layout, profile: nil, options: LayoutImproverTests.small)
        #expect(Stack.supports(improved?.layout ?? layout)["cushion-1"] == "sofa-1")
    }

    @Test func aSettledItemFollowsTheSeat() throws {
        let (room, layout) = try seated()
        var drifted = layout
        drifted.items[drifted.items.count - 1].elevation += 0.08
        let repaired = try #require(LayoutRepairer.repair(drifted, in: room).layout)
        #expect(isClose(try #require(repaired.item("cushion-1")).elevation, Stacking.seatHeight))
    }
}
