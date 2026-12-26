import Foundation
import Testing

@testable import AtelierCore

/// Made-up boxes for a stack in `bedroom-rect`: a crate and a basket by the dresser, `dresser-1` at (1.7, 0.225), 0.8 m
/// high.
enum StackSamples {
    static func box(_ id: String, at position: Vec2, width: Double = 0.4, depth: Double = 0.3, height: Double = 0.3)
        -> PlacedItem
    {
        PlacedItem(
            id: id, kind: .other, name: id, size: ItemSize(width: width, depth: depth, height: height),
            position: position, yawDegrees: 0, elevation: 0, mount: .floor, locked: false, placedBy: .user)
    }

    static func room(_ name: String = "bedroom-rect") throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room(name))
    }

    /// The good bedroom with a basket and a crate on the floor.
    static func loose(room: String = "bedroom-rect", variant: String = "good") throws -> Layout {
        var layout = try fixtureCatalog.layout(room: room, variant: variant)
        layout.items += [box("basket-1", at: Vec2(x: 2.8, z: 0.25)), box("crate-1", at: Vec2(x: 2.8, z: 0.7))]
        return layout
    }

    /// The basket on the crate on the dresser.
    static func stacked(room: String = "bedroom-rect", variant: String = "good") throws -> Layout {
        try edit(
            [.stand(itemID: "crate-1", on: "dresser-1"), .stand(itemID: "basket-1", on: "crate-1")],
            loose(room: room, variant: variant), in: self.room(room))
    }

    static func edit(_ operations: [EditOperation], _ layout: Layout, in room: PreparedRoom) throws -> Layout {
        let result = apply(operations, to: layout, in: room)
        #expect(result.refused.isEmpty, "\(result.refused)")
        return try #require(result.layout, "\(result.issues)")
    }

    static func apply(_ operations: [EditOperation], to layout: Layout, in room: PreparedRoom) -> EditResult {
        EditApplier.apply(operations, to: layout, in: room, turnsFreely: true, placesInClosets: true)
    }

    static func supports(_ layout: Layout) -> [String: String] {
        Resting.supports(of: layout.items, tolerance: RuleConstants.standard.restingTolerance)
    }
}

/// `EditApplier`'s `stand` (decision 1830) and what `resize` and `setPiece` do to a stack (decision 1831).
struct StandTests {
    typealias Stack = StackSamples

