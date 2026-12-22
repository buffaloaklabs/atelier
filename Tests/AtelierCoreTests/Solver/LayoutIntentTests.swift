import Foundation
import Testing

@testable import AtelierCore

/// `LayoutIntent.derive`: a layout's scoped items read back into a design intent, every other item kept as it stands
/// (decision 1205).
struct LayoutIntentTests {
    private let room: PreparedRoom
    private let good: Layout

    init() throws {
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func check(_ relationship: Relationship, in layout: Layout) -> RelationCheck.Status {
        RelationGeometry.check(
            relationship, in: layout, room: room, directions: room.directions, constants: room.constants
        ).status
    }

    private func onRugMembers(_ derived: DerivedIntent) -> [String] {
        derived.intent.relationships.flatMap { relationship -> [String] in
            if case .onRug(let items, _, _) = relationship { return items }
            return []
        }
    }

    /// A closet's item is kept as it stands and named by no relation, which the solver would refuse (decision 1316).
    @Test func aClosetsItemIsKept() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        var layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let closetDresser = try #require(layout.item("dresser-2"))
        layout.items.append(
            PlacedItem(
                id: "table-lamp-3", kind: .tableLamp, name: "Lamp", size: ItemSize(width: 0.2, depth: 0.2, height: 0.4),
                position: closetDresser.position, yawDegrees: 270, elevation: 0.8, mount: .surface, locked: false,
                placedBy: .user, zoneID: nil))
        let derived = try #require(LayoutIntent.derive(from: layout, scope: .room, in: room, profile: nil))
        #expect(!derived.scopedItemIDs.contains("dresser-2") && !derived.scopedItemIDs.contains("table-lamp-3"))
        #expect(derived.keptItems == layout.items.filter { ["dresser-2", "table-lamp-3"].contains($0.id) })
        #expect(!"\(derived.intent.relationships)".contains("dresser-2"))
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "dresser-2"), in: room, profile: nil) == nil)
    }

    @Test func solvingWithEverythingKeptPlacesTheScopedItem() throws {
        let derived = try #require(
            LayoutIntent.derive(from: good, scope: .item(id: "armchair-1"), in: room, profile: nil))
        #expect(derived.scopedItemIDs == ["armchair-1"])
        #expect(derived.keptItems == good.items.filter { $0.id != "armchair-1" })
        let item = try #require(derived.intent.items.first)
        #expect(derived.intent.items.count == 1)
        let armchair = try #require(good.item("armchair-1"))
        #expect(item.kind == .armchair)
        #expect(item.zoneID == "media")
        #expect(item.widthRange == LengthRange(min: armchair.size.width, max: armchair.size.width))
        #expect(item.depthRange == LengthRange(min: armchair.size.depth, max: armchair.size.depth))
        #expect(item.heightRange == LengthRange(min: armchair.size.height, max: armchair.size.height))
        #expect(item.required)
        #expect(item.isAnchor)
        #expect(item.mount == armchair.mount)

        let options = SolverOptions(
            count: 1, beamWidth: 4, posesPerItem: 6, hillClimbSteps: 10, evaluationBudget: 150, workers: 2)
        let input = SolverInput(
            room: room, intent: derived.intent, keptItems: derived.keptItems, seed: 1,
            createdAt: Date(timeIntervalSince1970: 1_790_000_000), options: options)
        let output = SolverRun(input: input).run()
        let solved = try #require(output.layouts.first, "\(output)")
        #expect(solved.report.isValid)
        for kept in derived.keptItems {
            #expect(solved.layout.item(kept.id) == kept, "\(kept.id)")
        }
        #expect(solved.layout.item("armchair-1") != nil)
    }

    @Test func aDerivedIntentHoldsOnlyRelationsThatHold() throws {
        let derived = try #require(LayoutIntent.derive(from: good, scope: .room, in: room, profile: nil))
        #expect(!derived.intent.relationships.isEmpty)
        for relationship in derived.intent.relationships {
            #expect(check(relationship, in: good) == .holds, "\(relationship)")
        }
        // Each kind of candidate the layout meets is derived.
        #expect(onRugMembers(derived).contains("armchair-1"))
        #expect(derived.intent.relationships.contains(.againstWall(item: "sofa-1", wallID: nil)))
        #expect(
            derived.intent.relationships.contains { relationship in
                guard case .beside(let item, let target, _, let gapRange) = relationship else { return false }
                return item == "side-table-1" && target == .item(id: "sofa-1") && gapRange == nil
            })
        // No wall is named.
        for relationship in derived.intent.relationships {
            if case .againstWall(_, let wallID) = relationship { #expect(wallID == nil) }
        }
        _ = try derived.intent.validated(in: room.room, keptItems: derived.keptItems)
    }

    @Test func aBrokenRelationIsNotDerived() throws {
        let before = try #require(
            LayoutIntent.derive(from: good, scope: .item(id: "armchair-1"), in: room, profile: nil))
        #expect(onRugMembers(before) == ["armchair-1"])

        var moved = good
        let index = try #require(moved.items.firstIndex { $0.id == "armchair-1" })
        moved.items[index].position = Vec2(x: 3.325, z: 1.2)
        let after = try #require(
            LayoutIntent.derive(from: moved, scope: .item(id: "armchair-1"), in: room, profile: nil))
        #expect(onRugMembers(after).isEmpty)
        for relationship in after.intent.relationships {
            #expect(check(relationship, in: moved) == .holds, "\(relationship)")
        }
    }

    @Test func lockedItemsAreKeptNotScoped() throws {
        var layout = good
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].locked = true
        let derived = try #require(LayoutIntent.derive(from: layout, scope: .room, in: room, profile: nil))
        #expect(!derived.scopedItemIDs.contains("sofa-1"))
        #expect(!derived.intent.items.contains { $0.id == "sofa-1" })
        #expect(derived.keptItems == [layout.items[index]])
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "sofa-1"), in: room, profile: nil) == nil)
        // The anchor passes to the zone's next seat.
        #expect(derived.intent.items.first { $0.id == "armchair-1" }?.isAnchor == true)
    }

    @Test func aZoneScopeTakesOnlyItsZone() throws {
        let derived = try #require(
            LayoutIntent.derive(from: good, scope: .zone(id: "reading"), in: room, profile: nil))
        #expect(derived.scopedItemIDs == ["reading-chair-1", "floor-lamp-1"])
        #expect(derived.intent.items.map(\.id) == ["reading-chair-1", "floor-lamp-1"])
        #expect(derived.keptItems.map(\.id) == good.items.map(\.id).filter { !derived.scopedItemIDs.contains($0) })
        #expect(derived.intent.zones.map(\.id) == ["media", "reading"])
        #expect(LayoutIntent.derive(from: good, scope: .zone(id: "dining"), in: room, profile: nil) == nil)
    }

    @Test func aRiderMovesWithItsSupport() throws {
        let derived = try #require(
            LayoutIntent.derive(from: good, scope: .item(id: "side-table-1"), in: room, profile: nil))
        #expect(derived.scopedItemIDs == ["side-table-1", "table-lamp-1"])

        var layout = good
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })
        layout.items[lamp].locked = true
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "side-table-1"), in: room, profile: nil) == nil)
    }

    /// The solver sets a surface item on a piece already standing, and `sofa-1` waits for the TV it faces, so without the
    /// TV's relation to its stand the TV would be placed first, on nothing, and no layout found.
    @Test func aRiderIsCenteredOnItsScopedSupport() throws {
        let tv = Relationship.centeredOn(item: "tv-1", target: .item(id: "tv-stand-1"))
        let lamp = Relationship.centeredOn(item: "table-lamp-1", target: .item(id: "side-table-1"))
        let derived = try #require(LayoutIntent.derive(from: good, scope: .room, in: room, profile: nil))
        #expect(derived.intent.relationships.contains(tv))
        #expect(derived.intent.relationships.contains(lamp))
        let order = SolverPlacementOrder.order(derived.intent, kept: derived.keptItems).map(\.id)
        #expect(try #require(order.firstIndex(of: "tv-stand-1")) < #require(order.firstIndex(of: "tv-1")))
        #expect(try #require(order.firstIndex(of: "side-table-1")) < #require(order.firstIndex(of: "table-lamp-1")))

        // On a kept support the lamp is free to go to another surface.
        let alone = try #require(
            LayoutIntent.derive(from: good, scope: .item(id: "table-lamp-1"), in: room, profile: nil))
        #expect(!alone.intent.relationships.contains(lamp))
    }

    @Test func aHeldSupportBringsNoneOfItsRiders() throws {
        var layout = good
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })
        layout.items[lamp].locked = true
        layout.items.append(
            PlacedItem(
                id: "book-1", kind: .other, name: "Book", size: ItemSize(width: 0.2, depth: 0.15, height: 0.05),
                position: Vec2(x: 3.1, z: 4.5), yawDegrees: 180, elevation: 0.6, mount: .surface,
                placedBy: .designer, zoneID: "media"))
        let stacks = RepairSession.stacks(in: layout, tolerance: room.constants.restingTolerance)
        #expect(stacks.carried["side-table-1"]?.sorted() == ["book-1", "table-lamp-1"])
        // The table holds a locked lamp, so it is kept, and its unlocked book stays with it.
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "side-table-1"), in: room, profile: nil) == nil)
        // The book named on its own is scoped alone.
        let book = try #require(LayoutIntent.derive(from: layout, scope: .item(id: "book-1"), in: room, profile: nil))
        #expect(book.scopedItemIDs == ["book-1"])
    }

    @Test func aZoneScopeNamingKeptItemsValidates() throws {
        var layout = good
        let rug = try #require(layout.items.firstIndex { $0.id == "rug-1" })
        layout.items[rug].locked = true
        let derived = try #require(
            LayoutIntent.derive(from: layout, scope: .zone(id: "media"), in: room, profile: nil))
        let keptIDs = Set(derived.keptItems.map(\.id))
        #expect(derived.intent.relationships.contains { $0.itemIDs.contains(where: keptIDs.contains) })
        #expect(
            derived.intent.relationships.contains { relationship in
                guard case .onRug(_, let rug, let legs) = relationship else { return false }
                return rug == "rug-1" && legs == .front
            })
        _ = try derived.intent.validated(in: room.room, keptItems: derived.keptItems)
    }

    @Test func anUnzonedItemTakesAZoneOfItsOwn() throws {
        let derived = try #require(
            LayoutIntent.derive(from: good, scope: .item(id: "plant-1"), in: room, profile: nil))
        let zone = try #require(derived.intent.zones.last)
        #expect(zone.id == "unzoned")
        #expect(zone.purpose == .storage)
        #expect(zone.focalPoint == nil)
        #expect(derived.intent.items.map(\.zoneID) == ["unzoned"])
        _ = try derived.intent.validated(in: room.room, keptItems: derived.keptItems)
    }

    @Test func anEmptyScopeIsNil() throws {
        #expect(LayoutIntent.derive(from: good, scope: .item(id: "no-such-item"), in: room, profile: nil) == nil)
        #expect(LayoutIntent.derive(from: good, scope: .zone(id: "no-such-zone"), in: room, profile: nil) == nil)
        var locked = good
        for index in locked.items.indices { locked.items[index].locked = true }
        #expect(LayoutIntent.derive(from: locked, scope: .room, in: room, profile: nil) == nil)
        #expect(LayoutIntent.derive(from: locked, scope: .zone(id: "reading"), in: room, profile: nil) == nil)
    }

    @Test func deriveIsDeterministic() throws {
        for scope: AlternativeScope in [.room, .zone(id: "media"), .item(id: "sofa-1")] {
            let first = LayoutIntent.derive(from: good, scope: scope, in: room, profile: nil)
            let second = LayoutIntent.derive(from: good, scope: scope, in: room, profile: nil)
            #expect(first != nil)
            #expect(first == second)
        }
    }
}
