import Foundation
import Testing

@testable import AtelierCore

/// `EditApplier`: a critic's `move`, `rotate` and `remove`, and a person's `lock`, `unlock`, `resize` and `place`,
/// applied to a layout through the validator.
struct EditApplierTests {
    static func room() throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room("living-rect"))
    }

    static func layout() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    /// The good layout with `id` locked.
    static func layout(locking id: String) throws -> Layout {
        var layout = try layout()
        let index = try #require(layout.items.firstIndex { $0.id == id })
        layout.items[index].locked = true
        return layout
    }

    /// Two nightstands moved by their spacing, a lamp on the first: the lamp lands over the second's old footprint,
    /// and the second's move must not carry it again (decision 626).
    @Test func aRiderCarriedOntoAnotherSupportIsNotCarriedTwice() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        var layout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        layout.items.removeAll { $0.id == "table-lamp-2" }
        let second = try #require(layout.items.firstIndex { $0.id == "nightstand-2" })
        layout.items[second].position = Vec2(x: 0.2, z: 1.7)
        let offset = Vec2(x: 0, z: 0.6)
        var operations: [EditOperation] = []
        for id in ["nightstand-1", "nightstand-2"] {
            operations.append(.move(itemID: id, position: try #require(layout.item(id)).position + offset))
        }
        let result = EditApplier.apply(operations, to: layout, in: room)
        #expect(result.refused.isEmpty)
        let moved = try #require(result.layout)
        for id in ["nightstand-1", "nightstand-2", "table-lamp-1"] {
            #expect(isClose(try #require(moved.item(id)).position, try #require(layout.item(id)).position + offset))
        }
    }

    /// A rider moved on its own onto another support rides with that support afterward, as before decision 626.
    @Test func aRiderMovedExplicitlyRidesItsNewSupport() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let coffee = try #require(layout.item("coffee-table-1")).position
        // A coffee table as tall as the side table, so the lamp rests on it once moved there.
        var raised = layout
        let index = try #require(raised.items.firstIndex { $0.id == "coffee-table-1" })
        raised.items[index].size.height = try #require(layout.item("side-table-1")).size.height
        let result = EditApplier.apply(
            [
                .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
                .move(itemID: "table-lamp-1", position: coffee),
                .move(itemID: "coffee-table-1", position: coffee + Vec2(x: 0.1, z: 0)),
            ], to: raised, in: room)
        let moved = try #require(result.layout)
        #expect(isClose(try #require(moved.item("table-lamp-1")).position, coffee + Vec2(x: 0.1, z: 0)))
    }

    @Test func aMoveCarriesWhatRestsOnIt() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [.move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3))], to: layout, in: room)
        let moved = try #require(result.layout)
        #expect(result.applied == [0] && result.refused.isEmpty && result.issues.isEmpty)
        let table = try #require(moved.item("side-table-1"))
        #expect(isClose(table.position, Vec2(x: 3.2, z: 4.3)))
        let lamp = try #require(moved.item("table-lamp-1"))  // it rode with its table
        #expect(abs(lamp.position.x - 3.2) < 1e-9 && abs(lamp.position.z - 4.3) < 1e-9)
        #expect(lamp.yawDegrees == 180)
        #expect(moved.provenance.path == .edited)
        // Nothing else moved.
        for item in layout.items where item.id != "side-table-1" && item.id != "table-lamp-1" {
            #expect(moved.item(item.id) == item)
        }
    }

    @Test func aRotateSnapsFurnitureToTheRoom() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply([.rotate(itemID: "sofa-1", yawDegrees: 180.6)], to: layout, in: room)
        let edited = try #require(result.layout)
        #expect(result.applied == [0])
        #expect(try #require(edited.item("sofa-1")).yawDegrees == 180)

        // A turn of the stand turns the TV on it about the stand's center: the TV stands 0.025 m in front of it.
        let turned = EditApplier.apply([.rotate(itemID: "tv-stand-1", yawDegrees: 89.5)], to: layout, in: room)
        #expect(turned.applied == [0])
        let stand = try #require(turned.layout?.item("tv-stand-1"))
        let tv = try #require(turned.layout?.item("tv-1"))
        #expect(stand.yawDegrees == 90)
        #expect(isClose(tv.yawDegrees, 90))
        #expect(isClose(tv.position, Vec2(x: 1.775 + 0.025, z: 0.225)), "\(tv.position)")

        // A yaw out of range is normalized first: −179.5° is 180.5°, nearest 180°.
        let negative = EditApplier.apply([.rotate(itemID: "sofa-1", yawDegrees: -179.5)], to: layout, in: room)
        #expect(try #require(negative.layout?.item("sofa-1")).yawDegrees == 180)
    }

    @Test func aTurnTheRoomDoesNotAllowIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .rotate(itemID: "sofa-1", yawDegrees: 183.5),
                .move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.5)),
            ], to: layout, in: room)
        #expect(result.applied == [1])
        #expect(result.refused.map(\.index) == [0])
        #expect(result.refused.map(\.reason) == [.yawNotAllowed])
        // The message names the allowed yaws on each side: 180° and 225°.
        #expect(
            result.refused[0].message.contains("180°") && result.refused[0].message.contains("225°"),
            "\(result.refused[0].message)")
        let edited = try #require(result.layout)
        #expect(edited.item("sofa-1") == layout.item("sofa-1"))
        #expect(isClose(try #require(edited.item("plant-1")).position, Vec2(x: 3.9, z: 4.5)))
    }

    /// A person's turn (`turnsFreely`) keeps the yaw asked, normalized, under any profile; a critic's is still held to
    /// the item's yaws, and a locked item is still refused (decision 1398).
    @Test func aPersonsTurnKeepsAnyYaw() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let free = EditApplier.apply(
            [.rotate(itemID: "sofa-1", yawDegrees: -15)], to: layout, in: room, turnsFreely: true)
        #expect(free.applied == [0] && free.refused.isEmpty)
        #expect(try #require(free.layout?.item("sofa-1")).yawDegrees == 345)
        let typed = EditApplier.apply(
            [.rotate(itemID: "sofa-1", yawDegrees: 183.5)], to: layout, in: room,
            profile: ProfileTestSupport.profile(allowsAngledFurniture: true), turnsFreely: true)
        #expect(try #require(typed.layout?.item("sofa-1")).yawDegrees == 183.5)
        let critic = EditApplier.apply([.rotate(itemID: "sofa-1", yawDegrees: 345)], to: layout, in: room)
        #expect(critic.refused.map(\.reason) == [.yawNotAllowed])
        let locked = EditApplier.apply(
            [.rotate(itemID: "armchair-1", yawDegrees: 285)], to: try Self.layout(locking: "armchair-1"), in: room,
            turnsFreely: true)
        #expect(locked.refused.map(\.reason) == [.lockedItem])
    }

    /// A person's turn carries what rests on the item through the same turn, unsnapped: a television on its console,
    /// the console turned 15° six times, ends a quarter turn round with the console, still over it (decision 1398).
    @Test func aPersonsTurnTurnsItsRidersByTheSameTurn() throws {
        let room = try Self.room()
        var layout = try Self.layout()
        let stand = try #require(layout.item("tv-stand-1"))
        let tv = try #require(layout.item("tv-1"))
        let offset = tv.position - stand.position
        for step in 1...6 {
            let yaw = Angle.normalized(stand.yawDegrees + Double(step) * 15)
            let result = EditApplier.apply(
                [.rotate(itemID: "tv-stand-1", yawDegrees: yaw)], to: layout, in: room, turnsFreely: true)
            #expect(result.refused.isEmpty)
            layout = try #require(result.layout)
            let turnedTV = try #require(layout.item("tv-1"))
            #expect(abs(Angle.normalized(turnedTV.yawDegrees - tv.yawDegrees) - Double(step) * 15) < 1e-6)
        }
        #expect(abs(try #require(layout.item("tv-stand-1")).yawDegrees - 90) < 1e-6)
        let turnedTV = try #require(layout.item("tv-1"))
        #expect(abs(turnedTV.yawDegrees - Angle.normalized(tv.yawDegrees + 90)) < 1e-6)
        #expect(isClose(turnedTV.position, stand.position + offset.rotated(byDegrees: 90), within: 1e-6))
    }

    @Test func aRugKeepsItsTurnOnlyWhenAllowed() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        #expect(try #require(layout.item("rug-1")).yawDegrees == 0)
        let operations: [EditOperation] = [.rotate(itemID: "rug-1", yawDegrees: 380)]

        // With no profile, or one that only allows angled furniture, 20° is no yaw a rug may take.
        for profile in [nil, ProfileTestSupport.profile(allowsAngledFurniture: true)] {
            let refused = EditApplier.apply(operations, to: layout, in: room, profile: profile)
            #expect(refused.applied.isEmpty)
            #expect(refused.refused.map(\.reason) == [.yawNotAllowed])
            #expect(try #require(refused.layout?.item("rug-1")).yawDegrees == 0)
        }
        // A turn near one of the room's yaws snaps.
        let squared = EditApplier.apply([.rotate(itemID: "rug-1", yawDegrees: 90.5)], to: layout, in: room)
        #expect(squared.applied == [0])
        #expect(try #require(squared.layout?.item("rug-1")).yawDegrees == 90)

        let allowed = EditApplier.apply(
            operations, to: layout, in: room, profile: ProfileTestSupport.profile(allowsRugsOffDirections: true))
        #expect(allowed.applied == [0] && allowed.refused.isEmpty)
        #expect(isClose(try #require(allowed.layout?.item("rug-1")).yawDegrees, 20))
        // The flag is for rugs: furniture still keeps to its yaws.
        let chair = EditApplier.apply(
            [.rotate(itemID: "armchair-1", yawDegrees: 250), .rotate(itemID: "sofa-1", yawDegrees: 179.6)],
            to: layout, in: room, profile: ProfileTestSupport.profile(allowsRugsOffDirections: true))
        #expect(chair.applied == [1])
        #expect(chair.refused.map(\.reason) == [.yawNotAllowed])
        #expect(try #require(chair.layout?.item("armchair-1")).yawDegrees == 270)
    }

    @Test func rotateAcceptsAFifteenDegreeStepOnlyUnderAnAngledProfile() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let operations: [EditOperation] = [.rotate(itemID: "armchair-1", yawDegrees: 255.4)]

        for profile in [nil, ProfileTestSupport.profile()] {
            let refused = EditApplier.apply(operations, to: layout, in: room, profile: profile)
            #expect(refused.applied.isEmpty)
            #expect(refused.refused.map(\.reason) == [.yawNotAllowed])
            #expect(refused.refused[0].message.contains("225°") && refused.refused[0].message.contains("270°"))
            #expect(try #require(refused.layout?.item("armchair-1")).yawDegrees == 270)
        }

        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let result = EditApplier.apply(operations, to: layout, in: room, profile: angled)
        #expect(result.applied == [0])
        let chair = try #require(result.layout?.item("armchair-1"))
        #expect(isClose(chair.yawDegrees, 255), "\(chair.yawDegrees)")
        let edited = try #require(result.layout)
        let allowed = ProfileYaws.yaws(
            for: chair, zone: chair.zoneID.flatMap { edited.zone($0) }, in: room, layout: edited, profile: angled)
        #expect(allowed.contains { isClose($0, chair.yawDegrees) })
    }

    @Test func theFocalYawIsAcceptedUnderAnAngledProfile() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let chair = try #require(layout.item("armchair-1"))
        let focal = try #require(
            ProfileYaws.focalYaw(for: chair, zone: layout.zone("media"), in: room, layout: layout))
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let steps = ProfileYaws.yaws(for: chair, zone: nil, in: room, layout: layout, profile: angled)
        // The focal yaw is none of the room's yaws or the profile's steps.
        #expect(steps.allSatisfy { RoomDirections.difference($0, focal, period: 360) > RoomDirections.mergeTolerance })

        let operations: [EditOperation] = [.rotate(itemID: "armchair-1", yawDegrees: focal + 0.3)]
        let result = EditApplier.apply(operations, to: layout, in: room, profile: angled)
        #expect(result.applied == [0])
        #expect(isClose(try #require(result.layout?.item("armchair-1")).yawDegrees, focal))
        #expect(EditApplier.apply(operations, to: layout, in: room).refused.map(\.reason) == [.yawNotAllowed])
    }

    @Test func aTurnedRiderKeepsToItsOwnYaws() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        // The stand may take 15° under the profile; the TV on it may not, so it takes the nearest of its own yaws.
        let result = EditApplier.apply(
            [.rotate(itemID: "tv-stand-1", yawDegrees: 15)], to: layout, in: room, profile: angled)
        #expect(result.applied == [0])
        let edited = try #require(result.layout)
        #expect(isClose(try #require(edited.item("tv-stand-1")).yawDegrees, 15))
        let tv = try #require(edited.item("tv-1"))
        #expect(tv.yawDegrees == 0, "\(tv.yawDegrees)")
        let yaws = ProfileYaws.yaws(for: tv, zone: edited.zone("media"), in: room, layout: edited, profile: angled)
        #expect(yaws.contains { isClose($0, tv.yawDegrees) })
        // Its offset from the stand's center still turns with the stand.
        #expect(isClose(tv.position, Vec2(x: 1.775, z: 0.225) + Vec2(x: 0, z: 0.025).rotated(byDegrees: 15)))
    }

    @Test func aLockedItemIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout(locking: "sofa-1")
        let result = EditApplier.apply(
            [
                .move(itemID: "sofa-1", position: Vec2(x: 2, z: 4.4)),
                .rotate(itemID: "sofa-1", yawDegrees: 0),
                .remove(itemID: "sofa-1"),
                .move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.5)),
            ], to: layout, in: room)
        #expect(result.applied == [3])
        #expect(result.refused.map(\.index) == [0, 1, 2])
        #expect(result.refused.allSatisfy { $0.reason == .lockedItem })
        #expect(result.refused[0].message.contains("sofa-1"))
        let edited = try #require(result.layout)
        #expect(edited.item("sofa-1") == layout.item("sofa-1"))

        // A table carrying a locked lamp is held by it: moving the table would move the lamp.
        let lampLocked = try Self.layout(locking: "table-lamp-1")
        let carried = EditApplier.apply(
            [
                .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
                .rotate(itemID: "side-table-1", yawDegrees: 90),
                .remove(itemID: "side-table-1"),
            ],
            to: lampLocked, in: room)
        #expect(carried.applied.isEmpty)
        #expect(carried.refused.map(\.reason) == [.lockedItem, .lockedItem, .lockedItem])
        #expect(carried.refused[0].message.contains("table-lamp-1"))
        #expect(carried.layout == lampLocked)
    }

    @Test func anUnknownItemIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .move(itemID: "sofa-9", position: Vec2(x: 2, z: 2)),
                .rotate(itemID: "", yawDegrees: 90),
                .remove(itemID: "lamp"),
            ], to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.refused.map(\.reason) == [.unknownItem, .unknownItem, .unknownItem])
        #expect(result.refused.map(\.index) == [0, 1, 2])
        #expect(result.refused[0].message.contains("sofa-9"))
        #expect(result.layout == layout)
    }

    @Test func unsupportedOperationsAreRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let operations: [EditOperation] = [
            .swap(itemID: "sofa-1", constraint: "something smaller"),
            .add(
                item: ItemIntent(
                    id: "plant-2", kind: .plant, zoneID: "media", widthRange: LengthRange(min: 0.3, max: 0.5),
                    depthRange: LengthRange(min: 0.3, max: 0.5), heightRange: LengthRange(min: 0.5, max: 1.5),
                    required: false, isAnchor: false, mount: .floor)),
            .restyle(instruction: "warmer"),
            .changeZoneIntent(zoneID: "media", purpose: .conversation),
            .tryAlternative(scope: .room),
        ]
        let result = EditApplier.apply(operations, to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.refused.map(\.index) == Array(0..<5))
        #expect(result.refused.allSatisfy { $0.reason == .unsupported })
        #expect(result.layout == layout)
    }

    /// `setZonePurpose` changes the zone's purpose and moves nothing (decision 1201).
    @Test func setZonePurposeChangesOnlyThePurpose() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let zone = try #require(layout.zones.first)
        #expect(zone.purpose != .reading)
        let result = EditApplier.apply([.setZonePurpose(zoneID: zone.id, purpose: .reading)], to: layout, in: room)
        #expect(result.refused.isEmpty)
        #expect(result.applied == [0])
        let edited = try #require(result.layout)
        #expect(edited.zones.first { $0.id == zone.id }?.purpose == .reading)
        #expect(edited.items == layout.items)
        var expectedZones = layout.zones
        expectedZones[0].purpose = .reading
        #expect(edited.zones == expectedZones)
    }

    @Test func setZonePurposeOfAnUnknownZoneIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply([.setZonePurpose(zoneID: "zone-9", purpose: .reading)], to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.refused.map(\.reason) == [.unknownZone])
        #expect(result.refused.first?.message.contains("zone-9") == true)
        #expect(result.layout == layout)
    }

    /// The five operations the designer conversation resolves into others stay refused when handed over raw
    /// (decision 1201).
    @Test func theFiveStayUnsupported() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let operations: [EditOperation] = [
            .swap(itemID: "sofa-1", constraint: "something narrower"),
            .add(
                item: ItemIntent(
                    id: "plant-2", kind: .plant, zoneID: "media", widthRange: LengthRange(min: 0.3, max: 0.5),
                    depthRange: LengthRange(min: 0.3, max: 0.5), heightRange: LengthRange(min: 0.5, max: 1.5),
                    required: false, isAnchor: false, mount: .floor)),
            .restyle(instruction: "brighter"),
            .changeZoneIntent(zoneID: "media", purpose: .reading),
            .tryAlternative(scope: .zone(id: "media")),
        ]
        for operation in operations {
            let result = EditApplier.apply([operation], to: layout, in: room)
            #expect(result.refused.map(\.reason) == [.unsupported], "\(operation)")
            #expect(result.layout == layout)
        }
    }

    @Test func aNonFinitePositionIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .move(itemID: "sofa-1", position: Vec2(x: .nan, z: 4)),
                .move(itemID: "sofa-1", position: Vec2(x: 2, z: .infinity)),
                .rotate(itemID: "sofa-1", yawDegrees: .infinity),
            ], to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.refused.map(\.reason) == [.notFinite, .notFinite, .notFinite])
        #expect(result.layout == layout)
    }

    @Test func theSameItemTwiceIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.5)),
                .rotate(itemID: "plant-1", yawDegrees: 90),
                .move(itemID: "plant-1", position: Vec2(x: 3.8, z: 4.5)),
                .remove(itemID: "side-table-1"),
                .rotate(itemID: "table-lamp-1", yawDegrees: 90),
            ], to: layout, in: room)
        // A move then a turn of one item are two edits; a second move, or an edit of an item removed (with what rests
        // on it) earlier, is refused.
        #expect(result.applied == [0, 1, 3])
        #expect(result.refused.map(\.index) == [2, 4])
        #expect(result.refused.map(\.reason) == [.sameItemTwice, .sameItemTwice])
        let plant = try #require(result.layout?.item("plant-1"))
        #expect(isClose(plant.position, Vec2(x: 3.9, z: 4.5)) && plant.yawDegrees == 90)
    }

    @Test func aMoveOutsideTheRoomIsRefused() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .remove(itemID: "plant-1"),
                .move(itemID: "sofa-1", position: Vec2(x: 40, z: 4.4)),
                .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
            ], to: layout, in: room)
        #expect(result.applied == [0, 2])
        #expect(result.refused.map(\.index) == [1])
        #expect(result.refused.map(\.reason) == [.outsideRoom])
        #expect(result.refused[0].message.contains("sofa-1"))
        let edited = try #require(result.layout)
        #expect(edited.item("sofa-1") == layout.item("sofa-1"))
        #expect(edited.item("plant-1") == nil)
        #expect(isClose(try #require(edited.item("side-table-1")).position, Vec2(x: 3.2, z: 4.3)))

        // An item that only reaches past a wall, its center inside, is the rules' to judge.
        let pastWall = EditApplier.apply(
            [.move(itemID: "plant-1", position: Vec2(x: 4.1, z: 4.5))], to: layout, in: room)
        #expect(pastWall.applied == [0] && pastWall.layout != nil)
    }

    /// A person's edit may put an item in a closet, or in the wall before one, where the rules judge it; a critic's may
    /// not, and is told only that it is outside the room (decision 1325).
    @Test func onlyAPersonsMoveMayGoIntoACloset() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let inCloset = Vec2(x: 1.375, z: -1.35)
        for position in [inCloset, Vec2(x: 1.375, z: -0.05)] {
            let move = EditOperation.move(itemID: "dresser-1", position: position)
            let person = EditApplier.apply([move], to: layout, in: room, placesInClosets: true)
            #expect(person.refused.isEmpty)
            #expect(person.layout?.item("dresser-1")?.position == position)
            let critic = EditApplier.apply([move], to: layout, in: room)
            #expect(critic.refused.map(\.reason) == [.outsideRoom])
            #expect(critic.refused.allSatisfy { !$0.message.lowercased().contains("closet") })
        }
        // A closet's item belongs to no zone, and one in the wall is still the room's.
        let moved = EditApplier.apply(
            [.move(itemID: "dresser-1", position: inCloset)], to: layout, in: room, placesInClosets: true)
        #expect(layout.item("dresser-1")?.zoneID == "storage")
        #expect(moved.layout.map { $0.item("dresser-1")?.zoneID == nil } == true)
        // Past the closet is outside for a person too, and so is beside it.
        for position in [Vec2(x: 1.375, z: -2.5), Vec2(x: 3, z: -1.35)] {
            let move = EditOperation.move(itemID: "dresser-1", position: position)
            let result = EditApplier.apply([move], to: layout, in: room, placesInClosets: true)
            #expect(result.refused.map(\.reason) == [.outsideRoom], "\(position)")
        }
    }

    /// A closet's item belongs to no zone, so a zone's focal item is refused in words a person reads, carried or not.
    @Test func aZonesFocalItemMayNotGoIntoACloset() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        var layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let position = Vec2(x: 0.7, z: -1.1)
        let bed = EditApplier.apply(
            [.move(itemID: "bed-1", position: position)], to: layout, in: room, placesInClosets: true)
        #expect(bed.layout == layout && bed.issues.isEmpty)
        #expect(bed.refused.map(\.reason) == [.focalPoint])
        #expect(
            bed.refused.map(\.message) == ["bed-1 is its zone's focal point, so it can't move into a closet."])
        // Within the room, and into the wall before the closet, it is judged as any item is.
        let inWall = EditApplier.apply(
            [.move(itemID: "bed-1", position: Vec2(x: 1.375, z: -0.05))], to: layout, in: room, placesInClosets: true)
        #expect(inWall.refused.isEmpty && inWall.layout != nil)

        let zone = try #require(layout.zones.firstIndex { $0.id == "sleeping" })
        layout.zones[zone].focalPoint = .item(id: "table-lamp-1")
        let carried = EditApplier.apply(
            [.move(itemID: "nightstand-1", position: position)], to: layout, in: room, placesInClosets: true)
        #expect(
            carried.refused.map(\.message) == [
                "table-lamp-1 is its zone's focal point, so nightstand-1 can't carry it into a closet."
            ])
        // For a critic a closet is outside the room, as before.
        #expect(
            EditApplier.apply([.move(itemID: "bed-1", position: position)], to: layout, in: room).refused.map(\.reason)
                == [.outsideRoom])
    }

    /// A dresser before `door-6`, in the hall 0.17 m from the closet, with a lamp at its end that is its zone's focal
    /// point. A quarter turn swings the lamp through the doorway, to x = 6.3, while the dresser's center stays.
    private static func dresserWithAFocalLamp() throws -> (room: PreparedRoom, layout: Layout) {
        let dresser = ClosetSamples.dresser(at: Vec2(x: 5.95, z: 2.2))
        let lamp = PlacedItem(
            id: "lamp-1", kind: .tableLamp, name: "Lamp", size: ItemSize(width: 0.2, depth: 0.2, height: 0.5),
            position: Vec2(x: 5.95, z: 2.55), yawDegrees: 270, elevation: 0.8, mount: .surface, locked: false,
            placedBy: .designer, zoneID: "storage", rationale: nil)
        let room = try PreparedRoom(ClosetSamples.hallWithCloset())
        let layout = makeLayout(
            items: [dresser, lamp],
            zones: [Zone(id: "storage", purpose: .storage, focalPoint: .item(id: "lamp-1"))], roomID: "hall")
        return (room, try layout.validated(in: room.room))
    }

    /// A turn can swing a rider into a closet as a move can carry one there (decision 1433).
    @Test(arguments: [true, false])
    func turningAFocalRiderIntoAClosetIsRefusedInWords(turnsFreely: Bool) throws {
        let (room, layout) = try Self.dresserWithAFocalLamp()
        let result = EditApplier.apply(
            [.rotate(itemID: "dresser-9", yawDegrees: 0)], to: layout, in: room, turnsFreely: turnsFreely,
            placesInClosets: true)
        #expect(result.layout == layout && result.applied.isEmpty && result.issues.isEmpty)
        #expect(result.refused.map(\.reason) == [.focalPoint])
        #expect(
            result.refused.first?.message
                == "lamp-1 is its zone's focal point, so dresser-9 can't turn it into a closet.")
        // Turned the other way the lamp stays in the hall.
        let away = EditApplier.apply(
            [.rotate(itemID: "dresser-9", yawDegrees: 180)], to: layout, in: room, turnsFreely: turnsFreely,
            placesInClosets: true)
        #expect(away.refused.isEmpty)
        #expect(isClose(try #require(away.layout?.item("lamp-1")).position, Vec2(x: 5.6, z: 2.2)))
    }

    /// A lamp that is no focal point goes into the closet with the turn, and leaves its zone.
    @Test func turningAnotherRiderIntoAClosetTakesItOutOfItsZone() throws {
        let (room, focal) = try Self.dresserWithAFocalLamp()
        var layout = focal
        layout.zones[0].focalPoint = nil
        let result = EditApplier.apply(
            [.rotate(itemID: "dresser-9", yawDegrees: 0)], to: layout, in: room, placesInClosets: true)
        #expect(result.refused.isEmpty)
        let lamp = try #require(result.layout?.item("lamp-1"))
        #expect(isClose(lamp.position, Vec2(x: 6.3, z: 2.2)) && lamp.zoneID == nil)
    }

    /// For a critic the turn is applied and the layout does not validate, as before, in no words about a refusal.
    @Test func withoutPlacesInClosetsATurnIsAsBefore() throws {
        let (room, layout) = try Self.dresserWithAFocalLamp()
        let result = EditApplier.apply([.rotate(itemID: "dresser-9", yawDegrees: 0)], to: layout, in: room)
        #expect(result.refused.isEmpty && result.applied == [0])
        #expect(result.layout == nil)
        #expect(result.issues.map(\.path).contains("/zones/0/focalPoint"), "\(result.issues)")
    }

    /// What rests on an item is judged by the same test as the item.
    @Test func aRiderGoesIntoAClosetWithItsSupport() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let position = Vec2(x: 0.7, z: -1.1)
        let move = EditOperation.move(itemID: "nightstand-1", position: position)
        let person = EditApplier.apply([move], to: layout, in: room, placesInClosets: true)
        #expect(person.layout?.item("nightstand-1")?.position == position)
        #expect(isClose(try #require(person.layout?.item("table-lamp-1")).position, position))
        #expect(EditApplier.apply([move], to: layout, in: room).refused.map(\.reason) == [.outsideRoom])
    }

    @Test func anEditThatDoesNotValidateReturnsItsIssues() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        // Removing the media zone's focal TV leaves the zone facing nothing, which the validator reports.
        let removed = EditApplier.apply([.remove(itemID: "tv-1")], to: layout, in: room)
        #expect(removed.layout == nil)
        #expect(removed.applied == [0])
        #expect(removed.issues.map(\.path) == ["/zones/0/focalPoint"], "\(removed.issues)")
    }

    @Test func removingASupportRemovesItsRiders() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply([.remove(itemID: "side-table-1")], to: layout, in: room)
        let edited = try #require(result.layout)
        #expect(result.applied == [0])
        #expect(edited.item("side-table-1") == nil && edited.item("table-lamp-1") == nil)
        #expect(edited.items.count == layout.items.count - 2)
        // A rider removed alone leaves its support.
        let lampOnly = EditApplier.apply([.remove(itemID: "table-lamp-1")], to: layout, in: room)
        #expect(lampOnly.layout?.item("side-table-1") == layout.item("side-table-1"))
        #expect(lampOnly.layout?.item("table-lamp-1") == nil)
    }

    /// The good layout with a stack of books on the side table and the lamp on the books: a rider on a rider.
    static func stackedLayout() throws -> Layout {
        var layout = try layout()
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })
        layout.items[lamp].position = Vec2(x: 3.3, z: 4.58)
        layout.items[lamp].elevation = 0.68
        layout.items.insert(
            PlacedItem(
                id: "books-1", kind: .other, name: "Stack of books",
                size: ItemSize(width: 0.3, depth: 0.3, height: 0.08),
                position: Vec2(x: 3.3, z: 4.58), yawDegrees: 180, elevation: 0.6, mount: .surface, placedBy: .designer,
                zoneID: "media"),
            at: lamp)
        let supports = Resting.supports(of: layout.items, tolerance: RuleConstants.standard.restingTolerance)
        #expect(supports["books-1"] == "side-table-1" && supports["table-lamp-1"] == "books-1")
        return layout
    }

    @Test func aStackOfThreeMovesTurnsAndGoesTogether() throws {
        let room = try Self.room()
        let layout = try Self.stackedLayout()

        let moved = EditApplier.apply(
            [.move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3))], to: layout, in: room)
        #expect(moved.applied == [0])
        for id in ["books-1", "table-lamp-1"] {
            #expect(isClose(try #require(moved.layout?.item(id)).position, Vec2(x: 3.3, z: 4.3)), "\(id)")
        }

        let turned = EditApplier.apply([.rotate(itemID: "side-table-1", yawDegrees: 90)], to: layout, in: room)
        #expect(turned.applied == [0])
        let expected = Vec2(x: 3.2, z: 4.58) + Vec2(x: 0.1, z: 0).rotated(byDegrees: -90)
        for id in ["books-1", "table-lamp-1"] {
            let rider = try #require(turned.layout?.item(id))
            #expect(isClose(rider.position, expected), "\(id) \(rider.position)")
            #expect(rider.yawDegrees == 90, "\(id)")
        }

        let removed = EditApplier.apply([.remove(itemID: "side-table-1")], to: layout, in: room)
        #expect(removed.applied == [0])
        let left = try #require(removed.layout)
        #expect(left.items.count == layout.items.count - 3)
        #expect(["side-table-1", "books-1", "table-lamp-1"].allSatisfy { left.item($0) == nil })

        // Moving the middle of the stack takes the lamp with it and leaves the table.
        let middle = EditApplier.apply(
            [.move(itemID: "books-1", position: Vec2(x: 3.15, z: 4.58))], to: layout, in: room)
        #expect(isClose(try #require(middle.layout?.item("table-lamp-1")).position, Vec2(x: 3.15, z: 4.58)))
        #expect(middle.layout?.item("side-table-1") == layout.item("side-table-1"))
    }

    @Test func laterOperationsSeeEarlierOnes() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        // The lamp lifted off its table first no longer rests on it, so a later move of the table leaves it.
        let result = EditApplier.apply(
            [
                .move(itemID: "table-lamp-1", position: Vec2(x: 3.9, z: 3.2)),
                .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
            ], to: layout, in: room)
        #expect(result.applied == [0, 1])
        let lamp = try #require(result.layout?.item("table-lamp-1"))
        #expect(isClose(lamp.position, Vec2(x: 3.9, z: 3.2)), "\(lamp.position)")
        // In the other order, the table carries the lamp and the lamp's own move then starts from there.
        let reversed = EditApplier.apply(
            [
                .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
                .move(itemID: "table-lamp-1", position: Vec2(x: 3.25, z: 4.3)),
            ], to: layout, in: room)
        #expect(reversed.applied == [0, 1])
        let carried = try #require(reversed.layout?.item("table-lamp-1"))
        #expect(isClose(carried.position, Vec2(x: 3.25, z: 4.3)), "\(carried.position)")
    }

    @Test func provenanceKeepsModelAndProfile() throws {
        let room = try Self.room()
        var layout = try Self.layout()
        layout.provenance = LayoutProvenance(
            path: .direct, model: "made-up-model", createdAt: Date(timeIntervalSince1970: 1_000),
            profileID: "test-style")
        let result = EditApplier.apply([.remove(itemID: "plant-1")], to: layout, in: room)
        let edited = try #require(result.layout)
        #expect(
            edited.provenance
                == LayoutProvenance(
                    path: .edited, model: "made-up-model", createdAt: Date(timeIntervalSince1970: 1_000),
                    profileID: "test-style"))
    }

    @Test func applyIsPure() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let copy = layout
        let operations: [EditOperation] = [
            .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),
            .rotate(itemID: "sofa-1", yawDegrees: 2),
            .remove(itemID: "plant-1"),
        ]
        let first = EditApplier.apply(operations, to: layout, in: room)
        let second = EditApplier.apply(operations, to: layout, in: room)
        #expect(layout == copy)
        #expect(first == second)
        let encoded = try ContractCoding.encoder.encode(first)
        #expect(try ContractCoding.decoder.decode(EditResult.self, from: encoded) == first)
    }

    // MARK: - Lock, unlock, resize and place (decision 251)

    @Test func lockAndUnlockApply() throws {
        let room = try Self.room()
        let locked = try #require(EditApplier.apply([.lock(itemID: "sofa-1")], to: try Self.layout(), in: room).layout)
        #expect(locked.item("sofa-1")?.locked == true)
        let refused = EditApplier.apply([.move(itemID: "sofa-1", position: Vec2(x: 2, z: 2))], to: locked, in: room)
        #expect(refused.refused.map(\.reason) == [.lockedItem])
        let unlocked = try #require(EditApplier.apply([.unlock(itemID: "sofa-1")], to: locked, in: room).layout)
        #expect(unlocked.item("sofa-1")?.locked == false)
    }

    @Test func lockingALockedItemOrOneWithALockedRiderApplies() throws {
        let room = try Self.room()
        let locked = try Self.layout(locking: "sofa-1")
        let again = EditApplier.apply([.lock(itemID: "sofa-1")], to: locked, in: room)
        #expect(again.applied == [0] && again.refused.isEmpty)
        #expect(again.layout?.item("sofa-1")?.locked == true)
        let carrying = try Self.layout(locking: "table-lamp-1")
        let table = EditApplier.apply([.lock(itemID: "side-table-1")], to: carrying, in: room)
        #expect(table.applied == [0] && table.layout?.item("side-table-1")?.locked == true)
    }

    @Test func lockAndUnlockRefuseAnUnknownOrRemovedItem() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [
                .lock(itemID: "nope"), .unlock(itemID: "nope"), .remove(itemID: "plant-1"), .lock(itemID: "plant-1"),
                .unlock(itemID: "plant-1"),
            ],
            to: layout, in: room)
        #expect(result.refused.map(\.reason) == [.unknownItem, .unknownItem, .sameItemTwice, .sameItemTwice])
        #expect(result.applied == [2])
    }

    @Test func unlockThenMoveEditsALockedItem() throws {
        let room = try Self.room()
        let result = EditApplier.apply(
            [.unlock(itemID: "plant-1"), .move(itemID: "plant-1", position: Vec2(x: 1, z: 1))],
            to: try Self.layout(locking: "plant-1"), in: room)
        #expect(result.applied == [0, 1])
        #expect(result.layout?.item("plant-1")?.position == Vec2(x: 1, z: 1))
    }

    @Test func resizeKeepsTheCenterAndRefusesALockedItem() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let sofa = try #require(layout.item("sofa-1"))
        let size = ItemSize(width: 2.0, depth: 0.9, height: 0.8)
        let resized = try #require(
            EditApplier.apply([.resize(itemID: "sofa-1", size: size)], to: layout, in: room).layout)
        #expect(resized.item("sofa-1")?.size == size)
        #expect(resized.item("sofa-1")?.position == sofa.position)
        let refused = EditApplier.apply(
            [.resize(itemID: "sofa-1", size: size)], to: try Self.layout(locking: "sofa-1"), in: room)
        #expect(refused.refused.map(\.reason) == [.lockedItem])
    }

    @Test func resizeKeepsRidersAndRefusesALockedRiderAndASecondResize() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let lamp = try #require(layout.item("table-lamp-1"))
        let table = try #require(layout.item("side-table-1"))
        var size = table.size
        size.width += 0.1
        let result = EditApplier.apply(
            [.resize(itemID: "side-table-1", size: size), .resize(itemID: "side-table-1", size: size)], to: layout,
            in: room)
        #expect(result.applied == [0] && result.refused.map(\.reason) == [.sameItemTwice])
        let edited = try #require(result.layout)
        #expect(edited.item("table-lamp-1")?.position == lamp.position)
        #expect(edited.item("side-table-1")?.position == table.position)
        let locked = EditApplier.apply(
            [.resize(itemID: "side-table-1", size: size)], to: try Self.layout(locking: "table-lamp-1"), in: room)
        #expect(locked.refused.map(\.reason) == [.lockedItem])
    }

    @Test func aNonFiniteSizeIsRefused() throws {
        let result = EditApplier.apply(
            [.resize(itemID: "sofa-1", size: ItemSize(width: .nan, depth: 0.9, height: 0.8))], to: try Self.layout(),
            in: try Self.room())
        #expect(result.refused.map(\.reason) == [.notFinite])
    }

    @Test func aZeroSizeIsReportedByTheValidator() throws {
        let result = EditApplier.apply(
            [.resize(itemID: "sofa-1", size: ItemSize(width: 0, depth: 0.9, height: 0.8))], to: try Self.layout(),
            in: try Self.room())
        #expect(result.layout == nil)
        #expect(result.issues.contains { $0.path.hasSuffix("/size/width") })
    }

    private static let plant = PlacedItem(
        id: "plant-9", kind: .plant, name: "plant", size: ItemSize(width: 0.4, depth: 0.4, height: 1),
        position: Vec2(x: 1, z: 1), yawDegrees: 0.4, placedBy: .designer)

    @Test func placeAddsAnItemAndSnapsItsYaw() throws {
        let room = try Self.room()
        let placed = try #require(EditApplier.apply([.place(item: Self.plant)], to: try Self.layout(), in: room).layout)
        let added = try #require(placed.items.last)
        #expect(added.id == "plant-9" && added.placedBy == .user && added.yawDegrees == 0)
    }

    @Test func placeRefusesADuplicateIDAndAPointOutside() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        var copy = try #require(layout.item("plant-1"))
        let duplicate = EditApplier.apply([.place(item: copy)], to: layout, in: room)
        #expect(duplicate.refused.map(\.reason) == [.duplicateItem])
        copy.id = "plant-9"
        copy.position = Vec2(x: -5, z: -5)
        #expect(EditApplier.apply([.place(item: copy)], to: layout, in: room).refused.map(\.reason) == [.outsideRoom])
    }

    @Test func placeRefusesANonFinitePoseAndAYawFarFromEveryAllowedOne() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        var nan = Self.plant
        nan.position = Vec2(x: .nan, z: 1)
        var infinite = Self.plant
        infinite.yawDegrees = .infinity
        var angled = Self.plant
        angled.yawDegrees = 3.5
        let result = EditApplier.apply(
            [.place(item: nan), .place(item: infinite), .place(item: angled)], to: layout, in: room)
        #expect(result.refused.map(\.reason) == [.notFinite, .notFinite, .yawNotAllowed])
        #expect(result.layout == layout)
    }

    @Test func aPlacedItemMayTakeTheIDOfOneRemovedEarlierAndIsFreeToEdit() throws {
        let room = try Self.room()
        var plant = Self.plant
        plant.id = "plant-1"
        let result = EditApplier.apply(
            [
                .move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)), .remove(itemID: "plant-1"),
                .place(item: plant), .move(itemID: "plant-1", position: Vec2(x: 1.2, z: 1)),
            ], to: try Self.layout(), in: room)
        #expect(result.applied == [0, 1, 2, 3] && result.refused.isEmpty)
        #expect(result.layout?.item("plant-1")?.position == Vec2(x: 1.2, z: 1))
    }

    // MARK: setProfile (decision 285)

    @Test func setProfileNamesTheStyleAndMovesNothing() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply([.setProfile(profileID: "japandi")], to: layout, in: room)
        let styled = try #require(result.layout)
        #expect(result.applied == [0] && result.refused.isEmpty)
        #expect(styled.provenance.profileID == "japandi")
        #expect(styled.provenance.path == .edited)
        #expect(styled.provenance.createdAt == layout.provenance.createdAt)
        #expect(styled.items == layout.items && styled.zones == layout.zones)
    }

    @Test func setProfileWithNoIDClearsTheStyle() throws {
        let room = try Self.room()
        var layout = try Self.layout()
        layout.provenance.profileID = "japandi"
        let result = EditApplier.apply([.setProfile(profileID: nil)], to: layout, in: room)
        #expect(result.applied == [0])
        #expect(try #require(result.layout).provenance.profileID == nil)
    }

    @Test func setProfileRefusesAnIDNoProfileCouldHave() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [.setProfile(profileID: "Not An ID"), .setProfile(profileID: "")], to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.refused.map(\.reason) == [.invalidProfileID, .invalidProfileID])
        #expect(result.layout == layout)
    }

    @Test func setProfileAppliesBesideAnItemEdit() throws {
        let room = try Self.room()
        let layout = try Self.layout()
        let result = EditApplier.apply(
            [.setProfile(profileID: "classical-symmetry"), .move(itemID: "plant-1", position: Vec2(x: 1.2, z: 1))],
            to: layout, in: room)
        let edited = try #require(result.layout)
        #expect(result.applied == [0, 1])
        #expect(edited.provenance.profileID == "classical-symmetry")
        #expect(edited.item("plant-1")?.position == Vec2(x: 1.2, z: 1))
    }
}
