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
        for kind in [FurnitureKind.tv, .tableLamp, .wallLamp, .ceilingLight, .wallArt, .mirror] {
            #expect(!ItemFactory.addableKinds.contains(kind))
        }
    }

    // MARK: Mounted items (decision 314), at the points the plan review checked against `living-rect/good` (I1)

    private func livingRect() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    private func mounted(_ kind: FurnitureKind, at point: Vec2, in layout: Layout, room: PreparedRoom) throws
        -> PlacedItem
    {
        try ItemFactory.mountedItem(kind: kind, at: point, in: layout, room: room).get()
    }

    @Test func aLampStandsOnThePieceClicked() throws {
        let (room, layout) = try livingRect()
        let lamp = try mounted(.tableLamp, at: Vec2(x: 1.4, z: 3.2), in: layout, room: room)
        #expect(lamp.id == "table-lamp-2" && lamp.mount == .surface)
        #expect(abs(lamp.elevation - 0.43) < 1e-9)
        #expect(Resting.supports(of: layout.items + [lamp], tolerance: 0.05)[lamp.id] == "coffee-table-1")
    }

    @Test func aLampWithNothingUnderItIsRefused() throws {
        let (room, layout) = try livingRect()
        let result = ItemFactory.mountedItem(kind: .tableLamp, at: Vec2(x: 2.0, z: 2.3), in: layout, room: room)
        #expect(result == .failure(.noSupport(.tableLamp)))
        #expect(
            ItemFactory.MountedRefusal.noSupport(.tableLamp).description
                == "Click on a table, shelf, counter or other piece to stand the table lamp on.")
    }

    @Test func aLampOnASeatOrBedIsRefused() throws {
        let (room, layout) = try livingRect()
        #expect(
            ItemFactory.mountedItem(kind: .tableLamp, at: Vec2(x: 1.8, z: 4.405), in: layout, room: room)
                == .failure(.noSupport(.tableLamp)))
        let bedroom = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        let bedLayout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        let bed = try #require(bedLayout.item("bed-1"))
        #expect(
            ItemFactory.mountedItem(kind: .tableLamp, at: bed.position, in: bedLayout, room: bedroom)
                == .failure(.noSupport(.tableLamp)))
    }

    @Test func aTVOverAPieceStandsOnItAndElsewhereHangs() throws {
        let (room, good) = try livingRect()
        var layout = good
        layout.items.removeAll { $0.id == "tv-1" }
        let standing = try mounted(.tv, at: Vec2(x: 1.775, z: 0.225), in: layout, room: room)
        #expect(standing.mount == .surface && abs(standing.elevation - 0.55) < 1e-9)
        let hung = try mounted(.tv, at: Vec2(x: 4.2, z: 1.0), in: layout, room: room)
        #expect(hung.mount == .wall)
        #expect(abs(hung.position.x - (4.27 - 0.02 - 0.0325)) < 1e-9)
        #expect(hung.yawDegrees == 270)
        #expect(abs(hung.elevation - (1.3 - 0.3875)) < 1e-9)
    }

    @Test func aCeilingLightHangsAtTheIdealDrop() throws {
        let (room, layout) = try livingRect()
        let light = try mounted(.ceilingLight, at: Vec2(x: 2.6, z: 1.5), in: layout, room: room)
        #expect(light.mount == .surface)
        #expect(abs(light.elevation - 2.13) < 1e-9 && abs(light.size.height - 0.31) < 1e-9)
    }

    /// A wall lamp (decision 930) hangs on the nearest wall, its center `wallLampCenterHeight` up, facing the room.
    @Test func aWallLampHangsOnTheNearestWallAtItsOwnHeight() throws {
        let (room, layout) = try livingRect()
        let lamp = try mounted(.wallLamp, at: Vec2(x: 0.1, z: 0.95), in: layout, room: room)
        #expect(lamp.id == "wall-lamp-1" && lamp.name == "Wall lamp" && lamp.mount == .wall)
        #expect(lamp.yawDegrees == 90)
        let center = lamp.elevation + lamp.size.height / 2
        #expect(abs(center - room.constants.wallLampCenterHeight) < 1e-9)
        #expect(lamp.position.x - lamp.size.depth / 2 < 0.05 && lamp.position.x > lamp.size.depth / 2)
        let art = try mounted(.wallArt, at: Vec2(x: 0.1, z: 0.95), in: layout, room: room)
        #expect(abs(art.elevation + art.size.height / 2 - room.constants.wallMountCenterHeight) < 1e-9)
    }

    @Test func everyMountedItemLeavesTheLayoutValid() throws {
        let (room, good) = try livingRect()
        var withoutTV = good
        withoutTV.items.removeAll { $0.id == "tv-1" }
        let cases: [(FurnitureKind, Vec2, Layout)] = [
            (.tableLamp, Vec2(x: 1.4, z: 3.2), good), (.wallArt, Vec2(x: 1.8, z: 4.8), good),
            (.mirror, Vec2(x: 0.1, z: 4.3), good), (.wallLamp, Vec2(x: 0.1, z: 0.95), good),
            (.ceilingLight, Vec2(x: 2.6, z: 1.5), good),
            (.tv, Vec2(x: 1.775, z: 0.225), withoutTV), (.tv, Vec2(x: 4.2, z: 1.0), withoutTV),
        ]
        for (kind, point, layout) in cases {
            let item = try mounted(kind, at: point, in: layout, room: room)
            let result = EditApplier.apply([.place(item: item)], to: layout, in: room)
            let placed = try #require(result.layout, "\(kind)")
            #expect(result.refused.isEmpty, "\(kind)")
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: placed)
            #expect(report.isValid, "\(kind) \(report.findings.filter { $0.severity == .hard && $0.status == .fail })")
        }
    }

    @Test func theMountedKindsAreTheOnesNotAddedAtTheMiddle() {
        #expect(Set(ItemFactory.mountedKinds) == [.tv, .tableLamp, .wallLamp, .ceilingLight, .wallArt, .mirror])
        #expect(Set(ItemFactory.mountedKinds).isDisjoint(with: ItemFactory.addableKinds))
    }

    /// "TV" keeps its capitals, at the head of a group and inside a sentence (decision 1556).
    @Test func aKindInWordsKeepsTVInCapitals() {
        #expect(ItemFactory.words(.tvStand) == "TV stand")
        #expect(ItemFactory.words(.tv) == "TV")
        #expect(ItemFactory.words(.coffeeTable) == "Coffee table")
        #expect(ItemFactory.sentenceWords(.tvStand) == "TV stand")
        #expect(ItemFactory.sentenceWords(.coffeeTable) == "coffee table")
    }
}
