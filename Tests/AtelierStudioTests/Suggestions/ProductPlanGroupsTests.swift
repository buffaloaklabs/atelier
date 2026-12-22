import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Items grouped for one product (decision 1222).
struct ProductPlanGroupsTests {
    static func item(
        _ id: String, _ kind: FurnitureKind, width: Double, depth: Double = 0.5, height: Double = 0.6,
        locked: Bool = false
    ) -> PlacedItem {
        var item = PlacedItem(
            id: id, kind: kind, name: "Item", size: ItemSize(width: width, depth: depth, height: height),
            position: Vec2(x: 2, z: 2), yawDegrees: 0, placedBy: .user)
        item.locked = locked
        return item
    }

    @Test func theTwoArmchairsOfGoodAreOneGroup() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let unpieced = layout.items.filter { $0.pieceID == nil }
        let groups = ProductPlanGroups.groups(of: unpieced)
        let armchairs = groups.filter { $0.kind == .armchair }
        // armchair-1 is 0.85 m each way and reading-chair-1 0.80 m.
        #expect(armchairs == [ProductPlanGroup(itemIDs: ["armchair-1", "reading-chair-1"], kind: .armchair)])
        #expect(groups.filter { $0.kind != .armchair }.allSatisfy { $0.itemIDs.count == 1 })
        #expect(groups.flatMap(\.itemIDs).sorted() == unpieced.map(\.id).sorted())
    }

    @Test func groupsDoNotChain() {
        // The width tolerance is the larger of 6 in and 10%, 0.1524 m for tables this small: c agrees with b but not
        // with a, so c starts its own group.
        let a = Self.item("a", .sideTable, width: 0.40)
        let b = Self.item("b", .sideTable, width: 0.52)
        let c = Self.item("c", .sideTable, width: 0.64)
        #expect(ProductPlanGroups.sizesAgree(b, c))
        #expect(!ProductPlanGroups.sizesAgree(a, c))
        #expect(ProductPlanGroups.groups(of: [a, b, c]).map(\.itemIDs) == [["a", "b"], ["c"]])
    }

    @Test func aLockedItemIsAlone() {
        let first = Self.item("armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85)
        let second = Self.item("armchair-2", .armchair, width: 0.85, depth: 0.85, height: 0.85, locked: true)
        let third = Self.item("armchair-3", .armchair, width: 0.85, depth: 0.85, height: 0.85)
        #expect(
            ProductPlanGroups.groups(of: [first, second, third]).map(\.itemIDs) == [
                ["armchair-1", "armchair-3"], ["armchair-2"],
            ])
        #expect(ProductPlanGroups.groups(of: [second, first]).map(\.itemIDs) == [["armchair-2"], ["armchair-1"]])
    }

    @Test func onlyTheSameKindGroups() {
        let table = Self.item("a", .sideTable, width: 0.5)
        let stand = Self.item("b", .nightstand, width: 0.5)
        #expect(ProductPlanGroups.groups(of: [table, stand]).map(\.itemIDs) == [["a"], ["b"]])
    }
}
