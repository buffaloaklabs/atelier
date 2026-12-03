import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct ItemFactoryTests {
    @Test func aNewItemTakesTheLowestFreeIDAndATypicalSize() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let item = ItemFactory.item(kind: .coffeeTable, at: Vec2(x: 2, z: 2), in: layout)
        let range = FurnitureKind.coffeeTable.typicalSize.width
        #expect(item.id == "coffee-table-2")
        #expect(abs(item.size.width - (range.lowerBound + range.upperBound) / 2) < 1e-9)
        #expect(item.placedBy == .user)
        #expect(item.mount == .floor)
        #expect(item.yawDegrees == 0)
        #expect(!item.locked)
        #expect(item.position == Vec2(x: 2, z: 2))
        #expect(item.name == "Coffee table")
        #expect(ItemFactory.item(kind: .ottoman, at: .zero, in: layout).id == "ottoman-1")
    }

    @Test func onlyFloorKindsAreAddable() {
        #expect(ItemFactory.addableKinds.contains(.sofa))
        for kind in [FurnitureKind.tv, .tableLamp, .ceilingLight, .wallArt, .mirror] {
            #expect(!ItemFactory.addableKinds.contains(kind))
        }
    }
}