    @Test func standsAtTheSupportsCenterWhenItWasElsewhere() throws {
        let room = try Stack.room()
        let edited = try Stack.edit([.stand(itemID: "basket-1", on: "dresser-1")], Stack.loose(), in: room)
        let basket = try #require(edited.item("basket-1"))
        #expect(basket.mount == .surface && basket.elevation == 0.8)
        #expect(basket.position == edited.item("dresser-1")?.position)
        #expect(Stack.supports(edited)["basket-1"] == "dresser-1")
        #expect(edited.schemaVersion == (try Stack.loose().validated(in: room.room)).schemaVersion)
        // The loose crate stands in the door's swing.
        let alone = try Stack.edit([.remove(itemID: "crate-1")], edited, in: room)
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: alone).isValid)
    }

    @Test func aPositionOverTheSupportIsKeptAndOneBesideItGoesToTheCenter() throws {
        let room = try Stack.room()
        let over = Vec2(x: 1.5, z: 0.2)
        let kept = try Stack.edit(
            [.stand(itemID: "basket-1", on: "dresser-1", position: over)], Stack.loose(), in: room)
        #expect(kept.item("basket-1")?.position == over)
        let beside = try Stack.edit(
            [.stand(itemID: "basket-1", on: "dresser-1", position: Vec2(x: 2.5, z: 0.2))], Stack.loose(), in: room)
        #expect(beside.item("basket-1")?.position == beside.item("dresser-1")?.position)
    }

    @Test func theFloorKeepsThePlaceAndTheStackComesDownWithIt() throws {
        let room = try Stack.room()
        let stacked = try Stack.stacked()
        #expect(stacked.item("crate-1")?.elevation == 0.8)
        #expect(isClose(try #require(stacked.item("basket-1")).elevation, 1.1))
        let floor = Vec2(x: 2.8, z: 0.4)
        let down = try Stack.edit([.stand(itemID: "crate-1", on: nil, position: floor)], stacked, in: room)
        #expect(down.item("crate-1")?.mount == .floor && down.item("crate-1")?.elevation == 0)
        #expect(down.item("crate-1")?.position == floor)
        let basket = try #require(down.item("basket-1"))
        #expect(isClose(basket.elevation, 0.3) && isClose(basket.position, floor))
        #expect(Stack.supports(down)["basket-1"] == "crate-1")
        let inPlace = try Stack.edit([.stand(itemID: "basket-1", on: nil)], stacked, in: room)
        #expect(inPlace.item("basket-1")?.position == stacked.item("basket-1")?.position)
    }

    @Test func aStackIsStoodWhole() throws {
        let room = try Stack.room()
        let pair = try Stack.edit([.stand(itemID: "basket-1", on: "crate-1")], Stack.loose(), in: room)
        let up = try Stack.edit([.stand(itemID: "crate-1", on: "dresser-1")], pair, in: room)
        #expect(Stack.supports(up)["crate-1"] == "dresser-1" && Stack.supports(up)["basket-1"] == "crate-1")
        #expect(isClose(try #require(up.item("basket-1")).elevation, 1.1))
    }

    @Test(arguments: ["basket-1", "dresser-1"])
    func aLockedItemOrSupportIsRefused(id: String) throws {
        let room = try Stack.room()
        let locked = try Stack.edit([.lock(itemID: id)], Stack.loose(), in: room)
        let result = Stack.apply([.stand(itemID: "basket-1", on: "dresser-1")], to: locked, in: room)
        #expect(result.refused.map(\.reason) == [.lockedItem])
        #expect(result.layout == locked)
    }

    @Test func anItemCarryingALockedOneIsRefusedAndOneOnALockedPieceMayLeave() throws {
        let room = try Stack.room()
        let carrying = try Stack.edit([.lock(itemID: "basket-1")], Stack.stacked(), in: room)
        #expect(
            Stack.apply([.stand(itemID: "crate-1", on: nil)], to: carrying, in: room).refused.map(\.reason)
                == [.lockedItem])
        let onLocked = try Stack.edit([.lock(itemID: "dresser-1")], Stack.stacked(), in: room)
        #expect(Stack.apply([.stand(itemID: "crate-1", on: nil)], to: onLocked, in: room).refused.isEmpty)
    }

    @Test(arguments: [("dresser-1", "basket-1"), ("dresser-1", "crate-1"), ("dresser-1", "dresser-1")])
    func anItemNeverStandsOnWhatRestsOnIt(item: String, support: String) throws {
        let result = Stack.apply([.stand(itemID: item, on: support)], to: try Stack.stacked(), in: try Stack.room())
        #expect(result.refused.map(\.reason) == [.supportCycle])
    }

    @Test(arguments: [
        ("basket-1", "rug-1"), ("basket-1", "art-1"), ("basket-1", "ceiling-light-1"), ("rug-1", "dresser-1"),
        ("art-1", "dresser-1"), ("ceiling-light-1", "dresser-1"), ("rug-1", nil),
    ])
    func aRugAWallItemAndACeilingLightStandOnNothing(item: String, support: String?) throws {
        let result = Stack.apply([.stand(itemID: item, on: support)], to: try Stack.loose(), in: try Stack.room())
        #expect(result.refused.map(\.reason) == [.cannotStand])
    }

    @Test func aLampStaysOffTheFloor() throws {
        let result = Stack.apply(
            [.stand(itemID: "table-lamp-1", on: nil)], to: try Stack.loose(), in: try Stack.room())
        #expect(result.refused.map(\.reason) == [.needsSupport])
        #expect(result.refused.first?.message.contains("table lamp") == true)
    }

    /// 0.8 m of dresser and 0.3 m of crate leave 1.34 m under the 2.44 m ceiling.
    @Test func aStackStopsAtTheCeiling() throws {
        let room = try Stack.room()
        for (height, fits) in [(1.34, true), (1.4, false)] {
            var layout = try Stack.edit([.stand(itemID: "crate-1", on: "dresser-1")], Stack.loose(), in: room)
            let index = try #require(layout.items.firstIndex { $0.id == "basket-1" })
            layout.items[index].size.height = height
            let result = Stack.apply([.stand(itemID: "basket-1", on: "crate-1")], to: layout, in: room)
            #expect(result.refused.map(\.reason) == (fits ? [] : [.aboveCeiling]), "\(height)")
        }
        // What the item carries counts too.
        var pair = try Stack.edit([.stand(itemID: "basket-1", on: "crate-1")], Stack.loose(), in: room)
        let index = try #require(pair.items.firstIndex { $0.id == "basket-1" })
        pair.items[index].size.height = 1.4
        let carried = Stack.apply([.stand(itemID: "crate-1", on: "dresser-1")], to: pair, in: room)
        #expect(carried.refused.map(\.reason) == [.aboveCeiling])
        #expect(carried.refused.first?.message.hasPrefix("basket-1") == true)
    }

    @Test func aMissingItemASecondMoveAndAPlaceOutsideAreRefused() throws {
        let room = try Stack.room()
        let layout = try Stack.loose()
        func reasons(_ operations: [EditOperation]) -> [RefusedEdit.Reason] {
            Stack.apply(operations, to: layout, in: room).refused.map(\.reason)
        }
        #expect(reasons([.stand(itemID: "nothing", on: "dresser-1")]) == [.unknownItem])
        #expect(reasons([.stand(itemID: "basket-1", on: "nothing")]) == [.unknownItem])
        #expect(
            reasons([.remove(itemID: "dresser-1"), .stand(itemID: "basket-1", on: "dresser-1")]) == [.sameItemTwice])
        #expect(
            reasons([.stand(itemID: "basket-1", on: "crate-1"), .stand(itemID: "basket-1", on: "dresser-1")])
                == [.sameItemTwice])
        #expect(reasons([.stand(itemID: "basket-1", on: nil, position: Vec2(x: -3, z: 1))]) == [.outsideRoom])
        #expect(reasons([.stand(itemID: "basket-1", on: nil, position: Vec2(x: .nan, z: 1))]) == [.notFinite])
    }

    // MARK: A stack under the other edits

    @Test func movingTurningAndRemovingTheBottomTakeTheStack() throws {
        let room = try Stack.room()
        var stacked = try Stack.stacked()
        stacked = try Stack.edit([.move(itemID: "crate-1", position: Vec2(x: 1.9, z: 0.225))], stacked, in: room)
        let moved = try Stack.edit([.move(itemID: "dresser-1", position: Vec2(x: 2.0, z: 1.0))], stacked, in: room)
        for id in ["crate-1", "basket-1"] {
            #expect(isClose(try #require(moved.item(id)).position, Vec2(x: 2.2, z: 1.0)), "\(id)")
        }
        let turned = try Stack.edit([.rotate(itemID: "dresser-1", yawDegrees: 90)], moved, in: room)
        for id in ["crate-1", "basket-1"] {
            let item = try #require(turned.item(id))
            #expect(isClose(item.position, Vec2(x: 2.0, z: 0.8)), "\(id) \(item.position)")
            #expect(item.yawDegrees == 90)
        }
        #expect(Stack.supports(turned)["basket-1"] == "crate-1")
        let removed = try Stack.edit([.remove(itemID: "dresser-1")], turned, in: room)
        #expect(removed.item("crate-1") == nil && removed.item("basket-1") == nil)
    }

    @Test(arguments: [1.0, 0.6])
    func aSupportResizedLiftsOrLowersItsStack(height: Double) throws {
        let room = try Stack.room()
        var size = try #require(try Stack.stacked().item("dresser-1")).size
        size.height = height
        let resized = try Stack.edit([.resize(itemID: "dresser-1", size: size)], Stack.stacked(), in: room)
        #expect(isClose(try #require(resized.item("crate-1")).elevation, height))
        #expect(isClose(try #require(resized.item("basket-1")).elevation, height + 0.3))
        #expect(Stack.supports(resized) == Stack.supports(try Stack.stacked()))
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: resized).isValid)
    }

    @Test func aSupportThatWouldPushItsStackThroughTheCeilingIsRefused() throws {
        let room = try Stack.room()
        let stacked = try Stack.stacked()
        let size = ItemSize(width: 0.9, depth: 0.45, height: 2.0)
        let resized = Stack.apply([.resize(itemID: "dresser-1", size: size)], to: stacked, in: room)
        #expect(resized.refused.map(\.reason) == [.aboveCeiling])
        #expect(resized.layout == stacked)
        let piece = PieceAssignment(pieceID: "tall-dresser", kind: .dresser, size: size)
        let chosen = Stack.apply([.setPiece(itemID: "dresser-1", piece: piece)], to: stacked, in: room)
        #expect(chosen.refused.map(\.reason) == [.aboveCeiling])
        // Nothing on it: how tall the piece itself is stays the rules' to judge.
        let loose = Stack.apply([.resize(itemID: "dresser-1", size: size)], to: try Stack.loose(), in: room)
        #expect(loose.refused.isEmpty)
    }

    // MARK: Closets

    /// A stack in the walk-in is checked there, under the closet's own ceiling.
    @Test func aStackInAClosetIsCheckedInTheCloset() throws {
        var room = try fixtureCatalog.room("bedroom-closets")
        let loose = try Stack.loose(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let stood = try Stack.edit(
            [.stand(itemID: "basket-1", on: "dresser-2"), .remove(itemID: "crate-1")], loose, in: PreparedRoom(room))
        let basket = try #require(stood.item("basket-1"))
        #expect(ClosetRegions.closetID(of: basket, in: room) == "closet-2")
        let report = RuleCatalog.standard.evaluate(prepared: try PreparedRoom(room), layout: stood)
        #expect(report.isValid)
        #expect(
            report.findings.contains {
                $0.ruleID == "surfaceSupported" && $0.itemIDs == ["basket-1"] && $0.status == .pass
            })
        let index = try #require(room.closets?.firstIndex { $0.id == "closet-2" })
        room.closets?[index].ceilingHeight = 2.1
        var tall = loose
        let basketIndex = try #require(tall.items.firstIndex { $0.id == "basket-1" })
        tall.items[basketIndex].size.height = 1.5
        let low = Stack.apply([.stand(itemID: "basket-1", on: "dresser-2")], to: tall, in: try PreparedRoom(room))
        #expect(low.refused.map(\.reason) == [.aboveCeiling])
        let high = Stack.apply([.stand(itemID: "basket-1", on: "dresser-1")], to: tall, in: try PreparedRoom(room))
        #expect(high.refused.isEmpty)
    }

    // MARK: Repair and Improve

    @Test func repairAndImproveKeepAStack() throws {
        let room = try Stack.room()
        // The dresser slid through the wall: repair brings it back with what is on it.
        var broken = try Stack.stacked()
        for id in ["dresser-1", "crate-1", "basket-1"] {
            let index = try #require(broken.items.firstIndex { $0.id == id })
            broken.items[index].position.z -= 0.15
        }
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: broken).isValid)
        let repaired = try #require(LayoutRepairer.repair(broken, in: room).layout)
        #expect(Stack.supports(repaired) == Stack.supports(try Stack.stacked()))
        #expect(repaired.item("basket-1")?.elevation == broken.item("basket-1")?.elevation)

        let stacked = try Stack.stacked()
        let improved = LayoutImprover.improve(
            prepared: room, layout: stacked, profile: nil, options: LayoutImproverTests.small)
        if let improved { #expect(Stack.supports(improved.layout) == Stack.supports(stacked)) }
    }

    // MARK: Drawing

    /// A stack is drawn from the bottom up whatever order the layout lists it in, and a piece's front marker never
    /// shows through what stands on it.
    @Test func aStackIsDrawnFromTheBottomUp() throws {
        let room = try Stack.room()
        let stacked = try Stack.stacked()
        // The basket comes before the crate it stands on in the layout.
        #expect(stacked.items.map(\.id).suffix(2) == ["basket-1", "crate-1"])
        let scene = PlanSceneBuilder.build(room: room.room, layout: stacked, report: nil, options: PlanOptions())
        let shapes = scene.elements.filter { [.item, .raisedItem].contains($0.style) }.compactMap(\.subject)
        let order = try ["dresser-1", "crate-1", "basket-1"].map { try #require(shapes.firstIndex(of: $0)) }
        #expect(order == order.sorted())
        let dresser = scene.elements.lastIndex { $0.subject == "dresser-1" && $0.style == .itemFront }
        let crate = scene.elements.firstIndex { $0.subject == "crate-1" && $0.style == .raisedItem }
        #expect(try #require(dresser) < (try #require(crate)))
    }

    /// The headset's guide reads each support as the rules do, and places a stack from the bottom up.
    @Test func thePlacementGuideTakesAStackFromTheBottomUp() throws {
        let room = try fixtureCatalog.room("bedroom-rect")
        let targets = PlacementTargets.make(layout: try Stack.stacked(), room: room, snaps: [])
        let supports = Dictionary(uniqueKeysWithValues: targets.map { ($0.itemID, $0.supportID) })
        #expect(supports["crate-1"] == "dresser-1" && supports["basket-1"] == "crate-1")
        let order = PlacementOrder.order(targets, in: room)
        let places = try ["dresser-1", "crate-1", "basket-1"].map { try #require(order.firstIndex(of: $0)) }
        #expect(places == places.sorted())
    }
}

/// What the studio offers to stand an item on (decisions 1832 and 1834).
struct StackingTests {
    typealias Stack = StackSamples

    private func choices(_ id: String, _ layout: Layout) throws -> [String] {
        Stacking.choices(for: id, in: layout, room: try Stack.room()).map(\.supportID)
    }

    @Test func offersPiecesWithATopThoseUnderItFirst() throws {
        var layout = try Stack.loose()
        #expect(try choices("basket-1", layout) == ["bed-1", "nightstand-1", "nightstand-2", "dresser-1", "crate-1"])
        let index = try #require(layout.items.firstIndex { $0.id == "basket-1" })
        layout.items[index].position = Vec2(x: 1.7, z: 0.3)
        #expect(try choices("basket-1", layout).first == "dresser-1")
        #expect(try choices("rug-1", layout).isEmpty)
        // What rests on it is no choice; what it rests on is.
        #expect(try !choices("crate-1", Stack.stacked()).contains("basket-1"))
        #expect(try choices("crate-1", Stack.stacked()).first == "dresser-1")
    }

    @Test func seatsBedsAndLevelPiecesAreOfferedAndLampsAreNot() {
        for kind in [FurnitureKind.ottoman, .bench, .dresser, .wardrobe, .other] + Stacking.seatKinds {
            #expect(!Stacking.neverOffered.contains(kind), "\(kind)")
        }
        for kind in FurnitureKind.allCases where kind.isSeating && kind != .bench {
            #expect(Stacking.seatKinds.contains(kind), "\(kind)")
        }
        for kind in [FurnitureKind.tableLamp, .floorLamp, .tv, .plant, .mirror, .wallArt, .rug] {
            #expect(Stacking.neverOffered.contains(kind))
        }
    }

    /// The bed is far wider than a nightstand; a box twice its width is not too wide.
    @Test func aPieceTooSmallToHoldTheItemIsNotOffered() throws {
        var layout = try Stack.loose()
        #expect(try !choices("bed-1", layout).contains("nightstand-1"))
        layout.items.append(Stack.box("wide-1", at: Vec2(x: 2.8, z: 2.5), width: 1.0, depth: 0.4))
        #expect(try choices("wide-1", layout).contains("nightstand-1"))
    }

    @Test func aLockedOrTooTallChoiceSaysWhy() throws {
        let room = try Stack.room()
        var layout = try Stack.edit([.lock(itemID: "dresser-1")], Stack.loose(), in: room)
        let index = try #require(layout.items.firstIndex { $0.id == "basket-1" })
        layout.items[index].size.height = 2.0
        let choices = Stacking.choices(for: "basket-1", in: layout, room: room)
        #expect(choices.first { $0.supportID == "dresser-1" }?.refusal?.contains("locked") == true)
        #expect(choices.first { $0.supportID == "nightstand-1" }?.refusal?.contains("ceiling") == true)
        #expect(choices.contains { $0.supportID == "crate-1" && $0.refusal == nil })
    }

    @Test func thePointerFindsTheTableThroughTheLampOnIt() throws {
        let layout = try Stack.loose()
        let room = try Stack.room().room
        let basket = try #require(layout.item("basket-1"))
        func target(_ point: Vec2, _ item: PlacedItem) -> Stacking.Target {
            Stacking.target(
                at: point, for: item, centeredAt: point, among: layout.items, in: room, excluding: [item.id])
        }
        #expect(target(Vec2(x: 0.2, z: 1.1), basket) == .support("nightstand-1"))
        #expect(target(Vec2(x: 1.0, z: 2.1), basket) == .support("bed-1"))
        #expect(target(Vec2(x: 2.8, z: 3.2), basket) == .nothingUnder)
        let bed = try #require(layout.item("bed-1"))
        #expect(target(Vec2(x: 2.8, z: 0.7), bed) == .unsuitable("bed-1 is too big to stand on crate-1."))
    }
}
